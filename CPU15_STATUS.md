# CPU15 current status

CPU15 has a working, scoped value-prediction and architectural-runahead implementation on the CPU14-derived four- and six-wide cores. **The complete CPU15 curriculum stage remains open.** This current status page supplements the preserved historical READMEs and requirement register; it does not change their contracts or invalidate their source-bound evidence.

## Current evidence

| Work | Qualified scope | Evidence |
|---|---|---|
| Predictor and validation tracker | Confidence, committed training, complete owner matching, value/order validation, replay and store barrier components | [Wave one](cores/cpu15/verification/wave1-testplan.md) |
| Integrated value prediction | Actual early ALU/branch/address work, inclusive mismatch replay, equal-value coherence-order revocation, killed late responses and independently checked architectural stores | [Wave two](cores/cpu15/verification/wave2/README.md) |
| Architectural runahead | Actual fetched instructions, committed integer/FP checkpoint and restore, poison propagation, temporary stores, reserved request capacity, coherent prefetch fills and full transport ownership | [Wave three](cores/cpu15/verification/wave3/README.md) |
| Actual adapter bounded safety | Fresh bounded proof passed: 13 independent plus 10 production assertions, eight covers, exact canceled-fill negative | [Adapter proof scope](cores/cpu15/verification/formal-adapter/README.md) |
| Expanded integrated recovery | Six-profile controller-state/reset matrix is under execution; no additional passing result is claimed yet | [Recovery report](cores/cpu15/validation-recovery.md) |

The existing wave-three certificate reports **12 native builds, 16 passing positive executions, four exact checker-negative executions, six strict production lint configurations, and 642 native counters across 16 databases**. Its source-bound archive contains the four mechanism ablations, inherited disabled-path and prediction regressions, transport-guard cases, and one integrated warm-reset case. These are finite checked configurations, not whole-stage closure.

The source scope remains explicit: runahead admission is a real unresolved ROB-head plain integer load in machine mode with bare translation, no active PMP configuration, hart zero and centralized operand delivery. It excludes a live value-prediction cohort. The combined program exercises both mechanisms sequentially. The ordinary inherited execution path has a broader contract. See the [implementation contract](cores/cpu15/rtl/runahead_integrated/README.md).

## Completion estimate

**Current conservative estimate before accepting this new recovery tranche: approximately 55–60% complete, or 40–45% remaining**, for the finite CPU15 curriculum implementation and qualification. This is an engineering work estimate; it is not a measured test-coverage percentage, probability of correctness, or ASIC signoff estimate. The report will update the estimate after new evidence is accepted.

The original [requirement register](cores/cpu15/verification/requirements.json) still has **13 open rows**: twelve scenario products and one graduation gate. Each row combines implementation, independent checks and interaction coverage. An open row can therefore contain substantial implemented and verified work while retaining uncovered obligations.

## Next work, in order

1. Complete integrated reset and recovery interactions: trigger returns in every controller state, outstanding-response variants, delayed old identities, and reachable branch/value-failure/trap/interrupt coincidences. Give reviewed reachability reasons for combinations excluded by the admission contract.
2. Finish prediction consumer/timing and confidence-policy products: direct store-data consumers, both validation orders for every consumer kind, real fence/older-store causes, and complete integrated training/replacement tests.
3. Extend explorer and memory-pressure qualification: both operand poison inputs, every load/store width and byte-overlap cell, full reserved-budget pressure, bounded demand progress under an explicit provider service contract, and identity exhaustion/reuse.
4. Connect and qualify privileged disable and domain transitions at their architectural boundaries, then complete the architectural UVM environment and full inherited executable and appropriate Linux/VM suites on the supported configurations.
5. Run useful-work experiments across dependent pointer chains, independent misses, streams and compute controls. Sweep confidence, table size, entry age and exploration budget; report useful/late/useless fills, traffic and replay costs. The current mismatch-heavy correctness fixture does not demonstrate a speedup.

CPU16 is outside this tranche. CPU15 graduation will require independently reproducible evidence for all remaining obligations and a final source/version audit.
