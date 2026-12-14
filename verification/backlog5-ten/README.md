# Ten CPU verification closures — December 14, 2026

This publication finishes **10 original verification requirements** from the
published baseline `6b68a6361edf2c9122401f149e591aa8a2ee30f5`. The CPU1–10
backlog decreases **28 → 18**, and the canonical repository count decreases
**45 → 35**. There are now **419 checked, 35 open and 2 explicitly inapplicable
requirements**, for 456 total. Of the original 195 CPU1–10 opens, 177 are closed.

The work packages were already developed in the preceding unpublished work.
This publication selects complete packages, reviews their original obligations,
revalidates the retained evidence, connects an exact ten-item publication gate,
and preserves unfinished work as open. The production RTL is unchanged.
No simulation or solver campaign is represented as newly executed by this
publication: current checks replay the archived results and validate their
source, derived models, commands, raw logs, traces and expected outcomes.

## Exactly ten original requirements

| CPU | Closed IDs | Evidence |
|---|---|---|
| 1 | G007 | [Graduation qualification](../../cores/cpu01/verification/backlog5/README.md) binds all twelve original scenarios, preceding gates, retained actual-core formal proof, independent negatives and repaired replay. |
| 3 | G007, G008 | [Cache formal and graduation qualification](../../cores/cpu03/verification/backlog5/README.md) checks tag/owner validity, refill completeness, dirty-victim preservation, byte masks and fair progress, with inherited M/C and architectural suites. |
| 4 | G007, G008 | [Protection formal and graduation qualification](../../cores/cpu04/verification/backlog5/README.md) checks PMP/CSR locks, precise traps, authorized bus ownership and backpressure, with protected user execution and device tests. |
| 5 | V006, G008 | [Independent FP numerical verification](../../cores/cpu05/verification/backlog5/FP_README.md) and [five reduced formal targets](../../cores/cpu05/verification/backlog5/FORMAL_README.md). The separate OS and full-stage graduation rows stay open. |
| 6 | G008 | [Two-cache/two-line coherence proof](../../cores/cpu06/verification/backlog5/README.md), with independent newest-byte state, ownership, response identity and conditional progress. |
| 7 | G007, G008 | [Pairing and engine qualification](../../cores/cpu07/verification/backlog5/README.md), supported dual-ALU structural safety, separately measured mechanism effects and all earlier architectural/privilege/SMP prerequisites. |

Every original requirement ID, title and required interaction is preserved.
Unselected rows are byte-equivalent as parsed records to the published baseline.
The gate rejects documentary waivers, deleted obligations, skipped validators,
unfinished checked rows and additional unreviewed transitions.

### Why CPU2 remains open

CPU02-G008 explicitly includes **physical timing evidence before graduation**.
Available RTL formal work cannot discharge that clause. CPU02-G007 and G008
therefore remain unchanged and open in this publication. CPU3/4 use their
inherited executable suites without claiming that CPU2's physical-timing
graduation has been completed.

## What the evidence establishes

### CPU5 floating-point behavior

The active independent oracle is SystemVerilog. It implements arithmetic with
exponent-tracked significands, exact rational remainder comparisons and integer
square-root comparisons; it does not call production FPU helpers or obtain
answers from a lookup table. Python constructs and revalidates the witnesses.

The numerical product contains **12,302 specified class/flag cells** across
29 operation categories and binary32/binary64. It explicitly reviews unreachable
flag combinations. Both independent algorithms are checked against the
**17,856 committed external SoftFloat/TestFloat vectors**. The SV unit campaign
also includes **5,000 arbitrary-operand checks**.

All 12,302 witnesses execute as instructions in the actual CPU5 core and L2
under zero delay and randomized delay/backpressure up to 17 cycles. Static and
dynamic rounding alternate, and independent architectural and byte-memory
checking remain enabled. Corrupted oracle results, a production inexact-flag
mutation and corrupt retirement flags must fail at their named checkers. The
repaired unit campaign completes again. This is the specified finite cross,
not an exhaustive theorem over every F/D bit pattern.

### Reduced formal safety and progress

CPU3/4/5/6/7 proof records distinguish reset-grounded safety and temporal
induction from finite reachability and deliberate counterexamples. Positive
models are reconstructed from current production sources plus read-only
observers and declared abstractions. Changed derived models, missing symbolic
inputs, altered query modes and absent cover traces are rejected.

CPU5 checks CSR, L2/atomics, MMU, PMP and engine control, with **42 named
reset-grounded premises**, five RTL mutation counterexamples and two inductive
fair-progress proofs. Its PMP equivalence configuration has two active entries;
the CSR lock model retains all sixteen production entries. Arithmetic results
at symbolic engine helper boundaries are covered by the independent simulation
campaigns rather than inferred from a control-only theorem.

CPU6 retains the real fabric and two private caches, using an explicit
unique-response sequential memory contract at the L2 boundary. An independent
byte-level model checks newest data and partial-store preservation. The reduced
proof's documented atomics, alias, DMA and quiescing exclusions remain visible;
the prior finite suites retain their separate scope.

CPU7 proves its actual supported simple integer-ALU pairing policy for all
inputs and checks production-engine retirement and ownership by induction.
Unsupported RAW/WAW pairs serialize. FP/MMU/CSR/PMP helper outputs are symbolic
for structural safety. The distinct G009 external OS gate stays open.

Progress claims depend on explicit endpoint-service fairness and interference
conditions. None promises completion when an external endpoint can stall
forever. These records establish their declared RTL verification contracts;
they do not establish physical signoff or unrestricted ISA certification.

## Exact remaining inventory

| CPU | Open IDs | Count |
|---|---|---:|
| 2 | G007, G008 | 2 |
| 5 | V018, G004, G007, G009 | 4 |
| 6 | G007, G009 | 2 |
| 7 | G009 | 1 |
| 8 | G007, G008, G009 | 3 |
| 9 | G007, G008, G009 | 3 |
| 10 | G007, G008, G009 | 3 |
| **CPU1–10** | | **18** |
| 15 | V008, V009, G001 | 3 |
| 16 | G001 | 1 |
| 28 | V001–V012, G001 | 13 |
| **Repository total** | | **35** |

CPU24–26 are counted from their current `sync/requirements.json` ledgers,
matching `tools/coverage-audit.py`. Their parallel-stage verification ledgers
remain historical records and are not added a second time. CPU28 remains a
specified stage; its thirteen open rows do not describe a completed CPU.

## Revalidation and publication integrity

```sh
make backlog-check
make curriculum-check coverage-audit
```

The first command invokes [early-backlog5-ten.py](../../tools/early-backlog5-ten.py).
Its [plan](closure-plan.json) must name exactly the ten IDs and the full required
validator/negative-control list hard-coded in the gate. It checks current source
hashes, proof modes, archived executions, raw logs and required witnesses.
`*.vcd` proof witnesses are intentionally retained even though transient
simulation waveforms are generally ignored by Git.

The [baseline inventory](historical-file-inventory.json) identifies **all 13,645
tracked files** at the starting revision. Fourteen compressed originals supply
the prior ledgers and overview/build files. Every historical file is rebuilt
and checked against its original Git blob and mode in a disposable directory.
The unmodified fourth-batch gate then replays the preceding three gates, so all
**167 earlier CPU1–10 closures** remain independently validated. Previous
validators and receipts are not rewritten to accept the new count.

The [result](results.json) binds the exact publication inputs and the
[validation log](checks.log). The existing GitHub Actions archived-evidence job
runs `make backlog-check`, so it automatically runs this new gate. Portable
archive checks require Python and committed files only. Fresh simulation and
formal commands, tool versions, assumptions and model configurations are in the
linked per-stage reports.
