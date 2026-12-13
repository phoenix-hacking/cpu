# CPU21 verification plan

The [validation record](validation.md) includes the original UVM campaign and Wave 3 tests on a coherent 64-hart mesh, a live mix of vector loads and dirty evictions, and a separate early Linux guest. The [Wave 3 runner](verification/wave3/run3.py) checks the source hashes, measured cells and independent accounting identities. [The requirement ledger](verification/requirements.json) distinguishes the checked rows from remaining interactions. The table below keeps the complete graduation requirements, including future work. Requalifying the applicable CPU01–CPU20 suites on this integration remains part of G001.

## Environment and observation

Use independent transaction-generating masters, a passive abstract-PHY command monitor, a byte-addressed DRAM behavioral model, and a UVM virtual sequence coordinating workload, refresh pressure, and backpressure. All RTL/reference components remain SystemVerilog.

Pin one timing configuration with consistent units and geometry. A checker derives legal command timing from observed history, independently of DUT timer state; a separate scoreboard checks accepted requests through burst splitting, reordering, and completion.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU21-V001 | Sweep addresses across every channel/rank/bank/row/column boundary and burst split. | Independent map/decode model proves unique byte mapping and correct inverse reconstruction. | Each field boundary × interleave selection × alignment × line crossing. |
| CPU21-V002 | Alternate row hits/conflicts and inject one-cycle-early ACT/PRE/RD/WR commands in negative tests. | Command-history checker validates row state, tRCD/tRP/tRAS and declared recovery intervals. | Exactly legal/one early/one late × command pair × all banks × row state. |
| CPU21-V003 | Activate multiple banks near rank and bank-group timing limits. | Independent sliding-window checker enforces tRRD/tFAW and selected inter-bank/group command constraints. | Four-activate window boundaries × bank-group relation × same/different rank. |
| CPU21-V004 | Keep demand queues busy across refresh deadlines and allowed deferral limits. | Refresh-debt/deadline oracle requires eligible REF commands and verifies no reads/writes violate refresh exclusion. | Idle/busy × deferral minimum/maximum × rank/bank mode × refresh overlap. |
| CPU21-V005 | Alternate reads and writes, then force long write batches with waiting reads. | Turnaround checker validates selected bus timing; bounded-age policy checker prevents unbounded read delay. | Read-to-write/write-to-read × batch boundary × rank change × oldest waiting request. |
| CPU21-V006 | Fill all request/response queues and reorder completions across channels. | Identity ledger enforces accepted = completed + live + declared errors; no drop/duplicate or response-ID confusion. | Queue full/empty × same-address dependency × channels completing simultaneously. |
| CPU21-V007 | Send sustained row hits competing with an old row-miss request. | Age/fairness checker counts eligible service opportunities and enforces the documented intervention bound. | Row-hit pressure × age threshold ±1 × refresh pressure × QoS class. |
| CPU21-V008 | Mix partial writes, merged reads, and split bursts to overlapping addresses. | Byte reference model checks data and masks at legal observation points; merging preserves read/write dependencies. | Every byte-enable class × overlap offset × burst crossing × read-after-write. |
| CPU21-V009 | Reset during activation, burst transfer, refresh, and response backpressure. | Reset contract checks drain/reinitialization outcomes and rejects late old-epoch completions. | Each controller phase × acknowledged/unacknowledged write × retained/reinitialized memory. |
| CPU21-V010 | Load valid and deliberately inconsistent timing/geometry configurations. | Configuration validator rejects impossible/unsupported combinations before traffic; checker uses identical pinned units, independent logic. | Timing unit conversion × minimum/maximum geometry × illegal negative or inconsistent parameter. |
| CPU21-V011 | Combine vector streams with random scalar reads and coherence writebacks. | Independent metrics reconcile command utilization with completed bytes and per-class latency; bounded tests drain. | Traffic mix × channel count × open/closed page × below/near saturation. |
| CPU21-V012 | Mutate a timing comparison, suppress refresh, corrupt an ID, and remove age intervention. | Timing, refresh, data/identity, and fairness checkers each detect the targeted mutant. | Every mutant caught; FR-FCFS/bounded-age ablation records throughput and p99 latency. |

## Closure and evidence

Close all selected command-timing boundaries, refresh deadlines, bank-state transitions, burst/mask combinations, and fairness cases. Publish the exact geometry/timing model and mark PHY training/electrical compliance outside scope. Vendor-specific undocumented policies are not verification targets.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
