# CPU15 current status

CPU15 has a working, scoped value-prediction and architectural-runahead implementation on the CPU14-derived four- and six-wide cores. **The current implementation and eight finite qualification campaigns pass; the complete CPU15 curriculum stage remains open.** The maintained commands, campaign index and remaining work are below.

This page supplements the preserved historical READMEs and requirement register. Those files are inputs to earlier source-bound certificates, so they are deliberately retained at their certified versions. Their old `planned` labels do not describe the implemented work summarized here.

## Accepted evidence

The current index revalidates every listed certificate against the actual current source bytes and its archived build receipts, execution logs and results. The first seven campaigns below qualify the preserved original CPU15 implementation. The final policy campaign qualifies the new derivative separately. Different evidence types have different scopes; their counts must not be added together to produce a CPU coverage percentage.

| Campaign | Accepted result | Scope and evidence |
|---|---|---|
| Integrated warm reset | Two seeds, six reset profiles each; 588 architectural retirements; 48 coherent stores; 12 rejected stale duplicates while a fresh owner is live; 34/34 ordinary bins per seed; exact restore-corruption negative | [Recovery](cores/cpu15/validation-recovery.md). These native executions were recovered from the prior work and their certificates and semantic corruption controls were revalidated. |
| Trigger return states | Four- and six-wide cores, two seeds and 16 programs per execution; 3,904 architectural retirements and 3,660 trace comparisons; 62/62 ordinary bins per execution; exact checkpoint-restore negative | [Trigger matrix](cores/cpu15/verification/trigger-completion/README.md). Genuine physical returns in ENTRY, EXPLORE, DRAIN and RESTORE, with short and delayed provider profiles. |
| Prediction consumers | Two seeds, 48 programs; 16 distinct correct/wrong × consumer × validation-order cells; 1,398 architectural retirements; 932 exact disabled/enabled comparisons; 32 predictions and 240 independently authorized stores | [Prediction matrix](cores/cpu15/verification/prediction-completion/README.md). Actual ALU, branch, dependent-address and direct store-data consumers; real operand-route corruption is detected. |
| Explorer poison and bytes | Two seeds, 15,324 product cells per seed; all ordinary bins hit; six distinct real RTL faults detected | [Explorer matrix](cores/cpu15/verification/explorer-completion/README.md). Actual explorer, operand map and temporary-store RTL, independent instruction/dependency/byte-history oracle. This is an engine campaign, with separate full-core visibility witnesses preserved. |
| Architectural controls | Two seeds, seven boundaries with enabled/disabled comparisons; 896 retirements and 448 exact comparisons; 24/24 ordinary bins per seed; real missing-flush fault detected | [Control matrix](cores/cpu15/verification/control-completion/README.md). FENCE, FENCE.I, SFENCE.VMA, SATP, MRET, SRET and ECALL boundaries on the actual six-wide core. |
| Adapter pressure | One, two and four exploration slots; two seeds; 36 parameterized cells and 72 observations; 12/12 ordinary bins per execution; real starvation fault detected | [Adapter service](cores/cpu15/verification/adapter-pressure/README.md). Exact owner histories and queued demand progress under two explicit bounded provider envelopes. |
| Actual adapter bounded safety | 13 independent and 10 production assertions; eight covers reached; exact canceled-fill negative | [Formal adapter](cores/cpu15/verification/formal-adapter/README.md). Safety bound 12 states, negative bound 10; no unbounded liveness or external-provider fairness claim. |
| Privileged policy and domain ownership | Four positive executions; 1,142 independently checked retirements; 250 exact enabled/capped comparisons; 36/36 ordinary bins, five illegal defaults at zero; two exact production faults detected; strict lint at widths four and six | [Policy core campaign](cores/cpu15/verification/policy-completion/README.md). Native scope is six-wide. Thirty parser controls, 23 archive-corruption controls and a fresh source-only checkout validation also pass. |

All newly accepted native functional campaigns report zero hits in their declared illegal bins. The archive validators also reject changed sources, missing outcomes and invalid provenance; the recovery and trigger validators each passed 23 rehash-consistent archive-corruption controls. Passing a finite declared inventory is evidence for that inventory, not for an undeclared cross-product.

The earlier [wave-one](cores/cpu15/verification/wave1-testplan.md), [wave-two](cores/cpu15/verification/wave2/README.md) and [wave-three](cores/cpu15/verification/wave3/README.md) evidence remains preserved and validated. Wave three includes four mechanism ablations, inherited disabled-path and prediction regressions, coherent-memory checks and full transport ownership. The full curriculum metadata/link check also passes for all 28 CPUs and 349 named scenarios.

## Software-controlled implementation

The new `cpu15_policy_core` adds a retired machine-mode control interface. CSR `0x7c0` controls value prediction and runahead with bits 0 and 1; CSR `0x7c1` holds a twelve-bit software domain label. Both preserve the external configuration caps. Policy changes occur only at legal instruction retirement, and denied U/S accesses leave policy unchanged. The full internal domain combines effective data privilege with the software label, including the MPRV/MPP case.

The accepted native programs exercise real software enable/disable and retraining, colliding domain labels, all six CSR forms, delayed retirement, lower-privilege denial and actual nonzero-domain runahead. The implementation and its explicit ownership contract are in the [policy RTL guide](cores/cpu15/rtl/policy_integrated/README.md). The original core's source-bound certificates remain valid for their original source/configuration scope; the policy derivative has its own new evidence and still needs the broader inherited and recovery products.

## Supported implementation boundary

Value prediction is admitted for a plain integer load at the ROB head. Runahead admission is a real unresolved ROB-head plain integer load in machine mode with bare translation, no active PMP configuration, hart zero and centralized operand delivery. Runahead excludes a live value-prediction cohort. The combined program exercises both mechanisms sequentially. The ordinary inherited execution path has a broader contract. See the [implementation contract](cores/cpu15/rtl/runahead_integrated/README.md).

The adapter has a single ordinary slot shared by the trigger and normal demand; its separate exploration slots reserve capacity for instruction and prefetch traffic. The pressure campaign proves bounded progress for a queued normal demand under its stated provider envelope. It does not claim two simultaneously live ordinary requests or a bound for an arbitrary external memory provider.

## Reproduce and review

From the repository root:

```sh
# Revalidate all published current campaigns, without recompiling.
make -f cores/cpu15/current.mk validate

# Install the pinned native and formal toolchains, then execute all campaigns.
make -f cores/cpu15/current.mk bootstrap
make -f cores/cpu15/current.mk verify JOBS=1

# Individual native targets: recovery, trigger, prediction, explorer,
# control, policy, adapter-pressure. The bounded proof target is adapter-formal.
make -f cores/cpu15/current.mk trigger JOBS=1

# Deliberately fails until the original full-stage obligations are closed.
make -f cores/cpu15/current.mk graduation
```

The [current index](cores/cpu15/verification/current/evidence.json) binds the accepted certificates and archives. The [current qualification guide](cores/cpu15/verification/current/README.md) explains the preserved historical metadata. The [current CI workflow](.github/workflows/cpu15-current.yml) builds the six new native campaigns separately and removes published receipts before running, so a failed run cannot upload a stale passing certificate.

## Completion estimate and remaining work

**Engineering estimate: approximately 75% complete, with approximately 25% remaining**, for the finite CPU15 curriculum implementation and qualification. This estimate reflects substantial implemented and checked work; it is not test coverage, a probability of correctness, or ASIC signoff. The earlier 55–60% estimate preceded acceptance of the reset, trigger, consumer, explorer, control and pressure products. The new privileged-policy implementation and its accepted execution evidence account for the subsequent advance from approximately 70%.

The original [requirement register](cores/cpu15/verification/requirements.json) still has **13 open rows**: twelve scenario products and the graduation gate. Each is a broad full-stage contract. The maintained [remaining-work ledger](cores/cpu15/verification/current/remaining.json) maps accepted products and unresolved obligations to every original ID; no row is silently dropped or treated as complete because one finite fixture passes.

Priority work remains:

1. Carry the new policy core through the broader inherited and architectural UVM regressions, including the older core's complete trigger/reset products and the remaining domain/enable/speculative-access interactions. The implemented software controls and their finite native qualification are complete.
2. Complete reachable recovery coincidences and integrated identity lifetimes: branch/value-failure/trap/interrupt/trigger-return priority, active-prediction reset, repeated warm epochs, ROB/PRF reuse and certified transport recycling. Excluded combinations need explicit architectural reachability arguments.
3. Finish integrated confidence/replacement products and resolve older-store/fence ordering cases against ROB-head-only prediction admission. Compose adapter bounds with the supported integrated service contract.
4. Complete the architectural UVM campaign and cumulative inherited executable/software suites on the supported configurations, retaining the highest applicable prior software level.
5. Measure useful, late and useless fills, pollution, prediction lead time and extra work on pointer, independent-miss, streaming and compute controls. Sweep confidence, table size, entry age and exploration budget. The present mismatch-heavy correctness workload demonstrates overhead, not a performance win.

CPU16 is outside this work. CPU15 graduation requires independently reproducible evidence for the remaining obligations and a final reviewed source/requirements audit.
