# CPU14 verification plan

**Status: waves one and two are complete; wave-three qualification is in progress.** All original CPU14-V001–V014 requirements and CPU14-G001 remain open. [Lesson](README.md). Inherit [CPU13](../cpu13/verification.md), retaining centralized and partitioned backend configurations for architectural equivalence and performance ablation.

The new qualified core adds accepted-ALU result/capture promises and explicit cancellation, complete dispatch/IRQ quiesce, retained physical-transport IDs, drained local reset, and a provider epoch barrier for tag recycling. Earlier wave-one/two RTL, contracts and evidence remain reproducible.

## Current implementation and evidence boundary

The [wave-three contract](verification/wave3-contract.md), [interfaces](verification/wave3-interface.md), [source/run manifest](verification/wave3-sources.json), [domain definitions](verification/wave3-domains-backend.json), [memory domains](verification/wave3-domains-memory.json), and [validation report](verification/validation-wave3.md) define the current finite qualification tranche. The [formal campaign](verification/formal/README.md) has a separate reduced-component scope. The [requirement ledger](verification/requirements.json) records contributions and remaining complete-stage obligations.

| Area | Current qualification boundary | Remaining complete-stage scope |
| --- | --- | --- |
| Rename and scheduling | Legal accepted-width/alias/shortage/fault cells and finite asymmetric-port/skew/dependency cells in native Accellera UVM, with independent lifetime/value/placement checks. | Broader capability, grant-age, fairness, resource and recovery compositions beyond the declared finite configurations. |
| Operand storage and routes | Actual banks, replicas and retained collectors; explicit local/remote timing; partial capture, generation reuse, collision and cancellation cases. | Broader whole-backend resource/fairness compositions; reduced component proofs do not establish arbitrary configurations. |
| Readiness promises | Accepted integer ALUs reserve the following result edge and configured capture edge; matching actual data is required, with explicit cancellation otherwise. | Uncertain cache-hit prediction is not implemented. Variable-latency operations cannot create unconditional promises. |
| Completion and recovery | Buffered ingress is distinct from accepted durable completion. Tests check pre-edge staging, immutable held values, survivor drainage, duplicate ingress and owner reuse. | The complete simultaneous miss-merge/store-violation/load-return/branch/commit product remains open. |
| Memory | Actual AGUs, compact LSQ, translation FIFO, Sv39 service, cache/MSHRs and coherent peers, with independent bytes, age and accepted-event ledgers. | Independent DTLB-port, LSQ-search and cache-bank bandwidth products; the service still has one MMU port and one lower transport. |
| Store visibility | A captured store may issue an irreversible write only when its ROB owner is head; physical write precedes completion/retirement. | Preserve head authorization across the remaining commit-stall/fault/coherence/recovery compositions. |
| Quiesce and reset | Complete dispatch gating including IRQ; real occupied core/memory targets; drain before local reset; independently preserved memory; retained transport tags and epoch recycling. | Arbitrary external fabric/CDC domains and full coherent/recovery products; provider epoch promises remain explicit assumptions. |

The [wave-two report](verification/validation-wave2.md) and [certificate](verification/evidence/wave2.json) retain its 22 positive and 11 exact-negative outcomes. The [wave-one report](verification/validation.md) and [certificate](verification/evidence/wave1.json) retain 18 positives and five exact negatives. The [three-wave plan](wave-plan.md) remains unchanged. Native hardware evidence, UVM coverage, formal proofs, checker adversarial fixtures, and prior-record revalidation are reported separately.

The original environment, scenario rows, interaction products and graduation text below remain normative. The wave-three runner checks them against the preserved original baseline.

## Environment

The [SV/UVM environment](../../docs/uvm.md) adds bank/cluster, operand-collector, local/remote bypass, writeback-queue, AGU, and issue-grant monitors. An independent dependency/lifetime ledger gives each consumer an expected producer and value, while a timing-contract checker records when that value is physically deliverable. Architectural comparison cannot catch every latent starvation or lost-replay bug, so retain protocol/progress checkers under [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU14-V001 | Six-wide rename/commit with dense intra-bundle aliases, resource exhaustion, and faults in every position. | Atomic prefix/map checker preserves youngest-older sources and oldest-fault architectural boundary. | Accepted width 0–6 × alias graph × shortage × fault lane. |
| CPU14-V002 | Send many ready operations to asymmetric execution ports and clusters. | Port-compatibility matching checker forbids duplicate grants/incompatible units; fair ready work eventually issues. | Ready set × capability mask × cluster × grant age. |
| CPU14-V003 | Force all sources into one PRF bank, then spread them; mix immediates, zero, and bypassed operands. | Bank-resource checker counts actual reads and retains losing operands without false readiness. | Bank conflict degree × source kind × read-port count × retry. |
| CPU14-V004 | Operand collectors capture one source while the second waits; producer completes, flushes, or its index is later reused. | Captured-value/generation ledger ensures partial operands remain valid only for the owning instruction. | Captured mask × wait length × producer generation × squash. |
| CPU14-V005 | Serial chains stay local or alternate clusters with configured remote latency. | Delivery-time checker verifies data arrives at the consume cycle and no hidden zero-latency path is assumed. | Local/remote × chain length × latency × selected unit. |
| CPU14-V006 | Predict deterministic bypass readiness, then vary arbitration/consumer placement; separately test variable-latency units. | Readiness promise implies guaranteed delivery or explicit cancellation/replay; no uncertain load wakes as an unconditional hit. | Wake kind × expected arrival × route grant × cancel. |
| CPU14-V007 | Complete more results than write ports, holding losers across branch squash and old-owner reuse. | Writeback ownership/value-retention checker ensures one durable write, correct busy clear, and no stale wakeup. | Producer set × write-port pressure × killed subset × delay. |
| CPU14-V008 | Replicated/banked PRF copies receive simultaneous writes, reads, and conflict replays. | Independent copies/read-port scoreboard proves all visible replicas agree for each live owner. | Bank/replica × read/write collision × broadcast mask × generation. |
| CPU14-V009 | Compare queue-balance and producer-locality steering under asymmetric cluster load and unavailable units. | Steering legality/fairness checker prevents starvation, orphan operations, or selection of unsupported routes. | Policy × load skew × producer location × critical-chain/independent stream. |
| CPU14-V010 | Saturate AGUs, DTLB ports, LSQ searches, cache banks, and MSHRs independently. | End-to-end request ledger ensures downstream backpressure retains each address/permission/identity correctly. | Limiting resource × load/store mix × page hit/miss × retry. |
| CPU14-V011 | Store address and data reach different clusters at different times; forwarding consumers and probes compete. | Byte-age/ownership checker preserves store assembly, forwarding priority, and commit-only visibility. | Address/data cluster pair × readiness order × load overlap × coherence event. |
| CPU14-V012 | Same-cycle multiple-load miss merging, store violation, load return, branch miss, and commit. | Unified age/recovery oracle selects safe squash and retains all surviving miss/writeback obligations. | Recovery-event combination × age ordering × queue pressure × completed mask. |
| CPU14-V013 | Run identical programs in centralized/banked/clustered modes with varied register ports and route latency. | Architectural trace/allowed-outcome equivalence; performance counters reconcile issue, retry, and retire counts. | Configuration × workload dependency class × operand-source distribution. |
| CPU14-V014 | Reset/quiesce with partial collectors, remote transfers, stalled writes, and pending coherent transactions. | Reset-domain ledger clears speculative routing while preserving required committed memory obligations. | Occupied structure × accepted transfer × reset type × stale response. |

## Adversarial and formal closure

Choose data that distinguishes every possible producer, and constrain physical allocations to force repeatable bank conflicts. Test arbitration losers for many cycles, not merely one. Cross conflict retries with branch recovery and queue-slot reuse. Keep remote latency explicit in both the DUT configuration and checker; unrestricted combinational routing would invalidate the timing experiment.

Reduced formal proofs cover grant exclusivity, operand retention, correct producer delivery, no duplicate issue, safe writeback ownership, and flush identity. Liveness assumes fair resource arbitration and eventual external responses, with bounds stated separately from safety. Do not assert eventual issue for an instruction whose required unit is permanently unavailable by configuration.

Graduate with all inherited suites, mandatory bank/cluster/route bins, checker-negative detection of a lost collector source and early busy clear, and [assessment](../../docs/assessment.md). Compare performance only after both configurations pass architecture and protocol checks. Report actual operand demand, route contention, AGU/DTLB/cache limits, and implementation timing evidence separately. Use [sources](../../docs/sources.md) for the research history and avoid presenting activity counts as measured silicon power.
