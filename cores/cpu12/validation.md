# CPU12 validation: finite graduation completed

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

**CPU12 has passed all 17 rows of its declared finite graduation contract.** This record describes newly executed qualification of the reconstructed four-wide core and frontend. The [publication history](../../docs/cpu11-cpu12-publication.md) separates the earlier source loss and failed reporting job from this source-bound result. The [qualification method](../../docs/cpu11-cpu12-qualification.md) explains the finite scope and acceptance rules.

## Recorded campaign

The [canonical campaign certificate](verification/evidence/canonical-campaign.json) validates every original and added run against its exact command, current binary, source inputs, runner, log and raw coverage. The original 146-run baseline remains intact.

| Observation | Current result |
|---|---:|
| Accepted canonical outcomes | 199/199 |
| Positive runs | 181 |
| Exact expected checker failures | 18 |
| Compiled tiers | 29 |
| Positive UVM databases | 102 |
| Ordinary functional bins hit | 126/126 |
| Positive-run illegal-bin hits | 0 |
| Complete scenario products | 14 |
| Legal scenario cells | 9,544 |
| Scenario groups | 26 |
| Checked graduation rows | 17 |
| Open or inapplicable graduation rows | 0 |

The normal report marker is `PASS CPU12 report: 199 runs, ordinary functional bins 126/126`. The defined bin inventory includes both the inherited CPU11 environment and CPU12's own frontend environment; dropping either source cannot reduce the qualification denominator.

## Reconstructed frontend and ownership checks

Request classification now distinguishes resident and already outstanding demand bytes before physical arbitration, while retaining priority for a real new demand. Initial prefetch scan candidates remain pending until demand-page authorization exists. Passive probe and allocation/release observations expose actual request and FTQ identities; independent monitors also observe the real cache/lower offer, ready and response boundaries.

The complete [scenario domains](verification/matrix-domains.json) and [test map](verification/tests.md) cover joint FTQ cursor relations, physical wrap, pressure, mixed-width instruction layouts, accepted backing-predictor owners, prediction history/RAS repair, indirect targets, omitted controls, prefetch arbitration, permissions, synchronization, four-lane acceptance and reset. The owner-return products use actual accepted lookups and physical allocations; the checker distinguishes live, recovered-stale and consumed-stale owners at their return edge.

Each configured positive must cover its own complete legal group. The validator independently rebuilds the finite products and documented causal exclusions. The 6,144-cell layout product checks encoded bytes and first-taken control behavior. Predictor and backend products add table/history/RAS transitions and the four-lane dependency, resource and fault boundaries.

Some component products prepare legal controller, predictor or checkpoint metadata to isolate a transition. The [preparation guide](verification/matrix-preparation.md) identifies that scope. Allocations, accepted lookups, decoded/backend owners and accepted physical transfers still come from actual DUT execution. The natural training and full-core campaigns separately check integration; prepared metadata is not described as a naturally reached workload state.

## Inherited architecture and checker gates

[CPU12-G001](verification/evidence/inherited.json) binds CPU12's own architectural, memory-speculation, coherent two-hart, translation/exception, interrupt and quiesced-reset campaigns. Reusing CPU11 modules or test definitions does not substitute CPU11's result for execution on CPU12.

[CPU12-G002](verification/evidence/checker-negatives.json) requires all 18 exact checker rejections with same-binary unmodified controls, including early FTQ reuse and obsolete refill rejection. Wrong fatal identifiers, unrelated simulator failures, a positive completion, missing controls or rejected-run coverage fail the gate.

## Matched full-core measurements

[CPU12-G003](verification/evidence/frontend-experiments.json) records **384 full-core measurement rows**: eight fixed programs, FTQ depths 2/8, prefetch disabled/enabled, prediction disabled/enabled, external response delays 0/7/31, and seeds 1/42. These form **192 configuration cells with both seeds present**.

There are **16 architectural comparison groups** (eight programs by two seeds), each with 24 frontend/timing configurations. Every retirement is checked by the independent SystemVerilog ISA model. All configurations in a group agree on complete exposed CSR state, all 32 integer and 32 floating-point registers, terminal PC, retirement count and the exact architectural byte map. Only `mcycle` is normalized.

Prefetching has workload-dependent costs as well as benefits. Across the 192 seed-specific prefetch-off/on pairs with the other parameters fixed, enabling prefetch produces fewer cycles in 131 pairs, the same cycles in 26, and more cycles in 35. Two directly reproducible rows illustrate the range:

| Program | Fixed configuration | Prefetch off cycles | Prefetch on cycles | Retirement records in either run, including terminal trap |
|---|---|---:|---:|---:|
| Profile 28: instruction lookahead | FTQ 2, prediction enabled, response delay 7, seed 1 | 4,794 | 3,405 | 672 |
| Profile 19: learned memory dependence | FTQ 2, prediction enabled, response delay 7, seed 1 | 1,977 | 1,996 | 120 |

These comparisons use the recorded simulation cycles and identical architectural work. Each run has one independently checked terminal trap record, included in the table's retirement-record count. The report counts architectural instructions as `retired - 1` and computes architectural IPC from that instruction count divided by cycles. Its separately named `retirement_event_rate` retains the ratio of all retirement records, including the trap, to cycles. The full certificate preserves every row, request count, occupancy and frontend event count. Useful/late counters are event observations, not a per-request accuracy fraction; one accepted prefetch may contribute more than one observed use or late event.

Eight immutable predictor-only trace patterns separately record static-fallthrough, fast and backing accuracy over 256 predictions per trace at both seeds. Those outcome denominators are separate from full-core IPC and frontend stalls. The measurements make no claim about silicon frequency, area, power or universal speedup.

## Reproduce and revalidate

From the repository root:

```sh
make bootstrap
make qualification CPU=12 JOBS=1
make graduation CPU=12
```

`qualification` executes all 199 outcomes, merges only successful UVM databases, records the normal campaign report, recomputes all finite scenario products and the three additional gates, then binds the requirements. `graduation` reads the current binaries, logs, sidecars, raw coverage and emitted witnesses again. Missing transient products require reproduction; editing a status or copying an old certificate cannot establish completion.

The supplemental unit-interaction report describes smaller measured products and marginals. This subset report does not establish broader obligations; the complete scenario certificates and graduation gates do that work. The earlier [CI audit](verification/evidence/ci-audit.json) remains historical and is not credited to the reconstructed source.

## Scope

This result qualifies the explicit finite curriculum contract on the implemented RTL. It does not prove every program, arbitrary owner population or multiprocessor interleaving, establish unbounded whole-core correctness or external ISA certification, demonstrate a Linux userspace/SMP boot, or provide physical implementation signoff.
