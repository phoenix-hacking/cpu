# CPU13 validation record

**Status: executable implementation with finite qualification in progress.** All eleven applicable feature interaction products have been recomputed from current-source simulation evidence: 5,592 legal cells, with no missing cells. V008 remains the original conditional exclusion because partial-hit merging and compaction are disabled. The complete inherited campaign and aggregate graduation gate must still finish before this page claims stage completion.

## Executed feature evidence

- [Requirement bindings](verification/requirements.json) retain all twelve original V rows and the independent G001 graduation gate.
- The eleven `verification/evidence/matrix-V*.json` files bind their full legal products to actual canonical logs, compiled sources and exact observation counts.
- [Full-core measurements](verification/evidence/decode-experiments.json) contain 320 four-mode architectural observations and 96 default-cache capacity/alignment observations.
- The [design review](design-review.md) explains the measured improvements and regressions and preserves an annotated real solver waveform.

The [original GitHub formal job](https://github.com/phoenix-hacking/cpu/actions/runs/47898076010) passed all 14 actual-RTL safety cases and 84 required covers for source commit `dc5e12b21c01aa01a37cae22d5a92645c276796c`. Its full raw artifact has been inspected, including the original backend's 275 assertions per case at bound 18. Current local graduation requires its own complete source/tool/command-bound formal validation; a remote job label alone is insufficient.

## Last completed coverage checkpoint

The figures in this section were recorded at `ae86d025d460a7737cc095ce12128c4f720e9336`, before the CPU13-only UVM smoke stimulus and its per-program fusion guard changed. The updated UVM source requires a fresh 428-outcome UVM campaign and regenerated coverage. The original 751 canonical commands remain unchanged; eight supplemental omission tests now check the new guard separately. The other 323 canonical outcomes and the formal case sources are unaffected by this UVM-source change.

The portable coverage checkpoint successfully processed **all 408 canonical positive UVM databases**, retaining **106,474 counters across 153 source files**. The [coverage report](verification/evidence/coverage-report.json) records every input hash, the checked annotation-source mappings and the reporting tool's identity. Native batched merging produced a byte-identical raw merged database to the previous one-database-at-a-time merge. Reversing only the annotation file's source-path mappings reproduced that raw database byte for byte.

`make coverage CPU=13` now resolves source names from the original build's checkout against the recorded RTL and UVM dependency hashes. It checks the pinned Verilator standard source separately; the historical build snapshot did not independently hash that standard source. Raw databases, run stamps, counter values, zero bins and coverage goals remain unchanged. A separate annotation input makes the report usable outside the original GitHub runner directory. The adapter requires the exact canonical positive-UVM inventory and emits its success record only after merging and annotation succeed.

That checkpoint's ordinary functional-bin result is **132/134**, with **zero illegal-bin hits**. The two remaining ordinary bins are `fusion_cg.accepted_boundary.first` and `fusion_cg.accepted_boundary.second`. Successful test outcomes do not close these unhit goals.

The checkpoint revalidated **747/751 canonical outcomes**: 690 positives and all 57 expected checker failures. The four completed seed-1 layout runs each contain their entire ordered 6,144-cell product. The remaining runs are `align-branch-matrix-seed-42-f0c0`, `align-branch-matrix-seed-42-f1c0`, `align-branch-matrix-seed-42-f1c1` and `align-branch-matrix-seed-42-f0c1`; their interrupted partial logs have no passing provenance and receive no completion credit.

The local formal checkpoint revalidated **13/14 safety cases and 78/84 covers**, and all 17 existing formal acceptance tests passed. `fusion-backend-kill-second` still needs a complete safety result and its six covers. Its interrupted step-17 log has no terminal success and is not counted. The final G001 gate remains open until these obligations, both unhit functional bins and the complete aggregate validation pass.

The reporting adapter's 23 focused acceptance tests include a real pinned-tool annotation check and reject incomplete inventories, wrong commands, unknown or ambiguous source mappings, stale sources, metadata collisions and malformed counters. They validate reporting behavior and do not count as processor functional coverage.

## Complete campaign and reproduction

The manifest contains 751 canonical outcomes across 35 tiers. It preserves every CPU12 canonical command and all original UVM covergroup definitions. Changed full-core/frontend integrations run with both features off, fusion only, decoded cache only and both on. Exact checker failures are classified separately from positives and never contribute positive coverage.

```sh
make bootstrap
make qualification CPU=13 JOBS=1 CPU13_WORKERS=2
make graduation CPU=13
```

`make regress CPU=13` uses the source-bound resumable supervisor. It revalidates completed records and executes missing or stale canonical commands with unchanged simulator arguments and unchanged simulated-cycle watchdogs. Each new run records the supervisor's source hash, host deadline, elapsed wall time and actual process exit. The default two-hour host deadline accommodates exhaustive products in the existing unoptimized simulator; it is not a relaxed RTL timing or progress requirement. A timeout never receives a passing stamp.

The original frontend GitHub failure was the 600-second host limit during the 6,144-cell alignment/branch product, before a complete success marker. No assertion failure from that run is being reclassified. It must execute again to completion. The aggregate report checks every original outcome, all positive bins, each finite interaction, all required proofs and all experiment products before binding G001.

Acceptance tests reject omitted/extra/reordered outcomes, weakened original obligations, lost coverage definitions, bad checker failures, ambiguous metric labels, incomplete mode products, stale sources, mismatched command identities, and absent/corrupt resumption metadata. These tests strengthen evidence handling; they do not count as processor functional coverage.

## Scope

Passing this stage's finite contract does not imply an unbounded whole-core proof, external ISA certification, arbitrary multiprocessor/RVWMO correctness, a complete OS boot, physical implementation signoff or absence of timing channels. The decoded cache retains authorized-byte fetch/translation/protection. Single-step is a boundary-observation control, not a Debug Module. Measurement activity is not physical power.
