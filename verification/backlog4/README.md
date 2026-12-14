# Fourth CPU1–10 verification backlog batch

This December 14, 2026 batch closes **50 original verification requirements**
from the **78 open CPU1–10 requirements** at starting commit
`c782d99e6401aa186a935848029daa24fa4a5336`. **28 remain open in that backlog**.
There are **45 open requirements across all 28 CPUs**, including 17 outside
this batch. The machine-readable [result](results.json) records both counts,
the exact transitions and every remaining requirement ID.

All requirement IDs, titles and mandatory interaction sentences are preserved.
The production RTL is unchanged. This commit adds executed verification
sources, independent checking, exact failure controls, repaired replays,
retained validation records and publication checks. A closed row describes
the finite obligation in its original stage contract; it does not imply that
the entire processor has completed graduation, formal or OS qualification.

## Exact 50 closures

The IDs below omit only the `CPUxx-` prefix shown in their row.

| CPU | Open before | Newly checked original IDs | Closed here | Open after |
|---|---:|---|---:|---:|
| [1](../../cores/cpu01/verification/requirements.json) | 3 | G002, G006 | 2 | 1 |
| [2](../../cores/cpu02/verification/requirements.json) | 6 | V007, V012, G002, G004 | 4 | 2 |
| [3](../../cores/cpu03/verification/requirements.json) | 3 | G002 | 1 | 2 |
| [4](../../cores/cpu04/verification/requirements.json) | 4 | G002, G004 | 2 | 2 |
| [5](../../cores/cpu05/verification/requirements.json) | 18 | V005, V007, V012, V013, V014, V015, V016, V017, V019, G002, G005, G006 | 12 | 6 |
| [6](../../cores/cpu06/verification/requirements.json) | 9 | V007, V008, V009, V012, G002, G004 | 6 | 3 |
| [7](../../cores/cpu07/verification/requirements.json) | 12 | V004, V005, V006, V011, V012, G002, G004, G005, G006 | 9 | 3 |
| [8](../../cores/cpu08/verification/requirements.json) | 8 | V011, G002, G004, G005, G006 | 5 | 3 |
| [9](../../cores/cpu09/verification/requirements.json) | 8 | V011, G002, G004, G005, G006 | 5 | 3 |
| [10](../../cores/cpu10/verification/requirements.json) | 7 | G002, G004, G005, G006 | 4 | 3 |
| **Total** | **78** | | **50** | **28** |

The earlier batches closed 17, 50 and 50 requirements. This batch brings the
total to **167 checked of the original 195 opens**. CPU1–3's already checked
G003 rows receive current portable native-UVM receipts; refreshing that evidence
is not counted as an additional closure. Newly closed CPU5 rows likewise refer
to the complete committed regression archive instead of local build sidecars.

## Executed evidence

The complete original CPU1–10 regression inventory contains **335 executions**:
**321 newly executed and archived here**, plus CPU7's **14 reused, source-bound
native-UVM records**. All positive and deliberate-negative outcomes are checked
against their original contracts. The new interaction and resource campaigns
below are additional work outside that canonical run count.

### CPU1–4

The [canonical regression archive](../../tools/cpu01-04-backlog4-regression.py)
retains all original declared executions: CPU1 has 16, CPU2 has 20, CPU3 has 25
and CPU4 has 23. These include the original fast, unit, SoC and native UVM tiers
applicable to each CPU. Positive runs require normal termination and their
complete checking summaries. Deliberate failures must reject at the exact
original assertion. Full compiler commands, authoritative input hashes, raw
build/run logs and positive coverage databases are retained. Official UVM source
hashes are compared with the pinned Accellera archive.

CPU1's [controller experiment](../../cores/cpu01/verification/backlog4/resource.md)
compares six equal-work programs against an explicitly generated extra-cycle
controller baseline. Full independent retirement traces and memory checks
establish the cycle difference. The single-live-instruction and single-bus-owner
limits are reached and checked. Corrupted ownership is rejected, and the repaired
production campaign passes again.

CPU2's [stall and reset matrix](../../cores/cpu02/verification/backlog4/matrix.md)
measures **76 reachable stall/redirect cells** and replays **216 exact reset
states**. Each positive and repaired discovery campaign runs 784 programs with
**315,924 independently checked retirements**. Separate request and response
gates exercise accepted, pending and prospectively accepted traffic. Reset
replay checks canceled ownership, preserved memory and a fresh program that
reads all 31 writable GPRs. Both observation corruption and post-reset oracle
corruption must fail at the architectural checker.

The root damaged-evidence suite rejects **268 deliberately damaged records**;
the CPU2 matrix adds its own 18 controls. These exercise missing/duplicated
events, incorrect values and occupancy, vacuous checking, wrong assertion IDs,
altered commands and mismatched official UVM inputs.

### CPU5

The [CPU5 campaign](../../cores/cpu05/verification/backlog4/README.md) adds
**34,544 checked finite cells**, a complete 31-run original regression, and
eight production SFENCE decode-to-MMU handshakes. It covers the selected
privilege, translation, PMP, floating-point state, fault, interrupt, atomic,
memory-service and mechanism obligations. Independent model failures and a
retained compiled RTL mutation establish checker sensitivity; repaired
source replays pass. The broad F/D numerical product and external boot
qualification remain open, as do the dependent graduation obligations.

### CPU6

The [CPU6 campaign](../../cores/cpu06/verification/backlog4/README.md) includes
**12,960 actual two-hart litmus programs**, **1,296 complete platform programs**
for translation and shared-code synchronization, and **6,912 production-MMU
boundary executions**. Another **54 complete programs** observe the actual
fetched-word buffer, raw/decoded instructions and straddled halves before and
after real instruction synchronization. The report distinguishes actual
software/IPI behavior from direct interface timing that cannot occur within
the blocking engine's own instruction stream.

The resource supplement measures **448 fabric pressure/grant/sharing cells**
and **160 actual-engine boot-stage/offered-mask/blocked-mask/grant/sharing cells**.
Each boot cell continues through the fully checked two-hart program, including
real M/S/U execution, an IPI, old/new code and mapping signatures, and independent
architectural and coherent-byte checks. The supplementary finite products and
reviewed exclusions are enumerated in that stage's report.

Both harts' retirements and coherent memory operations are independently
checked. A compiled MMU copy with its old-epoch response guard disabled must
fail at the intended stale-walk assertion. All 24 declared canonical executions
and all 57 native-UVM ordinary bins are retained. The stage review binds
structural exclusions to actual RTL rather than treating unobserved combinations
as covered.

### CPU7–10

[CPU7](../../cores/cpu07/verification/backlog4/README.md) executes **304 actual-core cells** for
control, fault, resource, candidate-position and reset interactions. The records
distinguish fetched candidate masks, allocated group widths and retired
prefixes. They include illegal-compressed candidate `10`, actual predictor
recovery/cancellation boundaries and fresh slot reuse. The complete earlier
native-UVM archive is reused through its source-bound raw evidence, while the
declared non-UVM tiers are rerun. An actual saved-index RTL mutation and repaired
unit replay support the failure/repair gate. Complete same-work traces compare
single and dual issue and demonstrate the RAW-dependency limit.

[CPU8](../../cores/cpu08/verification/backlog4/README.md),
[CPU9](../../cores/cpu09/verification/backlog4/README.md) and
[CPU10](../../cores/cpu10/verification/backlog4/README.md) combine scheduling
and ownership matrices with real architectural memory, fault, interrupt and
MMIO programs. A separate CPU9 matrix checks MMIO side-effect count, ordering
and squash behavior. Compiled removal of serial-head authorization is rejected;
the restored source and independent retirement oracle pass. Five same-work
control experiments per CPU compare all retired events, registers and memory
bytes against serialized dispatch, while observing queue or register exhaustion.
Their full original regressions remain prerequisites for G002 and G004.

## Exact remaining inventory

| CPU | Remaining original IDs | Count |
|---|---|---:|
| 1 | G007 | 1 |
| 2 | G007, G008 | 2 |
| 3 | G007, G008 | 2 |
| 4 | G007, G008 | 2 |
| 5 | V006, V018, G004, G007, G008, G009 | 6 |
| 6 | G007, G008, G009 | 3 |
| 7 | G007, G008, G009 | 3 |
| 8 | G007, G008, G009 | 3 |
| 9 | G007, G008, G009 | 3 |
| 10 | G007, G008, G009 | 3 |
| **CPU1–10 total** | | **28** |
| 15 | V008, V009, G001 | 3 |
| 16 | G001 | 1 |
| 28 | V001–V012, G001 | 13 |
| **Repository total** | | **45** |

The repository count follows `tools/coverage-audit.py`: CPU24–26 use their
current `sync/requirements.json` ledgers. CPU24 and CPU26's parallel-stage
`verification/requirements.json` files retain historical open G001 rows;
both are checked in their current synchronization ledgers. Counting those
superseded historical rows would incorrectly add two opens. No status on
CPU11–28 is changed by this batch.

For CPU1–10, G007 is stage-specific graduation/adversarial work, G008 is reduced
formal safety/nonvacuity/progress qualification, and G009 is external firmware
and OS qualification. CPU5 also retains its broad F/D numerical-class product
(V006), configured external firmware/kernel boot (V018), and the dependent
complete-scenario gate (G004). The precise remaining work is in each unchanged
open row; the table is an index, not a replacement scope.

## Publication gate and historical preservation

```sh
make curriculum-check coverage-audit
make backlog-check
```

`make backlog-check` invokes [early-backlog4.py](../../tools/early-backlog4.py).
The check runs with Python and committed files alone. It checks the exact
50 open-to-checked transitions, current evidence, all stage supplements and
their damaged-evidence controls. It independently rejects 70 corrupted
original-contract transitions. A bound [checks log](checks.log) records the
validation output; [results.json](results.json) hashes the complete publication
inputs and all 28 requirement ledgers.

The [baseline](baseline.json) preserves the original versions of the ten changed
CPU ledgers, two overview documents, Makefile and CI workflow. The
[historical inventory](historical-file-inventory.json) records Git blob identities
and modes for all **12,598 tracked files** at the starting revision. Every other
historical source, test, validator and evidence file must still match its
original blob. The gate constructs a disposable original-ledger view and runs
the unmodified third-batch validator, which revalidates all three earlier batches
and their **117 prior closures**. Old validators and receipts are never rewritten
to accept the new counts.

Fresh simulation commands are in each stage's linked campaign README and in
the archived exact commands. They require the pinned simulation dependencies.
The portable publication check does not require those tools, generated C++,
local binaries, historical scratch paths or a solver installation. The GitHub
Actions archived-evidence job runs this same gate on pushes and pull requests.
