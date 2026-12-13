# CPU1–10 verification backlog: December 13, 2026

This batch closes **17 previously open requirement rows** and refreshes the
already checked CPU08-G003 evidence. CPU1–10 now have **178 open rows**, down
from 195 at baseline commit `6ff737c3bf7b84a6ea20de83e1b656c65f798bfd`.
Every closure is bound to executed observations and the current source files.
Requirement rows differ in scope and effort; the count is not a percentage of
correctness or remaining engineering time.

No production RTL defect was exposed by these campaigns, so the production
RTL is unchanged. New tests and stronger archive validators address coverage
gaps and reproducible evidence-validation defects. Deliberately defective RTL
copies are retained only as negative controls outside production file lists.

## Closed requirements

| CPU | Newly checked rows | Main executed evidence | Open before → after |
|---|---|---|---:|
| [1](../../cores/cpu01/verification/backlog/README.md) | V007, V008, V011 | 169 x0 cells; 99 illegal/predecessor partitions with 49,653 trap trials per schedule; 2,063 FENCE cases; two timing schedules | 14 → 11 |
| [2](../../cores/cpu02/verification/backlog/README.md) | V002 | 32 complete-core forwarding cells, 384 retirement comparisons, arbitrary-value production-cone SAT proof, 16 nonvacuity witnesses | 18 → 17 |
| [3](../../cores/cpu03/verification/backlog/README.md) | V001, V002, V003 | 30 multiply and 16 divide/remainder cells; 1,280 cancellation/reuse cells; seven archived canonical unit/whole-core/UVM runs | 18 → 15 |
| [4](../../cores/cpu04/verification/backlog/README.md) | V004, V005, G003 | 1,928,448 PMP comparisons plus 48 lock cases; 8,112 supplementary edge/priority/lock-write cells; native UVM and denied-store/MMIO controls | 19 → 16 |
| [5](../../cores/cpu05/verification/backlog/README.md) | V004 | 1,350 AMO cells across operation, width/lane, old value, operand and hit/miss; actual arithmetic RTL mutation | 27 → 26 |
| [6](../../cores/cpu06/verification/backlog/README.md) | G003 | Ten native UVM positives and three required checker negatives; 60 LR/SC cells under three timing schedules | 20 → 19 |
| [7](../../cores/cpu07/verification/backlog/README.md) | V007 | 1,152 bimodal predictor cells and native architectural UVM; supplementary 576 history/recovery cells and 262,144 pairing subcells | 20 → 19 |
| [8](../../cores/cpu08/verification/backlog/README.md) | V003 | 3,831 WAW reservation cells, including control/link writers, every writable integer/FP name and completion/retirement/reallocation boundaries | 19 → 18 |
| [9](../../cores/cpu09/verification/backlog/README.md) | V003, G003 | 381 conditional-map retirement/rename cells; actual stale-owner RTL matcher mutation with an accepted incomplete replacement | 20 → 18 |
| [10](../../cores/cpu10/verification/backlog/README.md) | G003 | Three seeds with 36/36 and 33/33 integer/FP physical registers, plus required lifetime and recovery observer negatives | 20 → 19 |

The supplementary CPU6 LR/SC and CPU7 history/pairing measurements do not close
their broader interaction requirements. CPU10's required negatives deliberately
corrupt observations; they are labelled as checker controls, not RTL mutations.
CPU8/CPU9 interaction matrices exercise the real backends at their decoded/FU
interfaces. Their source packages describe that boundary explicitly.

## Verification and validation repairs

The new checks observe actual handshakes, retirements, ownership, map changes,
and arithmetic results. Cell markers are emitted only after the corresponding
independent checks pass. Negative runs never add positive functional coverage.

Review reproduced several archive-validator defects. Some parsers accepted an
intended failure even when another unrelated error was appended. The CPU8–10
archive validator could overlook a removed artifact hash, changed compiled
source metadata, or a missing saved mutant. These cases now fail validation.
The repaired validators require exact positive/negative run inventories,
source and artifact fingerprints, preserved canonical build identities,
reviewed mutant transformations, and the intended diagnostics. Targeted tests
exercise missing cells, duplicates, wrong results, stale sources, substituted
receipts, missing artifacts and extra errors. Native UVM archive checks also
bind the selected top module and compare reported binary identities with the
underlying campaign records.

CPU3's complete canonical regression was freshly executed, including four
whole-core timing schedules, its unit suite, 18 positive UVM runs and two
required UVM rejections, address boundaries and hardware-view elaboration.
CPU4, CPU6 and CPU7 have new native UVM archives for the integration obligations
used here. CPU8–10 preserve their current canonical backend controls alongside
the new matrices. Unchanged historical campaigns elsewhere in the repository
are not described as freshly rerun.

## One-command archive check

```sh
make backlog-check
```

This runs every stage's archive validator, the damaged-evidence tests, and
strict validation of the 17 newly checked rows plus refreshed CPU08-G003.
It needs Python and the committed files; it does not need Verilator, Z3,
Pyosys, UVM installation files, or a retained build directory. Required positive
UVM coverage databases are committed under the corresponding backlog archive.

[Batch index](results.json) binds the ledgers, stage reports and validators.
[Recorded check output](checks.log) preserves the aggregate validation result.
The index deliberately does not declare all remaining or previously checked
requirements requalified.

## Fresh execution

Use each stage's linked README for exact commands and tool requirements. The
principal entry points are:

```sh
python3 cores/cpu01/verification/backlog/run.py run --verilator /path/to/verilator --jobs 2
python3 cores/cpu02/verification/backlog/run.py run --verilator /path/to/verilator \
  --formal-pythonpath /path/to/pyosys --jobs 2
CXXFLAGS=-std=c++20 make regress CPU=3 JOBS=2
python3 cores/cpu03/verification/backlog/run.py run --verilator /path/to/verilator --jobs 2
python3 tools/cpu04-07-backlog.py run --cpu 4 --jobs 2
python3 tools/cpu04-07-backlog.py run --cpu 5 --jobs 2
python3 tools/cpu04-07-backlog.py run --cpu 6 --jobs 2
python3 tools/cpu04-07-backlog.py run --cpu 7 --jobs 2
python3 tools/cpu04-backlog-integration.py run --jobs 2
python3 tools/cpu06-backlog-uvm.py run --jobs 2
python3 tools/cpu07-backlog-uvm.py run --jobs 2
python3 tools/cpu08-10-backlog.py run --jobs 2
python3 tools/early-backlog.py record
make backlog-check
```

For native UVM, set `VERILATOR_SOLVER='/path/to/z3 --in'` when Z3 is not on PATH.
The project's pinned setup uses Verilator 5.054, UVM 2020.3.2 and Z3 4.15.4.
The local CPU2 proof uses Pyosys 0.71.post40. The runners explicitly select
C++20 where the simulation runtime requires coroutine support.

## Remaining work

The current stage ledgers remain authoritative for the **178 open rows**.
The main remaining areas include unmeasured recovery/reset/latency combinations,
cache and memory-system fault interactions, complete inherited qualification,
additional formal safety/progress obligations, and configured software-entry
gates. Full-stage closure, ISA certification, exhaustive bug freedom, and
physical timing/signoff are not established by this batch. The project's
accepted kernel-only software scope does not require userspace boot here.
