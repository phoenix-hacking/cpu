# CPU15 wave one: qualified prediction and validation components

**The standalone first-wave milestone passed. The complete CPU15 stage remains
open.** This report summarizes the source-bound [wave certificate](verification/evidence/wave1.json)
and [raw archive](verification/evidence/wave1-run.zip). The executable validator
is authoritative; this derived report contributes no additional verification
credit.

- Execution source: [`13b9be194083`](https://github.com/phoenix-hacking/cpu/commit/13b9be19408381b2f3b6cfb9717b74adb70158e9).
- Evidence publication: [`961708277a48`](https://github.com/phoenix-hacking/cpu/commit/961708277a48f44a5a8156559e850931d060aef6).
- Qualification campaign: [GitHub Actions run 48383391351](https://github.com/phoenix-hacking/cpu/actions/runs/48383391351), completed successfully on December 9, 2026.
- Baseline: qualified CPU14 commit `60ebffe74b0cba539dd1f630b38361f8d4be9709`.

## Implemented boundary

The production SystemVerilog contains a PC/domain-tagged last-value predictor
with saturating confidence, committed and validated training, invalidation and
disable behavior. The separate tracker retains complete owner identities,
separates actual-value from ordering validation, permits only validated
oldest-owner commit, emits commit-only training and holds a replay request after
failure. Its additional store barrier includes newly admitted predictions on the
same edge. The [predictor contract](verification/value-predictor-contract.md) and
[tracker contract](verification/value-tracker-contract.md) define the caller
obligations and parameter limits.

Actual tracker training feeds the predictor in linked component scenarios.
Independent UVM models check public interface behavior. This scope contains no
CPU15 RISC-V program execution, operand-fabric integration, rename-checkpoint
restoration or runahead implementation. Component transactions count accepted
allocations, tracker commits and predictor updates.

## Native execution and coverage

All six positive runs passed, using three parameter profiles and two seeds.
Every declared ordinary native functional bin was hit in each profile's two-seed
union. Each profile retains 14 declared illegal bins, with zero hits; no
functional bins were ignored.

| Profile | Predictor entries | Confidence threshold | Tracker entries | Seeds | Ordinary bins hit/defined | Checks |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| Small | 4 | 1 | 2 | 1, 42 | 200/200 | 48,424 |
| Standard | 4 | 2 | 4 | 1, 42 | 200/200 | 48,988 |
| Larger | 16 | 3 | 4 | 1, 42 | 212/212 | 52,132 |

The positive executions contain **149,544 checks**, **11,235 sampled cycles**
and **2,990 accepted component transactions**. The archive preserves six complete
native coverage databases, with 228,794 counter records and 42,674,101 raw bytes
before lossless compression. Counter records include nonfunctional and
zero-valued counters. The two seeds for each binary have the same complete
counter inventory.

Three independently compiled changes to the actual production RTL were rejected
at exactly the expected first failure. These negative executions contribute no
functional coverage.

| Actual RTL defect | Required observed checker |
| --- | --- |
| Permit squashed training | `CPU15_W1_TRAIN_GATE` |
| Remove the ordering-validation commit gate | `CPU15_W1_VALIDATION_GATE` |
| Compare only the low eight bits of the actual-value owner | `CPU15_W1_OWNER_MATCH` |

All six strict production-RTL lint configurations passed. The standard CI
partition also passed 68 evidence-boundary tests covering malformed or altered
receipts, source identities, tools, native coverage, archives and formal
contributions. Those tests validate the evidence machinery and add no hardware
execution credit. The two exact pinned UVM framework notices are retained;
unexpected warnings and ambiguous failure sequences are rejected.

## Bounded formal contribution

The [formal certificate](verification/formal-wave1/evidence.json) and
[formal archive](verification/formal-wave1/evidence-run.zip) preserve actual-RTL
models, queries, solver logs, source snapshots and concrete witnesses. The
campaign passed **10 primary safety assertions in two cases** and reached all
**12 named cover goals**. The predictor horizon is 16 modeled states and the
tracker horizon is 12 modeled states. One real squashed-training mutation
produced the exact expected counterexample within a four-state bound.

The formal configurations reduce capacities and widths and retain explicit
environment assumptions, including fresh abstract owner labels within the
horizon. Full-width owner behavior is also exercised by native tests. Unbounded
proof, integrated architectural behavior and whole-core physical lifetime remain
outside this component result.

## Evidence integrity and inherited baseline

The outer certificate binds 36 execution-source inputs, six native binaries,
their exact build and run commands, compiler/UVM identities, raw logs, native
counters, real RTL mutants and the independently revalidated formal contribution.
Its 60 artifact members contain 235,224,997 uncompressed bytes; the published ZIP
is 52,567,708 bytes. The ZIP SHA-256 is:

```text
5697bfcbe7eb70f2230e2051ed98e4c27b37eb09bff07d2871cab44f2e9493d5
```

All **6,992 protected CPU14 source, artifact and metadata bindings** are preserved.
The original CPU15 lesson and verification-plan text, all 13 requirement IDs and
their complete interaction obligations are preserved. Every original requirement
remains `open`, and global CPU15 core status remains `not_implemented` /
`specified_only`. The certificate records `stage_graduation: open` and
`verification_closure: not_claimed`.

Recheck the published result from the repository root:

```sh
make -C cores/cpu15 validate
```

That operation revalidates the archived evidence without rebuilding or running
the native binaries. To execute a fresh complete local campaign:

```sh
make -C cores/cpu15 bootstrap
make -C cores/cpu15 wave1 JOBS=2
```

## Next implementation milestone

The [next integration plan](integration-next.md) starts with one outstanding
prediction for a plain integer load at the real ROB head. A real dependent ALU
operation must consume the guess before the authoritative load result arrives.
Correct validation must permit retirement; a mismatch must recover the actual
rename/restart state and suppress the failed prediction on re-execution. The
additional store barrier must act before an irreversible physical or coherent
request is formed. An equality-plus-order-revocation case must block same-edge
retirement and training.

After that milestone, the [implementation waves](wave-plan.md) still require
broader prediction integration, runahead entry/explore/restore, poison handling,
temporary stores, reserved demand capacity, inherited regressions and all
original stage experiments. This first-wave qualification does not graduate
CPU15.
