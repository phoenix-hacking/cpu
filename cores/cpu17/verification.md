# CPU17 verification plan

**Wave 2 adds V002, V003, V004, V006 and V008 to the rechecked V001, V005, V009 and V012.** See the [supported configuration](contract.md) and [source-bound results](validation.md) for the distinct full-program and component checks. The following environment describes the complete graduation target. V007, V010, V011 and cumulative qualification remain open.

## Environment and observation

Instantiate two architectural SV reference models, one per hart, plus shared cache/memory agents. Drive independent instruction streams through a virtual sequencer and monitor each hart retirement channel independently.

Track queue ownership using a separate multiset of full identities and per-hart resource counts. Shared-memory checks retain coherence/RVWMO legality rather than incorrectly imposing one total instruction order across the harts.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU17-V001 | Run different programs at identical PCs with colliding local transaction numbers. | Full hart/epoch identity scoreboard checks destinations, memory responses, and independent precise prefixes. | Same/different PC × same/different local tag × scalar/FP/vector result × simultaneous completion. |
| CPU17-V002 | Trap or interrupt both harts in the same cycle at different instruction ages. | Per-hart privileged reference checks cause, PC, state and retirement boundary without cross-hart blocking requirements. | Trap/trap, trap/interrupt, interrupt/interrupt × privilege modes × outstanding vector work. |
| CPU17-V003 | Squash one hart while the other retires and reuses freed shared entries. | Cancellation mask must affect only matching hart and younger age; stale writeback cannot match reused identity. | Recovering hart 0/1 × branch/value/load replay × same-cycle allocation/free/writeback. |
| CPU17-V004 | Let one hart consume all capacity above the sibling reservation. | Independent allocator counts enforce minimum reservations, total capacity, and no double allocation. | ROB/IQ/PRF/LSQ/MSHR/vector queue × below/at/above quota × inactive/active sibling. |
| CPU17-V005 | Block one hart on memory and keep the other requesting fetch/issue/commit. | Bounded-service properties under explicit fair downstream assumptions; never infer starvation from a fixed arbitrary timeout alone. | Every arbiter × continuous contention × finite resource release × each requesting hart served. |
| CPU17-V006 | Alternate vector beats from both harts, then fault one at nonzero vstart. | Per-hart element/context models check masks, flags, partial progress, and no corruption of sibling vector state. | Same vector register number × lane/bank conflict × fault index × both harts dirty. |
| CPU17-V007 | Run acquire/release, AMOs and LR/SC communication across sibling harts. | Memory-order oracle checks legal outcomes and reservation invalidation; each AMO has exactly one linearization event. | Same/different cache line × contention × coherence probe × scalar/vector memory interaction. |
| CPU17-V008 | Switch security domains and enable/disable SMT at declared quiescent boundaries. | Policy model checks required flush/partition state and disabled-hart inactivity; retained architectural state follows the contract. | Mode transition × outstanding work × same predictor index × allowed/forbidden sharing. |
| CPU17-V009 | Reset one architectural context if supported, and separately reset the whole core. | Reset reference distinguishes per-hart from shared-resource reset; no surviving sibling request is silently lost. | Reset scope × queue occupancy × old response arrival × pending interrupt. |
| CPU17-V010 | Stress coherent responses, demand misses, runahead and both harts under near-full buffers. | End-to-end transaction scoreboard and resource dependency assertions establish progress without dropped probes. | Traffic class × hart × all finite queues near full × delayed response. |
| CPU17-V011 | Execute solo and paired kernels with known complementary or competing resource demand. | Independent event accounting checks per-hart counters sum consistently with shared events under documented attribution. | Compute/branch/vector/latency/bandwidth pair matrix; weighted speedup and max slowdown recorded. |
| CPU17-V012 | Mutate hart tags, resource release accounting, and fetch fairness priority. | Identity, conservation, and bounded-service checkers must each detect their targeted mutation. | Every mutant detected with preserved deterministic seed and the expected failing requirement. |

## Closure and evidence

Close per-hart recovery and full-identity reuse crosses, every allocator conservation property, and bounded service for each resource with its assumptions. Complete two-hart vector/privilege and SMP regressions before calling this SMT2; two streams running briefly is not closure.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
