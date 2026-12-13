# CPU25 verification plan

The [executed profile](validation.md) covers the 12 stage scenarios and G001 for the parallel CPU22 baseline. The [contract](contract.md) defines the retained reset state, finite replay bounds and limited device mapping. The original cumulative requirements below remain applicable when CPU23 and CPU24 join the branch. Their guest and accelerator suites are outside this independent run.

The [measured record](verification/results.json) separates the current scenarios from inherited CPU22 checks. The [auditor](verification/report.py) rebuilds the measurement map and exercises omission controls. See [build instructions](wave-plan.md) for seeds and a live replay.

## Environment and observation

Use paired transport agents with programmable loss, corruption, delay, duplication and independent endpoint reset. Connect them first to synthetic side-effecting endpoints, then to real coherence, interrupt and protected DMA traffic.

Maintain separate ledgers for transport delivery, coherent transaction completion and architectural effects. Passive monitors retain original coherence/context IDs through framing and replay. A sideband RAL/model checks reset, retry and health state transitions.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU25-V001 | Flip protected header/payload/CRC bits and inject malformed lengths. | Independent CRC/framing checker rejects corrupt packets before endpoint side effects; document polynomial coverage assumptions. | Bit position class × packet length × header/payload × CRC detect/undetected-pattern limits. |
| CPU25-V002 | Lose the acknowledgement after a side-effecting atomic packet was accepted. | Duplicate-delivery oracle observes exactly one endpoint effect and correct acknowledgement regeneration on replay. | Ack loss/reorder × retry count × atomic type × endpoint backpressure. |
| CPU25-V003 | Wrap sequence numbers with a full replay window and delayed old packets. | Window/generation model forbids live sequence alias and validates duplicate-history lifetime. | Wrap boundary × window occupancy × oldest/newest ack × old-generation arrival. |
| CPU25-V004 | Drop and reorder packets and acknowledgements under the declared transport ordering contract. | Delivery ledger checks allowed ordering, eventual replay under bounded faults, and no missing/duplicate delivery. | Loss burst × packet size × ordered/independent stream × ack coalescing if supported. |
| CPU25-V005 | Inject persistent corruption or link disappearance until retry budget expires. | Error-outcome model requires bounded explicit failure/containment; no successful completion for undelivered work. | Failure phase × retry limit ±1 × dirty remote state × error-report backpressure. |
| CPU25-V006 | Reset only one endpoint with accepted but unacknowledged packets. | Reset handshake/generation oracle prevents re-execution after forgotten history and resolves outstanding ownership explicitly. | Reset side × accepted/not accepted × retained/lost replay state × retrain phase. |
| CPU25-V007 | Drive coherence requests, probes, data and writebacks through a full replay window. | Inherited coherent-memory oracle and combined dependency checks require progress or a specified terminal link fault. | Traffic class × full replay/endpoint queue × dirty owner × response reservation. |
| CPU25-V008 | Exercise sideband health, initialization and recovery while the data path is blocked. | Sideband state/RAL model checks legal transitions and required management progress independent of data queues. | Link state × control event × blocked data direction × simultaneous peer events. |
| CPU25-V009 | Vary endpoint clocks and reset sequencing at crossing FIFOs. | Handshake and FIFO conservation assertions check simulated behavior; independent CDC/RDC evidence covers metastability assumptions. | Clock ratio/stop-resume × full/empty FIFO × reset order × pointer wrap. |
| CPU25-V010 | Move protected pages between tiers while caches and DMA retain references. | Migration/version model requires current data, revocation and invalidation before old-tier reuse. | Tier direction × dirty owner × IOMMU reference × link error during migration. |
| CPU25-V011 | Measure useful payload and latency under mixed workloads and controlled retry rates. | Independent accounting reconciles transmitted/replayed/delivered bytes and one completion per accepted request. | Link width/latency × load × corruption rate × latency-sensitive/bandwidth mix. |
| CPU25-V012 | Mutate duplicate suppression, replay release, generation check and link-error propagation. | Exactly-once, replay conservation, reset identity and failure-outcome checkers reject the target mutants. | Each mutant detected; full inherited coherence/VM tests cross the modeled link. |

## Closure and evidence

Close retry/acknowledgement races, sequence wrap, asymmetric resets, dirty-owner failures and tier migration. Provide explicit link-fault and reset contracts. Abstract link simulation does not constitute UCIe/PCIe/CXL or physical-layer compliance, and CDC/RDC results remain separate evidence.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
