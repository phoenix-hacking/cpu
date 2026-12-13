# CPU1–10 second verification backlog batch

This batch closes **50 additional existing requirements**, reducing the open
inventory from **178 to 128** at baseline
`4790e0c19ef02f79e20de240bcedcbd4bb2b96d8`. Together with the first batch, 67
requirements have been closed from the original 195-row backlog. These are
verification requirement counts, not counts of discovered production defects
or percentages of correctness.

The original requirement IDs, titles and interaction contracts are preserved.
Each closure is supported by executed observations, independent checks, exact
negative controls where applicable, and evidence bound to current sources.
Production RTL is unchanged in this batch. Faulty RTL copies are controlled
experiments outside production file lists.

## Closed requirements

| CPU | Newly closed IDs | Main scope | Open before → after |
|---|---|---|---:|
| [1](../../cores/cpu01/verification/backlog2/README.md) | V002, V010 | Immediate/sign/PC-boundary interactions and precise fault handling | 11 → 9 |
| [2](../../cores/cpu02/verification/backlog2/README.md) | V001, V003, V004, V010, G005 | ALU/load dependencies, independent store forwarding, branch/JALR behavior and current failure/repair evidence | 17 → 12 |
| [3](../../cores/cpu03/verification/backlog2/README.md) | V004–V009, V011, V012, G005, G006 | Compressed execution, split fetch, cache conflicts, delays, errors, width/lane behavior, devices, reset and controlled experiments | 15 → 5 |
| [4](../../cores/cpu04/verification/backlog2/README.md) | V001, V003, V006, V007 | CSR, return, interrupt and timer interaction products | 16 → 12 |
| [5](../../cores/cpu05/verification/backlog2/README.md) | V001, V002, V003, V010, V011 | RV64 arithmetic, translation/permissions, LR/SC and integrated execution cases | 26 → 21 |
| [6](../../cores/cpu06/verification/backlog2/README.md) | V001, V002, V006 | Coherence states, dirty ownership/data/acknowledgment phases and atomic interference | 19 → 16 |
| [7](../../cores/cpu07/verification/backlog2/README.md) | V001, V002, V003, V008, G003 | Pairing/resource behavior, saved history/recovery and actual incorrect-prediction RTL experiments | 19 → 14 |
| [8](../../cores/cpu08/verification/backlog2/README.md) | V001, V002, V004, V007, V008 | Backend operand/dependency timing, arbitration, version ordering and resource boundaries | 18 → 13 |
| [9](../../cores/cpu09/verification/backlog2/README.md) | V001, V002, V004, V005, V007 | Renamed dependency/retirement behavior, fanout, arbitration and resource boundaries | 18 → 13 |
| [10](../../cores/cpu10/verification/backlog2/README.md) | V001–V004, V010, V011 | Physical-register allocation, writeback, lifetime and copy/move aliases | 19 → 13 |

The linked stage reports define exact products, measurements and limits. They
distinguish complete-core architectural runs from cache, fabric, predictor and
backend tests. Supplementary measurements do not automatically discharge wider
requirements.

## Scope decisions and review corrections

CPU2's complete-core products cover 4,696 cases and 88,182 retirement comparisons.
They include both distinct and aliased store operands, all reachable forwarding
positions at dependency distances one through four, and JALR link/source aliasing.

CPU3 adds full-core cache-error trap observations alongside cache-level failed
refill/writeback and retry tests. Its complete FENCE.I representation/timing
cross remains open. The controlled cache speed comparison uses the same reads
and memory timing; a separate conflicting working set measures the capacity
limit without being presented as that speed comparison.

CPU6's dirty-data response and later ownership-change acknowledgment are
separate phases. The campaign independently delays either phase or both, checks
the authoritative dirty value, and observes the enforced sequence through the
intermediate writeback responses. CPU7 has one unresolved predictor context;
simultaneously live nested checkpoints are not supported. Repeated cancellation,
reuse and stale-resolution behavior are exercised under that actual contract.

CPU8–10 backend campaigns retain their decoded/FU-interface scope. Losing-result
retention also receives an execution-unit supplement so it is not established
only by a test driver retaining its own offered data. Each stage's compiled SV
sources remain self-contained.

CPU8, CPU9 and CPU10 respectively pass 1,976, 2,126 and 2,700 backend cells,
plus 3,630 production execution-output retention cells per stage. CPU10 also
executes 12 ordinary integer/FP copy cases. CPU9's 501 result-bus/recovery cells
preserve all legal late serial-operation cuts: the independent ledger must
observe serial retirement before external flush. Earlier cuts that would discard
an accepted serial head are prohibited by the unchanged RTL assertion.

Review tightened archive validation where compilation receipts, executable
identity or source inventories were insufficiently checked. Validators require
the complete expected build/run/artifact inventory, semantic command and top
selection, source fingerprints, raw-log hashes and matching build/run binary
identities. Damaged-evidence tests cover omitted receipts, incorrect binaries or
tops, incomplete cells, wrong outcomes and unrelated errors. Validator-only
metadata upgrades preserve their earlier receipt and explain the change; they
are not described as new simulator executions.

## Recheck the published evidence

```sh
make backlog-check
```

The current command runs 37 archive and negative-control checks. It validates
the original batch's stage archives and controls,
then every new archive, its corruption tests, and all 50 new ledger closures.
It also verifies that the first batch's newly checked rows still have current
evidence. Python and the committed files are sufficient; no old build directory,
simulator, solver or installed UVM tree is required.

[Baseline inventory](baseline.json) records the original contracts at the
published parent. [Results](results.json) binds the current ledgers, reports and
validators. [Check output](checks.log) preserves the aggregate validation.

The [first-batch report](../backlog/README.md) remains a historical snapshot of
its 17 closures. Its recorded ledger hashes represent that earlier revision;
the current combined checker permits only the explicitly listed later closures
while revalidating the original execution inputs and archived evidence.

CPU8–10 retain their original nested campaign reports. A separately checked
`coverage.json` presents the same observed cells as a namespaced flat index for
the common requirement auditor. The adapter binds the canonical reports, current
sources and raw artifacts, rejects altered or unobserved cells, and validates all
16 affected ledger rows directly. Producing this index does not claim another
simulation execution or change the measured results.

Fresh execution commands and tool requirements are provided in each stage's
README. Use `python3 tools/early-backlog2.py record` only after all selected
campaigns have completed and their individual archive checks pass.

## Remaining obligations

The **128 open requirements** retain their original contracts. They include
remaining recovery/reset and memory-system interactions, complete inherited
qualification, formal safety/progress work and configured software-entry gates.
This batch does not establish exhaustive bug freedom, full-stage graduation,
ISA certification or physical signoff. The accepted kernel-only software scope
does not require userspace boot.
