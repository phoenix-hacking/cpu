# CPU11 and CPU12 publication and recovery

## What this publication contains

The CPU11 and CPU12 implementation checkpoint previously available only on work branches is published with the complete ancestor history, separate CPU folders, inherited source dependencies, testbenches, real Accellera UVM environments, build manifests, and documentation. This publication corrects stale curriculum metadata and CPU12 command examples, and repairs a checker-negative reporting lookup.

**Final graduation remains open for both stages.** The later completed local source was lost before it reached GitHub. The available files cannot reproduce that lost revision, and its historical passing results are not carried forward to this checkpoint.

| Stage | Implementation and verification | Surviving declared campaign | Tracked graduation status |
|---|---|---|---|
| CPU11 | [CPU folder](../cores/cpu11/README.md), [validation](../cores/cpu11/validation.md), [manifest](../cores/cpu11/verification/sources.json) | 9 build tiers; 137 outcomes: 129 positive and 8 exact expected failures | 0 checked, 15 open, 1 optional configuration inapplicable |
| CPU12 | [CPU folder](../cores/cpu12/README.md), [validation](../cores/cpu12/validation.md), [manifest](../cores/cpu12/verification/sources.json) | 12 build tiers; 146 outcomes: 135 positive and 11 exact expected failures | 0 checked, 17 open |

All source and asset paths referenced by both manifests are present and tracked. CPU12 explicitly reuses CPU11 memory/backend modules and earlier architectural models. The complete branch ancestry is retained so these dependencies are published together.

## GitHub evidence inspected

The source checkpoint is [commit `250198f8669f48d6eb53e7ef08a42ecb9d74407b`](https://github.com/phoenix-hacking/cpu/commit/250198f8669f48d6eb53e7ef08a42ecb9d74407b), with root tree `acff71f6cedcf28a29b408c33ecb19d543e8dc00`. It descends from the CPU1–CPU10 main revision through the CPU11/CPU12 integration and coverage commits.

In [GitHub Actions run 47708413462](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462), CPU1–CPU11 verification jobs passed. The [CPU11 job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178033) reported 137 accepted outcomes, 102 merged positive UVM databases and 95/95 ordinary UVM bins. Its generated requirement audit still reported 14 open rows after closing the checker-control gate; the tracked matrix remains conservative with 15 open rows. The separate [CPU11 CSR experiment](https://github.com/phoenix-hacking/cpu/actions/runs/47708413506) also passed.

The [CPU12 job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178113) completed all 146 declared outcomes, merged 102 positive UVM databases, and reported 126/126 ordinary UVM bins. The job then failed in `report-checker-negatives.py`: its FTQ control pointed to nonexistent run `wide_versions-p2-seed-1`. The canonical positive control is `wide_versions-seed-1`. This publication fixes that exact mapping and tests that missing controls, wrong fatal identifiers, wrong tiers, duplicate run names and unmapped negatives are rejected. Exact-fatal, same-binary and provenance checks remain enforced.

The small [CPU11](../cores/cpu11/verification/evidence/ci-audit.json) and [CPU12](../cores/cpu12/verification/evidence/ci-audit.json) CI audit records preserve the inspected revision, links and log excerpts. They are observations of existing GitHub runs, not replacements for canonical raw coverage, build/run provenance or graduation certificates. The reporter repair does not retroactively change the earlier failed job. Any new CI run has its own result.

## Missing final revision

The surviving recovery record identified these local objects, which were unavailable from GitHub when checked for this publication:

| Item | Recorded identity |
|---|---|
| Intended completed branch | `work/cpu11-cpu12-completion-20261206` |
| Lost final local commit | `e57d141e1ecccd29748e56957a9cfb002d30eaa6` |
| Required root tree for exact recovery | `ca3e202ece672e3bb6de0c977477818780421c12` |
| Lost final source inventory | 675 files; 662 regular files and 13 executable files |
| Surviving remote checkpoint | `250198f8669f48d6eb53e7ef08a42ecb9d74407b` |

The historical record described 164 CPU11 and 198 CPU12 accepted outcomes at the lost source. Those numbers are **not** the campaign sizes or qualification results of this publication. Searches of the surviving local workspaces found a recovery report, two historical CPU12 documents and one old coverage certificate, but no complete source checkout or Git bundle. A commit or tree hash cannot reconstruct missing file contents.

### CPU11 work that remains to recover or rebuild

- Exclude faulted loads that never read physical memory from late-store and snoop replay eligibility.
- Correct SATP retirement/context-flush ordering against page-walker responses in the shared service.
- Restore complete interaction matrices, coherent ordering cases, policy measurements and reduced formal evidence; rerun them against the actual recovered or reconstructed source.

### CPU12 work that remains to recover or rebuild

- Classify duplicate/coalesced demands before physical request arbitration, while preserving real-demand priority and held offers.
- Keep initial prefetch scan candidates pending until demand-page authorization exists.
- Restore the detailed passive frontend ownership/probe events and the actual cache offer/ready observations.
- Restore the exact accepted-owner return-order fixture and the later interaction, predictor and frontend experiment campaigns.

These are recorded differences from the lost final checkout, not new fixes included in this publication. Known limitations remain visible so the checkpoint cannot be confused with a completed processor qualification.

## Publication checks and reproduction

The publication review checks all 28 curriculum entries and local documentation links, inventories CPU11/CPU12 manifest dependencies, runs the checker-reporter control tests and coverage-audit tests, and confirms both graduation gates still fail on their explicitly open requirements. No processor RTL or canonical simulation manifest is changed by this publication repair. Prior CI results are attributed to their exact executed source commit.

To generate a fresh campaign after the pinned toolchain is installed:

```sh
make regress CPU=11
make coverage CPU=11
make report CPU=11
make regress CPU=12
make coverage CPU=12
make report CPU=12
python3 tools/report-checker-negatives.py --cpu 11
python3 tools/report-checker-negatives.py --cpu 12
python3 tools/coverage-audit.py --cpu 11 --cpu 12 --validate-evidence
```

`make graduation CPU=11` and `make graduation CPU=12` are stricter than the regression jobs and remain blocked. Completing the missing work requires fresh source-bound evidence and passing those gates; copying historical checked statuses is not sufficient.
