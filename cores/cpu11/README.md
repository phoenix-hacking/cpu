# CPU11 — Memory-speculative OoO

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU10](../cpu10/README.md). Next: [CPU12](../cpu12/README.md).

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

In little-endian memory, L0 must obtain `0x4433aa11`. “First matching store” and “youngest store supplies the whole word” are both wrong. A practical first version forwards only full coverage from one ready store and stalls/replays partial overlaps until they can be satisfied safely. Add multi-store byte merging as a separate optimization.

Suppose an older store's address is unknown and L0 reads the cache. When that store resolves, search younger executed loads for overlapping bytes. If L0 consumed an invalid value, squash from a safe boundary and re-execute. Its dependents, busy/readiness state, and writebacks are contaminated too. Replaying only L0 while leaving its already-issued consumers intact is incorrect unless a complete selective-replay dependency mechanism exists.

[BOOM's LSU documentation](https://docs.boom-core.org/en/latest/sections/load-store-unit.html) describes these forwarding and violation responsibilities. Virtual page offsets can filter comparisons early, but a partial-address match or mismatch is not a replacement for final physical-address validation.

## Store Sets and dynamic identity

Store Sets uses a PC-indexed store-set table and a last-fetched-store table. A load assigned to a set waits on the predicted in-flight store identity; a newly dispatched store updates that set's latest store. A detected violation trains the relationship or merges sets. See [Chrysos and Emer's original paper](https://people.csail.mit.edu/emer/media/papers/1998.06.isca.storesets.pdf).

Distinguish actual address aliasing from unrelated PCs colliding in the predictor. The latter creates false stalls, even when no value is wrong. Periodic aging, tags, and confidence can reduce stale relationships. LFST entries must distinguish queue generations and be cleaned or validated after squash/retirement; a prediction pointing at a recycled store slot can deadlock a load or associate it with the wrong producer. Predictor hints never disable exact violation checks.

## Nonblocking cache and inherited SMP

Introduce a nonblocking L1D with MSHRs, a writeback queue, and miss merging. An MSHR owns one outstanding line transaction and the identities of all waiting operations. A squashed consumer may disappear while the refill still completes. Reusing a transaction ID early can deliver old data to a new miss. Dirty eviction, refill, ownership probe, and pending store drain must agree on the authoritative version of a line.

Reserve progress paths for demand requests and coherence responses; filling every resource with speculative work must not block the responses needed to free it. Stores may enter a committed buffer after retirement but become globally visible only under the cache/coherence ordering contract. MMIO remains non-speculative and device-ordered.

This stage inherits two-core coherence and RVWMO. Same-address load reordering can become externally observable when a coherence event intervenes, so check relevant load-load ordering as well as older-store violations. Fences, AMOs, LR/SC reservations, page faults, TLB shootdowns, and remote instruction synchronization remain active obligations. A single-thread final-memory comparison is insufficient to validate them.

## Incremental SV modules

Build `load_queue`, `store_queue`, `byte_forward_select`, `violation_detector`, `replay_controller`, `store_sets`, `mshr_table`, and `writeback_queue`. First connect tiny queues to an SV memory model that independently delays address, data, translation, refill, and coherence channels. Prove wraparound/age logic on reduced configurations. Only then connect the full CPU10 backend.

Use a simple full-younger-squash recovery baseline before selective replay. A filtered/banked LSQ is optional here; if adding a Bloom filter, retain exact queue state and prove no false negatives. Clearing one ordinary Bloom bit on a retiring entry can hide another live address that hashed to the same bit.

## Measurement and graduation

Compare conservative, blind, and Store-Set policies with identical queues. Measure true violations, false-dependency wait cycles, replayed instructions, store-data waits, full/partial forwards, MSHR occupancy, cache misses initiated before squash, and comparator activity. Predictor accuracy alone hides the asymmetric cost of a false stall versus a costly recovery. Use alias-rich small address pools, independent misses, and alternating store producers.

The historical progression runs from waiting for addresses to speculative disambiguation and learned producer relationships; it is not a claim that all modern vendors use identical Store Sets. Complete [verification](verification.md) and [assessment](../../docs/assessment.md), with [source provenance](../../docs/sources.md). Explain why the forwarding example needs byte age, how a poisoned consumer is removed, and why a coherent nonblocking cache can still implement an illegal memory-order outcome.
