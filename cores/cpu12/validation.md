# CPU12 verification and publication status

**The surviving GitHub campaign accepted all 146 declared outcomes and reported 126/126 ordinary UVM bins. CPU12 graduation remains open.** This record describes the campaign at [commit `250198f`](https://github.com/phoenix-hacking/cpu/commit/250198f8669f48d6eb53e7ef08a42ecb9d74407b), inspected for publication on 2026-12-07. It does not claim a new RTL simulation run.

## Observed GitHub evidence

The [CPU12 job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178113) in [workflow run 47708413462](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462) completed its simulation, coverage merge and report steps before failing in the later checker-negative reporting step. The [machine-readable CI audit](verification/evidence/ci-audit.json) identifies the reviewed revision and results.

| Observation | Recorded result |
|---|---:|
| Canonical build tiers | 12 |
| Accepted campaign outcomes | 146/146 |
| Positive outcomes | 135 |
| Exact expected checker failures | 11 |
| Positive UVM coverage databases merged | 102 |
| Ordinary UVM functional bins hit | 126/126 |
| Checked graduation requirements | 0 |
| Open graduation requirements | 17 |

The reporter requested the nonexistent positive-control run `wide_versions-p2-seed-1`. That lookup failed after the campaign report had been produced. The publication change repairs the reporter's control selection and adds regression checks for it; it does not change the earlier job's failed conclusion or rerun the RTL campaign.

The defined UVM bins are finite environment goals. Hitting them does not close the broader interaction products, inherited qualification gates, measurement obligations or the complete stage graduation plan. The [requirements file](verification/requirements.json) retains all 14 mandatory scenarios and three additional gates as open. `make graduation CPU=12` therefore fails explicitly.

## Source availability and remaining work

This checkpoint includes CPU12's frontend, predictor, aligner, core and SMP wrappers, standalone tests, UVM environment and canonical [source/run manifest](verification/sources.json). Its referenced repository sources are present, including the shared CPU11 backend and memory machinery.

The later local 198-outcome qualification and its final source changes were lost before publication. They have not been restored by uploading this checkpoint, and their historical results are not evidence for this revision. See the [CPU11/CPU12 publication and recovery record](../../docs/cpu11-cpu12-publication.md) for the missing work and surviving identities. Reconstruct and requalify those changes before claiming final graduation.

## Reproduce the surviving campaign

From the repository root, after installing the pinned toolchain:

```sh
make regress CPU=12
make coverage CPU=12
make report CPU=12
python3 tools/report-checker-negatives.py --cpu 12
python3 tools/coverage-audit.py --cpu 12 --validate-evidence
```

These commands generate fresh evidence when run. They do not by themselves close the requirements. The [verification map](verification/tests.md), [interface contract](verification/interface.md) and [unit-oracle guide](verification/unit-oracles.md) define the checked behavior and its limits.
