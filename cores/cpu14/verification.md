# CPU14 verification plan

**Status: all fourteen original CPU14 scenarios and CPU14-G001 are checked for the declared finite stage contract.** [Lesson](README.md). Inherit [CPU13](../cpu13/verification.md), retaining centralized, banked and clustered architectural comparisons.

The [qualification contract](verification/qualification-contract.md), [validation record](validation.md), [final certificate](verification/evidence/qualification/graduation.json) and [requirement ledger](verification/requirements.json) bind the completed implementation to actual executions, raw coverage, exact checker controls, bounded proofs and observed teaching traces. Native and inherited campaigns, the separate width supplement, preserved historical waves and auxiliary proof lemmas retain distinct scopes and counts.

The qualified core includes bounded LSQ search, checked exact-access DTLB ports, banked data-cache admission, actual-backend same-edge recovery, occupied reset/quiesce and provider-coordinated epoch recycling. Original wave-one/two RTL and evidence remain available. Completion is finite curriculum qualification; unbounded whole-core proof and physical implementation are outside this contract.

Every original environment paragraph, scenario row, interaction product and graduation statement below remains byte-for-byte normative. The final gate checks the preserved baseline before accepting any completion state.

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
