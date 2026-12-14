# Nine CPU2/5/6/7 verification closures — December 14, 2026

This publication completes the **nine original requirements requested** after
commit `a0ab21965a275f0f7c52c412d30eff3dbf0d109b`. The CPU1–10 backlog decreases
**18 → 9**, and the canonical repository count decreases **35 → 26**. There are
**428 checked, 26 open and 2 explicitly inapplicable requirements**, for 456
total. Of the original 195 CPU1–10 opens, **186 are now closed**.

## Requested closure set

| CPU | Original IDs | Evidence required for this publication |
|---|---|---|
| 2 | G007, G008 | Existing actual-source pipeline safety/progress proofs, inherited scenario and checker evidence, and newly executed physical timing qualification with explicit I/O constraints. |
| 5 | V018, G004, G007, G009 | Configured external Linux through checked userspace, the measured boot-handoff cross, all nineteen original mandatory scenarios and the five original graduation milestones. |
| 6 | G007, G009 | Configured two-hart Linux through checked userspace synchronization; inherited per-hart/coherence/order suites, original adversarial obligations, prior formal evidence and graduation assessment. |
| 7 | G009 | Configured two-hart Linux through checked userspace synchronization. Existing G007/G008 evidence is preserved. |

Every original ID, title and required interaction is unchanged. The publication
gate refuses unreviewed transitions, documentary substitutions, missing
prerequisites and any unfinished checked row. Unselected requirement records
are preserved exactly as parsed records from the published baseline.

Earlier contract documents and batch reports retain their original validation
snapshots, including what was open at the time. The current requirement ledgers
and this dated report provide the updated status; retaining those older
snapshots preserves the evidence used by previous qualification gates.

## CPU2: physical timing is an explicit obligation

The preceding ten-item batch left CPU2 open because G008 expressly required
physical timing evidence before graduation. This batch adds an actual mapped
and placed timing experiment using production RTL, an explicitly declared
clock and I/O constraints, a pinned OpenROAD version and the open Nangate45
reference technology. The records include source/tool/technology identities,
endpoint coverage, timing reports, physical wire estimates, negative checks
and a repaired replay.

The full mapped design has **13,841 cells and 3,389 resettable registers**.
At the declared **20 ns clock**, the nominal placed result reports
**+16.121048 ns setup slack** and **+0.074435 ns hold slack**, with zero total
negative slack or reported library slew/capacitance/fanout violations. Setup
and hold each cover **5,173 endpoints**. The only no-path output exclusions
are 58 synthesis-derived constant-zero bits.

The 0.2 ns clock negative produces **−3.678953 ns** setup slack and violations
at every setup endpoint. Removing I/O delays is independently rejected for
missing declarations. A four-times wire-R/C experiment changes timing and
introduces library-limit violations, so it is not accepted as a qualified
corner. Restoring the nominal constraints reproduces the nominal metrics
exactly. The [physical result](../../cores/cpu02/verification/backlog5/physical/results.json)
retains the raw reports and complete endpoint inventories.

The [physical checker](../../tools/cpu02-backlog6-physical.py) and
[qualification checker](../../tools/cpu02-backlog6-qualification.py) keep that
physical evidence separate from the retained formal proofs. The original
pipeline archive still checks forwarding priority, fault/redirect recovery,
held transactions, retirement conservation and progress under explicit service
fairness. Its reachability witnesses and deliberate forwarding/kill mutations
remain mandatory.

The technology is a research reference, not a foundry signoff kit. A successful
placed timing result is evidence for its named configuration and constraints;
it is not routed extraction, multicorner signoff, silicon characterization or
a transferable performance claim for another process.

## CPU5: external boot, handoff matrix and graduation

The retained actual-RTL run executes OpenSBI 1.6 and Linux 6.12.60 through
`/init`. The userspace program calls `uname`, checks the returned Linux name
and completes its checked workload. The independent observer records
**174,611,448 cycles**, **17,192,052 retirements**, **4,121 user retirements** and
**16,626,775 supervisor retirements**. The committed
[console](../../cores/cpu05/verification/backlog5-boot/console.log) and
[result](../../cores/cpu05/verification/backlog5-boot/results.json) bind the
actual simulator sources, image identities and completion observations. This
publication revalidates that completed run; it does not represent it as a newly
executed simulation.

The separate [handoff campaign](../../cores/cpu05/verification/backlog5-handoff/README.md)
measures **72 cells**: three boot milestones, three handoff fields, valid/wrong
values and four memory/device regions. It includes **48 exact refusal runs**
and **four repaired runs**. Initial hart ID, DTB pointer and `satp` values are
captured at supervisor entry and checked across Sv39 and userspace execution.
The external Linux archive is a required prerequisite, so this finite handoff
matrix cannot stand in for OS execution.

The [graduation review](../../cores/cpu05/verification/backlog5/GRADUATION.md)
maps all nineteen mandatory scenarios, the five milestones, coverage
exclusions, original adversarial obligations and common assessment items to
their executable records. Its checker revalidates the earlier independent FP,
integer, privilege, translation, ordering, formal and regression campaigns.
Missing prerequisites or damaged aggregation records must be rejected.

## CPU6 and CPU7: actual SMP userspace

The [minimal OS profile](../backlog6/boot/README.md) uses unpatched upstream
OpenSBI/Linux with a documented kernel configuration and the reviewed two-hart
userspace program. The program creates two processes sharing memory, pins them
to separate harts, independently checks the assignments with `getcpu`, and
verifies **1,024 shared atomic increments** and the completion protocol.

The observer separately requires supervisor and user retirement plus Sv39 on
both harts. An early kernel banner or secondary-hart startup alone cannot
close G009. A malformed-DTB execution must fail at its named input checker.

| Actual completed run | CPU6 | CPU7 |
|---|---:|---:|
| Completion cycle | 117,213,573 | 151,791,763 |
| Contiguous execution segments | 5 | 7 |
| Hart 0 user retirements | 1,599 | 3,275 |
| Hart 1 user retirements | 1,573 | 1,562 |
| Hart 0 supervisor retirements | 4,532,458 | 5,236,922 |
| Hart 1 supervisor retirements | 1,410,249 | 729,571 |
| Checked shared atomic total | 1,024 | 1,024 |
| Portable damaged-evidence controls | 44 passed | 44 passed |

Each accepted run begins with a cold reset. Checkpointed segments retain the
actual simulator state, with contiguous cycle counts and a checked hash chain.
The retained build receipts describe source-preserving C++ optimization; no
RTL assertion or architectural observer is removed. The archive also checks
that the exact userspace ELF is embedded in the kernel and that the exact
kernel is embedded in the OpenSBI payload.

- [CPU6 OS evidence](../../cores/cpu06/verification/backlog6/boot/results.json)
- [CPU6 graduation checker](../../tools/cpu06-backlog6.py)
- [CPU7 OS evidence](../../cores/cpu07/verification/backlog6/boot/results.json)
- [Checkpointed OS validator](../../tools/cpu05-10-backlog6-boot.py)

These are configured initramfs workloads, not full Linux distributions.
Coherence, memory order, numerical semantics and formal safety retain their
separate evidence and assumptions. In particular, successful Linux execution
does not replace CPU6's earlier two-cache/two-line proof or its finite
adversarial protocol coverage.

## Exact remaining inventory

| CPU | Open IDs | Count |
|---|---|---:|
| 8 | G007, G008, G009 | 3 |
| 9 | G007, G008, G009 | 3 |
| 10 | G007, G008, G009 | 3 |
| **CPU1–10** | | **9** |
| 15 | V008, V009, G001 | 3 |
| 16 | G001 | 1 |
| 28 | V001–V012, G001 | 13 |
| **Repository total** | | **26** |

CPU24–26 use the current `sync/requirements.json` ledgers, matching the canonical
audit. Their older parallel-stage ledgers are retained historical records and
are not counted again. CPU28 remains a specified stage with thirteen opens.

## Revalidation and publication integrity

```sh
make backlog-check
make curriculum-check coverage-audit
```

The [nine-item gate](../../tools/early-backlog6-nine.py) requires the exact
[closure plan](closure-plan.json), eighteen validator invocations and the
original-contract negative controls. The [result](results.json) binds current
sources, records, configuration, documentation and the
[raw validation log](checks.log).

The [baseline inventory](historical-file-inventory.json) identifies all
**14,074 tracked files** at the starting commit. Seven compressed originals
restore the changed ledgers and overview/build files. The gate reconstructs
that exact baseline and runs the unchanged previous publication gate, which
recursively revalidates all earlier batches. All **177 prior CPU1–10 closures**
remain required. Historical validators and receipts are not rewritten to
accept a new count.

The existing GitHub Actions archived-evidence job invokes `make backlog-check`.
Portable revalidation uses Python and committed evidence; it does not require
the original build directories or rerun hours of simulation. Per-stage
instructions and source-pinned recipes support fresh execution separately.
