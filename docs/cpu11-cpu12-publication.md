# CPU11 and CPU12 publication, reconstruction and qualification

## Current publication

**CPU11 and CPU12 now have complete source-bound evidence for their finite curriculum graduation contracts.** The missing work was reconstructed from the surviving implementation and documented requirements, then compiled and executed again. This is a newly qualified source revision; it is not a recovery of the lost final Git object, and no historical passing result has been assigned to new code.

| Stage | Current canonical campaign | Additional qualification | Requirement status |
|---|---|---|---|
| [CPU11](../cores/cpu11/validation.md) | 17 tiers; 160 outcomes: 145 positive and 15 exact expected failures; 95/95 ordinary bins from 102 positive UVM databases | 3,420 legal cells in 17 groups; eight bounded safety cases and 32 reached covers | 15 checked, 0 open, 1 original optional exclusion |
| [CPU12](../cores/cpu12/validation.md) | 29 tiers; 199 outcomes: 181 positive and 18 exact expected failures; 126/126 ordinary bins from 102 positive UVM databases | 9,544 legal cells in 26 groups; own inherited integration gate; 384 matched full-core measurements | 17 checked, 0 open, 0 exclusions |

The [qualification method](cpu11-cpu12-qualification.md) explains complete finite products, legal local state preparations, preserved original runs, exact checker controls and fresh graduation validation. The [CPU11 campaign](../cores/cpu11/verification/evidence/canonical-campaign.json), [CPU11 formal certificate](../cores/cpu11/verification/formal/evidence.json), [CPU12 campaign](../cores/cpu12/verification/evidence/canonical-campaign.json) and [CPU12 experiments](../cores/cpu12/verification/evidence/frontend-experiments.json) record source and execution identities. The CPU-local requirement files map every applicable row to its current certificate.

| Publication identity | Recorded value |
|---|---|
| GitHub qualification source commit | [`14f8106ec41c7b4cabc959a4757023933b6b97fd`](https://github.com/phoenix-hacking/cpu/commit/14f8106ec41c7b4cabc959a4757023933b6b97fd) |
| Fresh GitHub workflow | [Qualification run](https://github.com/phoenix-hacking/cpu/actions/runs/47798862431) — **success** — all 13 jobs passed: curriculum and CPU1–CPU12, including fresh CPU11/CPU12 qualification and graduation; both evidence artifacts uploaded |
| Original CPU11 baseline preserved | 137 canonical outcomes |
| Original CPU12 baseline preserved | 146 canonical outcomes |

The GitHub workflow generates its own source-bound products and requires both CPU11/CPU12 graduation gates. Its result belongs to the linked executed revision. The later completion commits preserve the same RTL, testbenches, compiled assets, manifests, build/run tools, formal flow and workflow definitions; they add the completed certificates, requirement bindings and publication records. The intervening CPU12 domain edits clarify exclusion reasons without changing the legal cells or execution obligations, and the published matrix certificates were regenerated against those exact current domain files. This input comparison does not claim that CI executed a later commit or produced the same host binaries as the local campaign.

Generated binaries, raw coverage, logs and proof products remain CI artifacts or local build outputs; committed certificates summarize and identify them. Missing products must be regenerated before local graduation can revalidate them.

## Work reconstructed and executed

CPU11's LSQ excludes faulted loads that never read physical memory from late-store and snoop replay candidates. The shared service qualifies old MMU responses at the SATP/context-flush retirement edge, so stale translation work cannot grant current instruction permission. Added byte-age, producer-lifetime, coherent contention, serial-effect, reset and service products check the affected boundaries. The bounded formal flow elaborates the actual LSQ, backend and cache RTL with explicit finite environments and required reachability witnesses.

CPU12 classifies duplicate/coalesced demands before request arbitration, preserves actual new-demand priority and held offers, and retains initial prefetch candidates until demand-page authorization exists. Passive observations now expose actual frontend probes, FTQ slot identities and lower-cache handshakes. The additional products check joint cursor relations, accepted lookup ownership, physical reuse, stale return classes, instruction bytes, prediction/history/RAS repair, synchronization, reset and four-wide resource/fault boundaries. The full-core ablation campaign compares exact architectural state across frontend and memory-timing configurations and retains measured regressions as well as improvements.

All processor, memory, predictor and ISA reference behavior remains SystemVerilog. Python performs orchestration, provenance validation, log/domain bookkeeping and comparisons of already observed results. Original run contracts, finite interaction descriptions and the sole original optional exclusion are retained. A missing run, weakened acceptance obligation, unobserved cell, incorrect checker failure or absent proof blocks graduation.

## Historical checkpoint and earlier GitHub evidence

The following observations describe the earlier publication and remain historical. The source checkpoint was [commit `250198f8669f48d6eb53e7ef08a42ecb9d74407b`](https://github.com/phoenix-hacking/cpu/commit/250198f8669f48d6eb53e7ef08a42ecb9d74407b), with root tree `acff71f6cedcf28a29b408c33ecb19d543e8dc00`. It descended from CPU1–CPU10 main through the CPU11/CPU12 integration and coverage commits. The surviving publication correction was subsequently available at [commit `7fe397276363021c9dcc3fcaac859bf07bebe883`](https://github.com/phoenix-hacking/cpu/commit/7fe397276363021c9dcc3fcaac859bf07bebe883).

In [workflow run 47708413462](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462), CPU1–CPU11 jobs passed. The [CPU11 job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178033) accepted 137 outcomes, merged 102 positive UVM databases and reported 95/95 ordinary bins. Its generated audit still had 14 open rows after closing the checker-control gate; the tracked checkpoint conservatively retained 15 open rows and one optional exclusion. The separate [CPU11 CSR experiment](https://github.com/phoenix-hacking/cpu/actions/runs/47708413506) also passed within its stated scope.

The earlier [CPU12 job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178113) accepted all 146 then-declared outcomes, merged 102 positive databases and reported 126/126 ordinary bins, then failed in the checker-negative reporter. Its FTQ control referenced nonexistent run `wide_versions-p2-seed-1`; the canonical control is `wide_versions-seed-1`. The publication repair corrected that mapping and added adversarial reporter tests. It did not retroactively turn the failed job into a pass or establish graduation.

The small [CPU11](../cores/cpu11/verification/evidence/ci-audit.json) and [CPU12](../cores/cpu12/verification/evidence/ci-audit.json) CI audit files preserve those inspected identities and excerpts. They are observations of historical GitHub runs, separate from the current canonical campaign and graduation certificates.

## Lost revision retained as history

The surviving recovery record named the following local objects. They were unavailable from GitHub when checked, and the complete source could not be found in the surviving local workspaces:

| Item | Historical recorded identity |
|---|---|
| Intended completed branch | `work/cpu11-cpu12-completion-20261206` |
| Lost final local commit | `e57d141e1ecccd29748e56957a9cfb002d30eaa6` |
| Required root tree for exact recovery | `ca3e202ece672e3bb6de0c977477818780421c12` |
| Lost final source inventory | 675 files; 662 regular files and 13 executable files |
| Surviving remote checkpoint | `250198f8669f48d6eb53e7ef08a42ecb9d74407b` |
| Historical accepted outcomes described by the recovery record | CPU11: 164; CPU12: 198 |

Those historical counts are not current campaign counts. A commit/tree hash cannot reconstruct absent file contents, and recorded results cannot qualify a different implementation. The reconstructed campaigns use their own declared finite domains, binaries, source identities, observed outcomes and certificates.

## Reproduction and scope

From a checkout of the published source:

```sh
make bootstrap
make qualification CPU=11 JOBS=1
make qualification CPU=12 JOBS=1
make graduation CPU=11
make graduation CPU=12
make curriculum-check coverage-audit
```

A completed finite stage satisfies the executable contract, enumerated legal products and named graduation gates. It does not claim unbounded whole-core correctness, arbitrary program/multiprocessor behavior, universal RVWMO or external ISA certification, a Linux userspace/SMP boot, or physical implementation signoff. The current validation records preserve these limits alongside their passing results.
