# CPU8 advancement assessment evidence

This review binds the unchanged criteria in `docs/assessment.md` to executed evidence; it does not assign a human oral-exam score or physical-design signoff. The authoritative prerequisite and source fingerprints are in `qualification.json`.

## Mechanism, implementation and inherited behavior

CPU8 overlaps independent operations while retaining a single pending writer per architectural name. A captured source keeps its producer identity until its value arrives; once captured, a younger architectural writer cannot change that operand. The ordered completion queue retains results until the oldest instruction may retire. Completion can unblock dataflow without changing architectural state or releasing WAW exclusion. The implementation and precise-exception lesson are documented in the original CPU8 README and source references.

The cost of the baseline policy is visible in WAW blocked lanes and completion-head waits. Independent younger work can finish while the oldest long operation blocks retirement. The scoreboard cannot obtain the additional name versions available in the later renaming stages. These limitations accompany the measured benefit rather than being excluded from the experiment.

| Assessment / mandatory advancement criterion | Executed or reviewed evidence |
|---|---|
| Contract and readable implementation | Original G001 contract, production SystemVerilog ownership and original lesson/source provenance |
| Inherited and stage suites | Original G002 archive: all declared native/ISA/inherited/SMP tiers and seeds, canonical source/build/run validation |
| Independent checker negatives | Original G003 architectural early-write and stale-completion observer failures; actual WAW RTL mutation |
| Every mandatory scenario | All twelve V rows and G004 complete interaction bindings, including source readiness, queue holes/reuse, result backpressure and recovery |
| Explicit remaining adversarial products | New production-backend store address/data readiness and full-queue/branch-redirect products, plus production frontend FIFO-full redirect evidence |
| Reproduced failure and repair | Original G005 serial-head RTL defect/repair, plus three source-bound formal mutant counterexamples and repaired implications |
| Controlled utility and reached limit | Original G006 five exact-retirement-trace paired workloads, default eight-entry pressure, and independent stall categories below |
| Formal safety and nonvacuity | G008 actual-source reset and inductive invariants, 13 reset-reachable covers, separate eventual-service rank theorem |
| Exact solver inputs | Original during/after observations, separately identified byte-exact restoration, and new before/after raw-versus-archive observations; every accepted query mapped to its exact input |
| External platform qualification | G009 configured actual OpenSBI/Linux through userspace with two-hart startup and synchronization |
| Teaching artifact | Exact div/add/ld/addi production-backend trace, independent architectural ledger and explicit oldest-fault state |

## Explicit adversarial-clause mapping

The immutable earlier supplement README broadly attributed independent address/store-data readiness and all full-queue recovery combinations to inherited evidence. Reinspection found that CPU8 did not execute the CPU9-specific store-readiness matrix, and the prior full-queue fault products did not establish simultaneous branch redirect and offered dispatch at full occupancy. The new adversarial and frontend supplements close those concrete gaps. This assessment supersedes that historical statement without changing the source bytes bound by the earlier proof and lesson receipts.

The production frontend contributes 18 further cases: full-FIFO holds of 0/1/8 cycles, response delays of 0/1/7 cycles and post-recovery dispatch widths of one/two. Each case observes a naturally full four-entry FIFO at public redirect, a separately accepted fetch surviving a second redirect and being discarded as stale, and four exact surviving-target PCs/instructions. All 72 target dispatches are checked against literal independent values. The backend and frontend each include two exclusive negative-observer runs; their receipts are checked separately and contribute no positive coverage.

| Original G007 clause | Exact evidence and independent observation |
|---|---|
| Distinguishable old and pending values | V002: seven writer classes, three source slots and the complete declared producer-state/wait matrix; actual producer values must differ from old committed bits. The new store products separately enforce this for address and data. |
| Independent address and store-data readiness | `adversarial/results.json`: actual decoded `sd x2,0(x1)` in 30 cells per geometry, four committed/pending combinations, both release orders when both are pending, waits 0/1/7 and success/kill. Ready bits, producer identities, captured values, head-only issue and retired memory metadata are checked independently. |
| Queue-full conditions crossed with redirect | `adversarial/results.json`: 768 four-entry and 49,152 default eight-entry products. Every physical head and branch age crosses all other-entry completion masks, 0/1/2 offered dispatches and stalled/enabled retirement. Full occupancy and branch redirect are explicitly observed on the same sampled edge, both dispatch lanes are suppressed, and the exact surviving prefix is checked. The frontend supplement separately covers its four-entry decoded FIFO. |
| FU completion crossed with output backpressure | V007 and the validated backlog2 actual-unit retention supplement: 3,630 cells cover all nonempty five-port subsets, arbiter starts, result signs and 0/1/8 output holds. Every held result payload/identity remains stable, second requests remain blocked, and each winner disappears exactly once. |
| Small circular queues and reuse | Two-entry formal model, four-entry lesson and new four/eight-entry recovery products. Each new full-redirect case reuses every slot and architectural name before draining legitimately late killed responses; each new owner must retire exactly once. Full-name lifetime/reset products remain prerequisites. |
| Five formal safety properties, arbitrary completion delay, separate eventual service and nonvacuous holes | Original G008 is accepted only through the actual-source reduced formal checker, explicit reachable covers, rank/service theorems and exact solver-input audit. The new interface simulations do not replace those proofs. |
| Inherited suites and assessment | All 18 previously checked original rows remain exactly equal to the validated historical closure. Their complete native/ISA/platform/SMP, independent-checker, failure/repair and controlled-resource archives are rederived, and all 20 prerequisites to G007 are required. |
| Exact lesson trace | `lesson/results.json` and the precisely observed fault boundary below; older divide/add state survives, faulting load and completed younger addi do not commit. |
| Required negative-checker experiments | G003 raw controls fail exclusively at `CPU08_UNIT_PRECISE_STATE` for early architectural write and `CPU08_UNIT_ORDERED_VALUE` for stale completion. New readiness and redirect controls separately demonstrate that the supplemental observers reject their intended corruption before any positive cell. |
| Separate scoreboard and head metrics | The controlled counter table below reports RAW cycles, WAW/full blocked lanes and incomplete-head cycles separately, with identical architectural traces for each paired workload. |
| Historical and architectural context | Original CPU8 lesson and `docs/sources.md`, both source-fingerprinted by the qualification. No human oral-exam score is inferred. |

## Precisely observed fault boundary

The initialization commits x6=84, x7=7, x9=7, x10=9, x12=0x90000000 and old x13=99. In the four-instruction lesson, the younger add completes at cycle 28 and addi at cycle 29, while the older divide does not complete until cycle 32. Six cycles have an unfinished head and a completed following entry. The divide and add retire in order at cycle 33; conservative load service is authorized at cycle 34, produces cause 13 at cycle 35, and traps at cycle 36. The handler-visible state is x5=12, x8=16, x11=0 and x13=99. The completed younger addi value 1 is discarded.

The trace injects the load page-fault response at the actual backend execution boundary. It does not claim a speculative page walk or replace inherited translation/privilege tests. All 32 integer registers are checked after every clock against an independent expected retirement ledger. Raw events are in `lesson/lesson.log.gz`; 1,308 independent checks were performed.

## Controlled measurements

Workloads 0–4 are the original versions, pressure, FP versions, serial memory and compressed-stream fixtures. Baseline 0 enables concurrent dispatch; baseline 1 admits one outstanding instruction at a time in the same production core. Each pair has an identical checked retirement trace and final architectural state. Cycles are simulated costs, not application IPC or physical-frequency results.

| Workload | Baseline | Cycles | RAW wait cycles | WAW blocked lanes | Full blocked lanes | Incomplete-head cycles | OOO completions |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | 0 | 842 | 74 | 619 | 0 | 767 | 36 |
| 0 | 1 | 1129 | 0 | 0 | 0 | 944 | 0 |
| 1 | 0 | 889 | 2 | 0 | 309 | 613 | 72 |
| 1 | 1 | 1241 | 0 | 0 | 0 | 872 | 0 |
| 2 | 0 | 355 | 30 | 0 | 0 | 153 | 2 |
| 2 | 1 | 405 | 0 | 0 | 0 | 196 | 0 |
| 3 | 0 | 1408 | 1139 | 0 | 1043 | 1263 | 113 |
| 3 | 1 | 1909 | 0 | 0 | 0 | 1554 | 0 |
| 4 | 0 | 534 | 0 | 0 | 264 | 414 | 54 |
| 4 | 1 | 817 | 0 | 0 | 0 | 596 | 0 |

RAW/head counters count cycles; WAW/full counters count blocked dispatch-lane opportunities. The categories can overlap and are never summed. Workloads 1, 3 and 4 reach all eight default queue entries; the formal and lesson configurations use two/four entries to expose circular reuse and completion holes. The reduced proof retains all five unit ports, both lanes and 64-bit data/identity comparisons, but limits architectural names and allocated lifetimes as declared in the supplement README.

## Reproduce and inspect

```sh
python3 tools/cpu08-backlog7-formal-completion.py check
python3 tools/cpu08-backlog7-inputs.py check
python3 tools/cpu08-backlog7-adversarial.py check
python3 tools/cpu08-backlog7-frontend.py check
python3 tools/cpu08-backlog7-lesson.py check
python3 tools/cpu08-backlog5-metrics.py check
python3 tools/cpu08-10-backlog7-boot.py check --cpu 8
python3 tools/cpu08-backlog7-graduation.py check
```

These archive checks need only ordinary Python and the committed repository. Execution commands and compiler/solver fingerprints remain in each evidence record. Self-test modes exercise damaged command, source, observation and proof records. The proof replay requires the declared SystemVerilog frontend and solver; simulation replay requires Verilator. No simulator, solver, generated binary or private build tree is required to review the archives.
