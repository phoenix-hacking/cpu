# CPU11 validation: finite graduation completed

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

**CPU11 has passed every applicable row of its declared finite graduation contract.** This record describes newly executed qualification of the reconstructed implementation. It does not adopt passing results from the lost local revision. The [publication history](../../docs/cpu11-cpu12-publication.md) identifies the qualified source and GitHub verification; the [qualification method](../../docs/cpu11-cpu12-qualification.md) defines the evidence rules and scope.

## Recorded campaign

The [canonical campaign certificate](verification/evidence/canonical-campaign.json) is recomputed from the exact declared commands, compiled binaries, build/run provenance, logs and raw positive coverage databases. The original 137-run baseline is preserved within the expanded campaign.

| Observation | Current result |
|---|---:|
| Accepted canonical outcomes | 160/160 |
| Positive runs | 145 |
| Exact expected checker failures | 15 |
| Compiled tiers | 17 |
| Positive UVM databases | 102 |
| Ordinary functional bins hit | 95/95 |
| Positive-run illegal-bin hits | 0 |
| Applicable scenario products | 13 |
| Legal scenario cells / groups | 3,420 / 17 |
| Bounded formal safety cases | 8/8 |
| Required formal covers reached | 32/32 |
| Checked graduation rows | 15 |
| Open graduation rows | 0 |
| Inapplicable rows | 1: optional CPU11-V013 |

The normal report marker is `PASS CPU11 report: 160 runs, ordinary functional bins 95/95`. These bin counts describe the declared UVM goals. The matrix products, formal cases and checker controls supply separate evidence for the broader stage obligations.

## Reconstructed behavior

The LSQ now excludes faulted loads that never read physical memory from late-store and snoop replay candidates. Such an entry remains an exception owner, but cannot become a contaminated physical reader. The shared service also prevents an old page-walker response from being accepted as current translation work on a retiring SATP/context-flush edge. The service campaigns exercise the real instruction retirement, old response and restarted translation boundary.

The original architectural, memory-speculation, UVM, coherent two-hart and SoC campaigns run on these corrected sources. Added finite products cover the corresponding ownership, timing, reset and recovery boundaries. Their independent byte, dynamic-owner, register and architectural models remain SystemVerilog.

## Complete finite scenario products

Each configured positive run must independently observe its entire declared group. The validator reconstructs each Cartesian product and its documented causal exclusions; it does not combine incomplete seeds. The [domain declaration](verification/matrix-domains.json), [test map](verification/tests.md), and individual certificates record the executed cells and source identities.

| Requirement | Checked product | Legal cells |
|---|---|---:|
| [V001](verification/evidence/matrix-V001.json) | Waiting policy, unresolved stores, cache result and address relation | 36 |
| [V002](verification/evidence/matrix-V002.json) | Late-store detection, dependent depth, completion and recovery boundary | 72 |
| [V003](verification/evidence/matrix-V003.json) | 435 legal byte geometries, producer ages and merge/stall modes | 2,610 |
| [V004](verification/evidence/matrix-V004.json) | Split address/data readiness, alias, source latency and policy | 54 |
| [V005](verification/evidence/matrix-V005.json) | Translation aliases/timing and demand/prefetch permissions | 84 |
| [V006](verification/evidence/matrix-V006.json) | Store-set tags, LFST occupancy, waiting and violations | 16 |
| [V007](verification/evidence/matrix-V007.json) | Producer removal, physical wrap, predictor generation and waiters | 24 |
| [V008](verification/evidence/matrix-V008.json) | Waiter count, killed subsets, refill timing and MSHR pressure | 84 |
| [V009](verification/evidence/matrix-V009.json) | Coherent dirty ownership, concurrent events and channel arbitration | 108 |
| [V010](verification/evidence/matrix-V010.json) | Retained reader order, values, probes and fences | 36 |
| [V011](verification/evidence/matrix-V011.json) | Head-authorized serial effects and coherent queue/speculation pressure | 132 |
| [V012](verification/evidence/matrix-V012.json) | Recovery causes, ages, completion and retirement coincidence | 40 |
| [V014](verification/evidence/matrix-V014.json) | Reset obligations, warm quiescence and service context changes | 124 |
| **Total** | **13 applicable scenarios in 17 groups** | **3,420** |

V013 is the original optional banking/filter experiment. Its inapplicability does not remove the underlying exact byte-age, lifetime or ordering checks, which remain part of the other executed products. The [requirements file](verification/requirements.json) preserves its reason and underlying-behavior mapping.

## Bounded formal and checker gates

[CPU11-G001](verification/formal/evidence.json) elaborates the actual LSQ, backend and cache RTL in eight reduced configurations. Safety bounds are 16, 24 or 28 SMTBMC steps. Every case also requires four concrete cover witnesses, with assumption consistency checked at every safety step. The [formal guide](verification/formal/README.md) lists the symbolic inputs, provider contracts, reset model, exact frontend transformations and limits. Its complete source/model/tool/log/witness validation is part of graduation.

[CPU11-G002](verification/evidence/checker-negatives.json) requires all 15 intended checker rejections, each with an unmodified positive control from the same binary. An unrelated assertion, timeout, unexpected fatal or positive completion cannot satisfy a negative. Rejected runs contribute no functional coverage.

## Reproduce and revalidate

From the repository root:

```sh
make bootstrap
make qualification CPU=11 JOBS=1
make graduation CPU=11
```

`qualification` executes the preserved and added canonical commands, merges positive coverage, records the normal report, installs/runs the pinned formal flow, and binds all applicable requirements only after the stage passes. It allows 3,600 seconds per formal command without changing any proof bound or assumption. `graduation` revalidates existing local products and fails on missing or stale inputs; a committed passing JSON cannot replace the binary, raw log, coverage database or proof witness it describes.

The historical [CI audit](verification/evidence/ci-audit.json) remains an observation of the earlier checkpoint. The focused [CSR experiment](verification/csr-check.md) also retains its own scope and identity. Neither historical record is used to manufacture current graduation evidence.

## Scope

Completion means the original executable contract, complete declared finite products, exact checker controls and named bounded formal obligations have passed on the reconstructed source. It does not establish universal program correctness, unbounded whole-core or RVWMO proofs, external ISA certification, a Linux userspace/SMP boot, four-state/CDC/RDC studies, physical timing closure or competitive power/performance/area.
