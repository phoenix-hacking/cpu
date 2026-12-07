# CPU11 — Memory-speculative OoO

**Status:** the integrated SystemVerilog implementation has passed its declared finite graduation contract: 160 canonical outcomes, 95/95 ordinary UVM bins, 3,420 matrix cells, eight bounded safety cases and 32 reached covers. All 15 applicable [requirement rows](verification/requirements.json) are checked; the optional banking/filter experiment is the sole inapplicable row. Read the [validation record](validation.md), [qualification method](../../docs/cpu11-cpu12-qualification.md), and [publication history](../../docs/cpu11-cpu12-publication.md) for evidence and limits. Prerequisite: [CPU10](../cpu10/README.md). Next: [CPU12](../cpu12/README.md).

## Remove unnecessary memory waiting

Register renaming exposes a dependency graph at decode because register names are known. Memory addresses emerge later. CPU10 conservatively delays a load behind unresolved older stores; CPU11 lets likely independent loads proceed, then verifies the assumption before retirement.

The memory-dependence predictor is a performance mechanism. Exact load/store tracking, forwarding checks, ordering validation, and recovery provide correctness. A wrong prediction may waste time; it must never authorize an incorrect load to retire. Start with exact queues and conservative scheduling, enable blind speculation with complete recovery, and only then add Store Sets.

## Queue state and byte-level forwarding

Allocate LQ/SQ entries with age and generation at dispatch. A store has separate address-valid and data-valid fields: address generation may finish long before its data producer, or vice versa. Track translated physical address, byte mask, exception, commit permission, and drain state. A load records its address/mask, executed status, result source, unresolved older-store dependencies, and replay state.

For each requested byte, select the youngest overlapping store older than the load. Consider these older stores, in order:

```text
S0: word 0x44332211 at 0x100
S1: byte 0xaa       at 0x101
L0: word           at 0x100
```

In little-endian memory, L0 must obtain `0x4433aa11`. “First matching store” and “youngest store supplies the whole word” are both wrong. This implementation performs the complete byte merge. Its unit campaign includes all 435 legal combinations of integer store size, load type, and aligned offsets within an eight-byte word, as well as multiple older stores and a younger store that must be excluded. A full eight-byte forward needs no cache access; partial trace coverage overlays a cache word.

Suppose an older store's address is unknown and L0 reads the cache. When that store resolves, search younger executed loads for overlapping bytes. If L0 consumed an invalid value, squash from a safe boundary and re-execute. Its dependents, busy/readiness state, and writebacks are contaminated too. Replaying only L0 while leaving its already-issued consumers intact is incorrect unless a complete selective-replay dependency mechanism exists.

[BOOM's LSU documentation](https://docs.boom-core.org/en/latest/sections/load-store-unit.html) describes these forwarding and violation responsibilities. Virtual page offsets can filter comparisons early, but a partial-address match or mismatch is not a replacement for final physical-address validation.

## Store Sets and dynamic identity

Store Sets uses a PC-indexed store-set table and a last-fetched-store table. A load assigned to a set waits on the predicted in-flight store identity; a newly dispatched store updates that set's latest store. A detected violation trains the relationship or merges sets. See [Chrysos and Emer's original paper](https://people.csail.mit.edu/emer/media/papers/1998.06.isca.storesets.pdf).

Distinguish actual address aliasing from unrelated PCs colliding in the predictor. The latter creates false stalls, even when no value is wrong. Periodic aging, tags, and confidence can reduce stale relationships. LFST entries must distinguish queue generations and be cleaned or validated after squash/retirement; a prediction pointing at a recycled store slot can deadlock a load or associate it with the wrong producer. Predictor hints never disable exact violation checks.

## Nonblocking cache and inherited SMP

CPU11 adds a clean nonblocking word cache with MSHRs and miss merging above the inherited authoritative dirty MSI caches and their writeback machinery. The lower transport remains serialized; this stage demonstrates hit-under-miss, queued independent misses and merged consumers without claiming multiple simultaneous lower-memory transactions. An MSHR owns one outstanding line transaction and the identities of all waiting operations. A squashed consumer may disappear while the refill still completes. Reusing a transaction ID early can deliver old data to a new miss. Dirty eviction, refill, ownership probe, and pending store drain must agree on the authoritative version of a line.

Reserve progress paths for demand requests and coherence responses; filling every resource with speculative work must not block the responses needed to free it. This implementation writes stores through at the ROB head and waits for their response before retirement. A separate post-retirement store buffer is an extension exercise. MMIO remains non-speculative and device-ordered.

This stage inherits two-core coherence and RVWMO. Same-address load reordering can become externally observable when a coherence event intervenes, so check relevant load-load ordering as well as older-store violations. Fences, AMOs, LR/SC reservations, page faults, TLB shootdowns, and remote instruction synchronization remain active obligations. A single-thread final-memory comparison is insufficient to validate them.

## Implemented SystemVerilog modules

| Module | What to study |
|---|---|
| [`cpu11_backend`](rtl/cpu11_backend.sv) | Generic two/four-lane prefix allocation and retirement; PRF lifetime; inclusive replay and branch-age arbitration |
| [`cpu11_lsq`](rtl/cpu11_lsq.sv) | Separate address/data readiness, tagged Store Sets, physical byte forwarding, exact violations and reader recovery |
| [`cpu11_dcache`](rtl/cpu11_dcache.sv) | MSHR consumer/transport ownership, generation-qualified merging, hit-under-miss and kill/drain behavior |
| [`cpu11_service`](rtl/cpu11_service.sv) | Translation/PMP, privilege, interrupts, head-only serial operations and shared fetch/data arbitration |
| [`cpu11_frontend`](rtl/cpu11_frontend.sv) | Retained CPU7 prediction, compressed fetch ownership and ordered frontend recovery |
| [`cpu11_core`](rtl/cpu11_core.sv), [`cpu11_smp`](rtl/cpu11_smp.sv) | Complete processor integration and the two-hart coherent fabric |

```mermaid
flowchart TD
    F["Fetch and decode"] --> B["ROB and physical registers"]
    B -->|"live owner and operands"| L["Exact LSQ and Store Sets"]
    L -->|"load or authorized store"| C["Clean cache and MSHRs"]
    C --> S["Translation and serial service"]
    S --> M["Authoritative MSI fabric"]
    L -->|"oldest inclusive replay"| B
    M -->|"serialized remote write"| L
    M -->|"invalidate clean copy"| C
```

Read the [implementation contract](verification/contract.md) before changing any ownership boundary. A cache refill needs both the address and the right coherence generation: matching only the address lets a replaying load attach to data captured before an invalidation.

## Incremental exercises

Start by tracing those logical responsibilities inside the implemented modules. Run the independent LSQ and cache units with tiny resources, then compare conservative, blind and Store-Set execution on the full processor. The backend unit independently checks both `WIDTH=2` and `WIDTH=4`, including every fault lane, resource prefix, and a replayed result whose dependent already completed. The separate [bounded formal campaign](verification/formal/README.md) checks the actual reduced LSQ, backend and cache configurations, including forwarding, replay before retirement and consumer/transport ownership. Its finite assumptions and bounds are explicit; the simulation products check additional geometries and integration behavior.

Use a simple full-younger-squash recovery baseline before selective replay. A filtered/banked LSQ is optional here; if adding a Bloom filter, retain exact queue state and prove no false negatives. Clearing one ordinary Bloom bit on a retiring entry can hide another live address that hashed to the same bit.

## Measurement and graduation

Compare conservative, blind, and Store-Set policies with identical queues. Measure true violations, false-dependency wait cycles, replayed instructions, store-data waits, full/partial forwards, MSHR occupancy, cache misses initiated before squash, and comparator activity. Predictor accuracy alone hides the asymmetric cost of a false stall versus a costly recovery. Use alias-rich small address pools, independent misses, and alternating store producers.

The historical progression runs from waiting for addresses to speculative disambiguation and learned producer relationships; it is not a claim that all modern vendors use identical Store Sets. Complete [verification](verification.md) and [assessment](../../docs/assessment.md), with [source provenance](../../docs/sources.md). Explain why the forwarding example needs byte age, how a poisoned consumer is removed, and why a coherent nonblocking cache can still implement an illegal memory-order outcome.

## Run and inspect

Run the complete qualification from the repository root:

```sh
make bootstrap
make qualification CPU=11 JOBS=1
make graduation CPU=11
```

The qualification target preserves the original 137-run baseline, executes all 160 current outcomes and formal cases, and binds requirement statuses only after every applicable gate passes. Graduation revalidates the existing local run products; a committed summary alone cannot replace missing logs, binaries or proof witnesses.

The repository runner owns reproducible Verilator commands, seeds, exact counters and source hashes. See [verification/tests.md](verification/tests.md) for unit and integrated tiers, negative controls, and the mapping to all fourteen original CPU11 requirements. All architectural programs run in SystemVerilog against the independent inherited reference; UVM adds constrained stimulus, protocol and ownership monitors, scoreboard analysis and functional coverage.

The implementation follows the uploaded *Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum*, CPU11 table, and the uploaded *Memory Dependence Prediction and Load–Store Queues* and *L1 Data Cache and Miss Handling* reports. The reports' distinction between predictor policy and exact correctness is preserved in the RTL. Source titles, hashes and primary research links remain in [the project source catalog](../../docs/sources.md).
