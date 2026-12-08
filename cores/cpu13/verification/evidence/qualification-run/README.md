# CPU13 final qualification execution receipts

This bundle preserves the accepted execution records for the completed CPU13 campaign. Packaging ran only after all nine continuation steps exited zero and the current campaign recorded `status=pass`. The manifest records original paths, exact commands, actual exits, timestamps, hashes, final certificate locations and proposed publication paths.

The `namespace/` files are the exact accepted `write-finish` and `graduation` receipts and logs. Their commands executed the original `tools/finish-cpu13.py --write --bind` and `make graduation CPU=13`. The continuation, campaign, coverage, report, guard and curriculum-check logs retain their original bytes. Compact final graduation and supplemental guard certificates are copied under `certificates/`; larger certificates remain at the paths and SHA256 values listed in `manifest.json`.

The formal results are the original GitHub run 47898076010 proof, revalidated in its genuine matching Python/tool/path environment. This campaign did not run a new hardware proof. The separate `../formal-revalidation/README.md` audit explains that provenance and its finite 14-case / 84-cover scope. Graduation closes the declared finite curriculum obligations; it does not claim general or unbounded verification closure.

Run `sha256sum -c SHA256SUMS` in this directory to check every packaged file. This is a compact execution audit, not a self-contained simulator or proof archive: binaries, raw coverage databases, runtime installations, duplicated proof models and the full raw per-run corpus are excluded. Source snapshots are retained for audit; do not execute them from this bundle expecting the private environment to be reconstructed.

## Preserved failed attempt and final-gate retry

The first `make graduation CPU=13` attempt exited 2 at the coverage audit with `FAIL: unsupported build CPU or verification tier`. Its earlier `CPU13_GRADUATION_PASS` line did not make the complete command pass. The untouched failed state, continuation log, namespace receipt and namespace log are retained under `history/attempt-01/` and remain classified as a failure.

The successful resumed state retains the original first seven step records exactly, then records a newly executed successful graduation and curriculum check. `resume-final-gates.py` is the helper source bound by the resumption record. `sources/coverage-audit.py` is the separately hashed coverage-audit source used for that retry; it is not presented as an original simulation/formal source input. The manifest preserves the failed-attempt archive linkage, resumption timestamps and source identities without rewriting the original receipts.

The exact dispatch-fix receipt and standalone coverage-audit output are preserved as `logs/coverage-audit-dispatch-fix.json` and `.log`, with all four recorded source hashes checked against current files and the audit hash matched to the resumption. The receipt separately records the observed zero exit and execution-tool-captured stdout from the eighteen-case focused regression; no standalone regression log is manufactured. Its test source is preserved as `sources/test-coverage-audit.py`.
