# CPU6 — Two-core coherent SMP

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status:** implemented as a conservative two-hart coherent teaching system,
with real private MSI caches, a shared L2, independent protocol/architectural
checkers and a class-based UVM environment. Actual M/S/U software with Sv39,
shared atomics, an IPI and acknowledged remote instruction/translation fences
runs on both harts. SMP Linux and full graduation remain open. Prerequisite:
[CPU5](../cpu05/README.md). Next: [CPU7](../cpu07/README.md).

## Build and study this implementation

```sh
make test CPU=6
make unit-test CPU=6
make uvm CPU=6 TEST=cpu06_coherence_test SEED=42
make regress CPU=6
```

From `cores/cpu06`, the same targets work without `CPU=6`. Read the
[implementation contract](verification/contract.md) before modifying ownership
or reset behavior, then use the [test mapping](verification/tests.md) and
[recorded validation](validation.md) to distinguish executable evidence from
remaining graduation work.

| File | What to learn |
|---|---|
| `rtl/cpu06_l1.sv` | A private line's data/permission and acknowledgment-delayed state change |
| `rtl/cpu06_fabric.sv` | Serialized snooping, dirty intervention, ownership transfer, LR/SC/AMOs and quiesce |
| `rtl/cpu06_core.sv` | Two CPU5 harts, independent hart IDs, MSIP routing and shared fabric integration |
| `../cpu05/rtl/cpu05_l2.sv` | Reusable shared write-back storage, complete-line refill and dirty retry after errors |
| `tb/cpu06_ref_pkg.sv` | Independent current-value, reservation and permission ledgers |
| `tb/cpu06_program_pkg.sv` | Actual RV64 instructions for M/S/U startup, page tables and acknowledged remote updates |
| `verification/uvm/cpu06_uvm_pkg.sv` | Sequencers, active drivers, a passive TLM monitor, independent scoreboards, covergroups and checker mutations |

Defaults are two unified 256-byte private L1s and a 1 KiB noninclusive L2,
with 16-byte lines. Small arrays make replacement and ownership visible in
short simulations. The fabric accepts only one global transaction at a time
and uses round-robin master arbitration. The resulting sequentially consistent
memory order is deliberate; throughput optimization is a later experiment.
These are actual stored cache copies and transient ownership operations,
not two uncached cores sharing an ordinary RAM port.

## Why the second core changes everything

Duplicating CPU5 creates two instruction streams, two private cache histories, and two sets of translation and interrupt state. Merely connecting both caches to RAM is incorrect: one core can hold a modified value that the other never sees. CPU6 adds a coherent snooping interconnect and shared L2, then uses the resulting two-hart system to teach synchronization and SMP operating-system behavior.

Start with MSI. A cache line is invalid, shared/readable, or modified with exclusive write permission. Add MESI's exclusive clean state as a measured optimization after correctness is established. These letters describe stable permissions; real controllers also need transient states while requests, data, and acknowledgments are in flight. A line waiting for ownership is not yet allowed to accept a globally visible write.

```mermaid
stateDiagram-v2
    [*] --> I
    I --> S: Read fill completes
    I --> M: Write ownership completes
    S --> M: Peer invalidation acknowledged
    M --> S: Dirty intervention reaches L2
    M --> I: Dirty eviction or quiesce completes
    S --> I: Peer write or quiesce acknowledged
```

This diagram shows stable permissions. In the RTL, each arrow can span many
cycles of commands, transfers and held responses. A local read of Modified
data leaves the line Modified; dropping that dirty responsibility would lose
the newest value if L2 still held an older copy.

## Worked ownership transfer

Let RAM contain `A=1`. Hart 0 owns A in Modified state and has stored `7`; RAM's old `1` is no longer authoritative. Hart 1 requests a shared copy. The snoop transaction must locate hart 0's dirty version, return `7`, and establish the chosen shared-data policy. Depending on the protocol, the owner writes back or supplies the updated line through the shared level. Returning RAM's `1` would be a coherence violation even though that memory read was electrically valid.

Hart 1 next wants to write `9`. It requests exclusive permission and invalidates other readers. Only after every required invalidation acknowledgment, including any outstanding owner response, may it make the store visible. If hart 0 simultaneously requests ownership, arbitration establishes an order and both controllers must leave their transient states without losing data or waiting on one another forever.

Maintain one serialization rule per line. Track request identity, requester, owner/sharers as appropriate for the snooping implementation, data source, pending acknowledgments, and response destination. Distinguish receipt of a transaction from completion of that transaction. An ack cannot stand in for missing dirty data.

## Coherence, ordering, and software

Coherence gives a consistent history for one location. It does not automatically impose an order between different locations. In a producer/consumer example, a producer writes a payload then a flag; the consumer must use the ordering operations required by the chosen [RVWMO contract](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/rvwmo.adoc) before treating a seen flag as proof that the payload is visible. Teach permitted and forbidden outcomes, rather than requiring all multicore traces to match one arbitrarily chosen sequential interleaving.

LR/SC reservations now interact with other agents' writes. Define the reservation granule and invalidate reservations on the relevant coherence events. AMOs need one atomic serialization point even when a line changes owners. Repeated contention may cause SC failure, but a successful SC must have the promised semantics and the selected forward-progress conditions must hold.

CPU6 supplies per-hart MSIP registers and starts both harts at the common reset
address; software reads `mhartid` to choose its role. A TLB shootdown is a
software/hardware protocol: change page tables, order the writes, request
remote invalidation, perform local `SFENCE.VMA` where required, and wait for
acknowledgment before reusing the mapping. `FENCE.I` is local; remote
instruction synchronization needs the appropriate firmware/OS coordination.
The implemented bare-metal program executes this sequence and verifies old
and new user-code/data signatures. CPU5 conservatively flushes translations
on several control transitions; this program does not establish optimized
selective-ASID or concurrent-walk invalidation. For the separate OS milestone,
follow the [SBI remote fence and hart-state interfaces](https://github.com/riscv-non-isa/riscv-sbi-doc)
and [Linux boot documentation](https://docs.kernel.org/arch/riscv/boot.html).

## Recovery and devices

Reset has a memory-ownership consequence. Resetting a dirty owner while silently dropping its cache can lose committed data. Define cold system reset separately from a supported per-core reset/quiesce sequence, and drain or transfer ownership before the latter completes. An unsupported abrupt core reset must be stated as outside the platform contract, not accidentally interpreted as safe.

Choose the DMA model explicitly. A coherent DMA agent participates in ownership and ordering; a noncoherent DMA agent requires a documented buffer/cache-maintenance protocol. Do not infer coherence from shared physical addresses. Keep side-effecting MMIO outside ordinary speculative cache reads, and order device transactions according to the platform contract.

## Incremental SystemVerilog build and experiments

1. Build a two-agent line-level protocol model and independent coherence scoreboard before connecting CPUs.
2. Trace arbitration and transient states in `cpu06_fabric`, and commands/responses in `cpu06_l1`. Delay a response acknowledgment and explain why permission cannot advance early.
3. Connect two CPU5 instances to shared L2 and memory; export hart IDs in retirement records and coherence transaction IDs in monitors.
4. Follow the implemented reservation monitoring, IPIs and dirty quiesce. DMA is an external master restricted to an uncached aperture; cacheable DMA requests are rejected.
5. Run the implemented supervisor/user integration workload, then treat SMP Linux/SBI as its own integration milestone. Parameterize two cores without claiming that a snoop bus scales indefinitely.

The [Stanford DASH paper](https://people.eecs.berkeley.edu/~kubitron/cs252/handouts/papers/p418-lenoski.pdf) is a historical bridge to later scalable coherence. CPU6 is a smaller snooping teaching system; directory coherence arrives at CPU18. Preserve this distinction when comparing designs.

## Measurements and exit criteria

Measure ownership transfers, invalidation traffic, dirty interventions, bus occupancy, atomic retries, and cycles per useful operation. Compare private arrays, false sharing within one line, true sharing, and a read-only shared working set. Hold total work constant when reporting two-core speedup; include synchronization and serial overhead.

Complete the [verification plan](verification.md) and [common gates](../../docs/assessment.md). Produce a trace showing exactly where each ownership transfer becomes valid, and explain why the single-writer/multiple-reader permission invariant also needs a data-value invariant. Demonstrate litmus-test checking, remote TLB and instruction synchronization, and progress under adversarial arbitration. Use [source provenance](../../docs/sources.md) to distinguish the lesson's protocol from historical implementations.
