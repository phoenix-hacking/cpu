# CPU13 validation record

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

**Status: declared finite curriculum qualification complete.** The complete canonical campaign, positive-only UVM coverage, all eleven applicable interaction products, measured experiments, per-program fusion guards and actual-RTL bounded proofs passed the current source-bound aggregate validation. The [requirement ledger](verification/requirements.json) contains **12 checked rows, zero open rows and one conditional exclusion, CPU13-V008**. Those 12 checked rows are the eleven applicable V requirements plus the independent G001 graduation gate.

## Executed results

| Obligation | Validated result | Evidence |
|---|---|---|
| Canonical campaign | 751 outcomes over 35 build tiers: 694 positives and 57 exact checker failures | [Complete campaign](verification/evidence/canonical-campaign.json) |
| Positive UVM coverage | 408 positive databases; 134/134 ordinary bins hit; 10 illegal bins with zero hits; two ignored bins with zero hits | [Campaign bin counts](verification/evidence/canonical-campaign.json), [native coverage provenance](verification/evidence/coverage-report.json) |
| Feature interactions | 11 complete finite matrices, 5,592 legal cells, no missing cells | [Requirement bindings](verification/requirements.json) |
| Full-core measurements | 416 rows: 320 four-mode architectural observations and 96 default-capacity/alignment observations | [Measured experiments](verification/evidence/decode-experiments.json) |
| Actual-RTL bounded formal | Original 14 safety cases and all 84 required covers revalidated for current sources | [Formal evidence](verification/formal/evidence.json), [revalidation audit](verification/evidence/formal-revalidation/README.md) |
| Supplemental fusion guards | Eight canonical smoke controls covering 16 programs, plus eight exact omission negatives | [Guard certificate](verification/evidence/fusion-smoke-guards.json) |
| Aggregate graduation | Every applicable original requirement and G001 checked; only V008 is not applicable | [Graduation certificate](verification/evidence/graduation.json), [execution audit](verification/evidence/qualification-run/README.md) |

The original report records 120 source hashes and source-base revision `e5e8f8efc8cde8d1ac6339316d2c8a4f4a978921`. The 751 canonical outcomes preserve every CPU12 canonical command and all original UVM covergroup definitions. Changed full-core/frontend integrations run with both features off, fusion only, decoded cache only and both features on. The [inheritance certificate](verification/evidence/inherited.json) records the preserved commands, and the [checker certificate](verification/evidence/checker-negatives.json) records all 57 exact canonical negatives. Negative outcomes never contribute positive coverage.

V008 remains the original conditional exclusion because partial-hit merging and compaction are disabled. Whole-group slot ownership, partial consumption, branch termination, replacement and source handoff remain required and checked under V006, V007 and V012. The exclusion does not remove those behaviors from the stage contract.

## Per-program fusion activity and negative controls

The eight canonical smoke controls cover seeds 1 and 42 in all four feature modes, with two programs per run. Every fusion-enabled program recorded **two accepted pairs, two first-member completions and two second-member completions**; every fusion-disabled program recorded zero for all three counts. The [guard certificate](verification/evidence/fusion-smoke-guards.json) binds all 16 program observations to the matching current binary and positive-run records. The independent ISA checks also validate architectural state and retirement.

In these eight positive smoke databases, `fusion_cg.accepted_boundary.first` and `fusion_cg.accepted_boundary.second` each recorded **16 hits**: four hits per bin in each of the four fusion-enabled runs and zero in each disabled run. These are the raw counts from the smoke subset. The complete current report subsequently recorded 134/134 ordinary bins from all 408 canonical positive UVM databases, with no unhit ordinary bins.

The eight supplemental controls deliberately omitted the appended pairs from only program 1 or only program 2, with fusion enabled, both decoded-cache settings and both original seeds. Every run terminated with the exact `CPU13_FUSION_EMPTY` fatal ID and no normal `CPU13_CHECKED` marker. Each second-program omission preserved the first program's successful 2/2/2 observation. The existing helper produced a passing guard certificate, and its separate `--validate` invocation accepted the completed records. The controls use the matching current canonical binary and run identity; rejected runs contribute no coverage, and their temporary coverage output was discarded. These eight controls remain separate from the 751 canonical outcomes and the 57 original exact negatives.

## Coverage provenance and formal scope

The [coverage report](verification/evidence/coverage-report.json) records all 408 positive input hashes, **106,505 static native counter points across 153 source mappings**, and the reporting-tool identity. Its `counter_total` of **63,600,812,148** is the dynamic sum of counter values across those points. The static `points` inventory comprises branch, expression, line, toggle and covergroup counters; the 146 covergroup points comprise 134 ordinary bins, 10 illegal bins and two ignored bins. All ordinary bins were hit, with zero hits in both the illegal and ignored inventories.

Native merging retains every counter, including zero-valued counters. Source-path translation applies only to a separate annotation database and requires matching recorded local bytes. Raw coverage databases and run identities retain their original build paths. The pinned Verilator standard source is checked separately because the historical build snapshot did not independently hash that source.

The unchanged formal validator revalidated the preserved artifact from the [original GitHub formal job](https://github.com/phoenix-hacking/cpu/actions/runs/47898076010), produced for source commit `dc5e12b21c01aa01a37cae22d5a92645c276796c`. Genuine Python 3.12.16 and the recorded tools were restored at their matching filesystem paths. The validator accepted the current formal-source identities, tool bytes, exact commands, complete bounded safety and cover logs, SMT models and witnesses for all **14 actual-RTL safety cases and 84 reached covers** (98 cells). The [formal certificate](verification/formal/evidence.json) retains the original bytes. The [original raw proof archive](verification/evidence/formal-proof-archive.zip) preserves the exact 163-member GitHub artifact, including its models, logs, case records and cover witnesses. These original proof products were revalidated for byte-identical current formal sources. The [revalidation audit](verification/evidence/formal-revalidation/README.md) and [machine-readable record](verification/evidence/formal-revalidation/revalidation.json) preserve the artifact identity, runtime provenance, accepted command and output.

These solver results were produced by the original GitHub job and revalidated for the current formal sources; no new local safety or cover campaign is claimed. The incomplete local retry of `fusion-backend-kill-second` received no completion credit. All 17 existing formal acceptance tests also passed; those checks validate evidence handling and do not add hardware proof cases or covers. The annotated waveform in the [design review](design-review.md) retains its original source revision and recorded origin as a separate teaching artifact, with no additional proof credit.

## Earlier checkpoint and recovery

The checkpoint at `ae86d025d460a7737cc095ce12128c4f720e9336` preceded the CPU13-only UVM smoke stimulus and per-program guard changes. It had 747/751 validated canonical outcomes, 132/134 ordinary bins, 13/14 safety cases and 78/84 covers. Four seed-42 layout runs and `fusion-backend-kill-second` were incomplete. Their partial logs received no completion credit, and the two previously unhit fusion-boundary bins remained open.

Checkpoint `5b95dd1` exposed a separate stimulus problem: fusion-enabled smoke failed with `CPU13_FUSION_EMPTY`, while each completed fusion-disabled seed-1 mode retired 96 events across two programs. The pairs at `b4/b8` and `bc/c0` both crossed eight-byte fetch-word boundaries. The backend requires both members in one accepted allocation prefix. Checkpoint `e5e8f8e` inserted a common NOP at `b4`, moving the pairs to `b8/bc` and `c0/c4` while retaining the padding in deliberate omission variants. The guard condition and fatal ID stayed unchanged; additional fatal counts expose the checked and DUT-observed fusion activity.

A separate actual-core diagnostic then confirmed the grouping explanation. Across seeds 1 and 42 and variants 0 and 1, all four old-layout/cache-off programs recorded zero accepted pairs or member completions. All eight aligned fusion-enabled programs, covering both cache modes, recorded two checked pairs and two completions of each member per program. All eight aligned fusion-disabled programs recorded zero fusion activity. All 20 programs passed independent ISA, memory and CSR checks. The old layout retired 48 instructions per program; the common NOP made the aligned layout retire 49. The local `build/cpu13/fusion-smoke-debug/results.json` and `allocation-prefixes.json` record the run identities and actual allocation prefixes: neither old-layout pair shared a prefix, while both aligned pairs did.

At that diagnostic checkpoint, the native UVM rebuild and all eight current canonical smoke positives were still pending. The 20 diagnostic programs used a separate testbench and binary; they receive no credit toward the 751 canonical outcomes, positive UVM databases or eight supplemental omission negatives. The rebuilt canonical smoke controls subsequently passed with the same per-program 2/2/2 enabled and 0/0/0 disabled observations, and all eight supplemental omissions passed their exact rejection checks. Those results have their own source-bound records in the [guard certificate](verification/evidence/fusion-smoke-guards.json).

The UVM source change required fresh execution of all 428 UVM outcomes and regenerated positive coverage. The other 323 canonical commands and formal case sources were unaffected; their complete source-bound products still had to validate. The original 751 commands remained unchanged, with eight supplemental omission controls added separately. The final records above are based on completed current products, not the earlier checkpoint totals.

The original frontend GitHub interruption reached the 600-second host limit during the ordered 6,144-cell alignment/branch product. No assertion failure or incomplete log was reclassified as a pass. The resumable supervisor preserves simulator arguments and simulated-cycle watchdogs while recording its own source hash, host deadline, elapsed wall time and actual process exit. Its default two-hour host deadline accommodates the exhaustive product in the unoptimized simulator; a timeout never receives passing provenance.

The first aggregate command reached `CPU13_GRADUATION_PASS` and then failed in the generic coverage audit because CPU13 provenance was sent to the legacy validator. The audit now selects the unchanged CPU13 validator for CPU13 and retains the existing CPU1–12 path. Its [18-case regression](../../tools/test-coverage-audit.py) passed, including both audit consumers and rejection of changed CPU13 logs and sources. The [execution audit](verification/evidence/qualification-run/README.md) preserves the failed attempt and separately records the final retry; a finish-validator PASS alone never counts as complete graduation.

## Reproduction

```sh
make bootstrap
make qualification CPU=13 JOBS=1 CPU13_WORKERS=2
make graduation CPU=13
```

`qualification` executes or revalidates the canonical campaign, positive coverage, all finite products and measurements, supplemental guard controls and bounded proofs before generating and binding the aggregate certificates. `graduation` recomputes the stored results, validates the guard certificate without running new omission tests, and checks the closed requirement ledger. Missing, stale, partial or inconsistent evidence fails the gate. Reuse of the preserved formal artifact requires its recorded runtime, tool bytes and absolute command paths; the [formal revalidation audit](verification/evidence/formal-revalidation/README.md) records the matching environment and actual accepted command.

For the supplementary control independently:

```sh
python3 tools/test-cpu13-fusion-smoke.py
python3 tools/test-cpu13-fusion-smoke.py --validate
```

Focused acceptance tests reject incomplete or reordered inventories, weakened original obligations, lost covergroup definitions, incorrect fatal outcomes, unobserved per-program activity, malformed counters, ambiguous source mappings, stale sources, mismatched command identities and absent resumption metadata. These tests validate the evidence handling and do not count as processor functional coverage.

## Scope

Passing this stage's finite contract does not imply an unbounded whole-core proof, external ISA certification, arbitrary multiprocessor/RVWMO correctness, a complete OS boot, physical implementation signoff or absence of timing channels. The decoded cache retains authorized-byte fetch/translation/protection. Single-step is a boundary-observation control, not a Debug Module. Measurement activity is not physical power. General `verification_closure` remains `not_claimed`.
