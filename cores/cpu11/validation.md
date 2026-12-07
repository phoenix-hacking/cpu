# CPU11 validation: recovered implementation checkpoint

CPU11 has executable SystemVerilog RTL, independent testbenches, and a UVM
environment. This record audits existing GitHub CI for source commit
[`250198f8669f48d6eb53e7ef08a42ecb9d74407b`](https://github.com/phoenix-hacking/cpu/commit/250198f8669f48d6eb53e7ef08a42ecb9d74407b).
It does not report a new local regression or recovery of the later completed
source tree. The [publication record](../../docs/cpu11-cpu12-publication.md)
explains that distinction and the missing work.

## Verified GitHub results

The [CPU11 executable verification job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413462/job/146268178033)
succeeded at the commit above. Its logs report:

| Observation | Recorded result |
|---|---:|
| Canonical outcomes accepted | 137 |
| Positive runs / exact expected failures | 129 / 8 |
| Build tiers | 9 |
| Positive UVM coverage files merged | 102 |
| Defined ordinary functional bins hit | 95 / 95 |
| Requirement audit after CI report generation | 1 checked, 14 open, 1 inapplicable |

The exact report marker is `PASS CPU11 report: 137 runs, ordinary functional bins 95/95`.
The [machine-readable CI audit](verification/evidence/ci-audit.json) records
the inspected run and job. The [canonical manifest](verification/sources.json)
defines the workloads; the [test map](verification/tests.md) explains their
independent checks and limits.

CI generated checker-negative evidence before its requirement audit. The tracked
[requirements.json](verification/requirements.json) remains at **0 checked,
15 open, 1 inapplicable**. These are different evidence states, not two claims
of graduation. The CI workflow validates recorded evidence without requiring
all requirements to be closed. Ordinary-bin coverage is not completion of the
mandatory interaction products or a percentage of processor correctness.

The separate [CPU11 final CSR job](https://github.com/phoenix-hacking/cpu/actions/runs/47708413506/job/146268177332)
also succeeded. Its [bounded CSR report](verification/csr-check.md) records
393 program-boundary comparisons over 41,571 architectural events, together
with a same-executable checker negative. It excludes physical-cycle equality
for `mcycle` and does not establish full CPU11 qualification.

## Missing later work

This checkpoint predates two recorded CPU11 fixes: excluding faulted loads from
late-store and snoop replay, and qualifying MMU response acceptance during a
SATP/context flush. Those fixes are absent from the recovered RTL. The later
interaction matrices, reduced formal campaign, and final source-bound
qualification were also not recovered. Their historical pass counts must not
be assigned to this revision.

Reproduction starts with `make bootstrap`, `make regress CPU=11`,
`make coverage CPU=11`, and `make report CPU=11`. The separate
`make -C cores/cpu11 csr-check` target reproduces the focused CSR experiment.
`make graduation CPU=11` intentionally fails while mandatory requirements
remain open. No independent ISA certification, complete Linux boot, universal
memory-order proof, or physical implementation closure is claimed.
