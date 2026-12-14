# Third CPU1–10 backlog batch — 50 original requirements

This batch closes **50 existing requirements** from the 128 open at main commit
`c65d31e5dd808f1744baeabf698baafdb55064f8`, leaving **78 open**. The original
identifiers, titles and mandatory interaction text are preserved. No new
requirement IDs, documentation-only substitutions or split-row accounting are
used to reach that total.

Together with the first 17 and second 50 closures, **117 of the original 195
open CPU1–10 requirements are checked**. This is a requirement-inventory count,
not a percentage of overall CPU design completion or a claim of bug freedom.
Production RTL is unchanged. Deliberately broken RTL and controlled baseline
variants exist only inside the new verification directories.

## Exact requirement inventory

| CPU | Original requirements closed in this batch | Newly checked | Open before | Open after |
|---|---|---:|---:|---:|
| [1](../../cores/cpu01/verification/backlog3/README.md) | V001, V003, V009, G004, G005, G008 | 6 | 9 | 3 |
| [2](../../cores/cpu02/verification/backlog3/README.md) | V005, V006, V008, V009, V011, G006 | 6 | 12 | 6 |
| [3](../../cores/cpu03/verification/backlog3/README.md) | V010, G004 | 2 | 5 | 3 |
| [4](../../cores/cpu04/verification/backlog3/README.md) | V002, V008, V009, V010, V011, V012, G005, G006 | 8 | 12 | 4 |
| [5](../../cores/cpu05/verification/backlog3/README.md) | V008, V009, G003 | 3 | 21 | 18 |
| [6](../../cores/cpu06/verification/backlog3/README.md) | V003, V004, V005, V010, V011, G005, G006 | 7 | 16 | 9 |
| [7](../../cores/cpu07/verification/backlog3/README.md) | V009, V010 | 2 | 14 | 12 |
| [8](../../cores/cpu08/verification/backlog3/README.md) | V005, V006, V009, V010, V012 | 5 | 13 | 8 |
| [9](../../cores/cpu09/verification/backlog3/README.md) | V006, V008, V009, V010, V012 | 5 | 13 | 8 |
| [10](../../cores/cpu10/verification/backlog3/README.md) | V005, V006, V007, V008, V009, V012 | 6 | 13 | 7 |
| **Total** | **50 unchanged original rows** | **50** | **128** | **78** |

The prefixes in the table are the corresponding CPU numbers, for example
CPU05-V008. The machine-readable [baseline](baseline.json) records the original
status and contract for every row. The [original open-work descriptions](original-open-obligations.json)
also preserve the exact pre-closure explanations for these fifty rows, including
the retry and response-channel obligations found during publication review.
The [combined result](results.json) validates
the exact set of allowed open-to-checked transitions and rejects changes to the
original inventory or interaction wording.

## What the new evidence checks

- **CPU1–3:** complete finite arithmetic and branch products, independently
  delayed channels and recovery, ownership/reset interactions, controlled
  pipeline throughput, and instruction-cache synchronization. CPU1 also has
  explicit reduced formal safety/progress obligations with recorded assumptions,
  nonvacuity checks and expected counterexamples. CPU1 and CPU3 G004 validate
  every original V001–V012 row; they do not close other graduation gates.
- **CPU4:** real core traps and PMP, UART/GPIO FIFO and interrupt behavior,
  DMA access/guard bytes, debug halt and step, whole-SoC reset/reboot, a retained
  peripheral RTL mutation, and controlled arbitration experiments.
- **CPU5:** 1,008 full-core cells across two memory-delay schedules, 848
  production CSR trap/interrupt cells, actual FP state save/restore and accrued
  flags, and all three original checker-negative obligations. The FP control
  uses the independent 17,856-vector golden corpus. The full supported cause
  table is checked at the CSR boundary, with actual core integration checked
  separately; boundary coverage is not presented as full-program coverage.
- **CPU6:** simultaneous offered coherence requests, queued-peer fault/retry,
  transient L1 probes, requester-ID reuse, CPU/DMA ownership, quiesce and warm
  hart reset, retained RTL failure controls and controlled resource experiments.
- **CPU7:** target aliasing and return-stack depth/overflow/underflow products,
  legal compressed instruction forms, recovery and invalidation. The measured
  domain follows the implemented predictor and instruction contracts.
- **CPU8–10:** precise fault metadata, full/empty queue wraps and completion
  holes, late responses after slot/register reuse, nested recovery, speculative
  maps, physical-register reclamation, scheduling pressure and reset. Independent
  accepted-program ledgers check backend interfaces; separate production
  core/L2 programs exercise actual U/S/M entry, nonzero FP flags, younger-store
  suppression and dirty-cache cold reset.

Every campaign documents its finite product, independent oracle and reachability
restrictions in its own README. Unsupported concurrency or reset behavior is
not manufactured as coverage. Negative controls must fail at their exact
intended diagnostic and never contribute functional coverage. The archive
self-tests corrupt observations, commands, source fingerprints, binary identity
and failure signatures to confirm that incomplete evidence is rejected.

## Publication review

Before publication, the existing local batch was reviewed against the original
requirements and its raw evidence. The review found missing interaction evidence
and acceptance weaknesses, which were repaired within the same fifty rows.

| Requirement or gate | Additional evidence and correction |
|---|---|
| CPU02-V011 | [Actual occupancy and stall observations](../../cores/cpu02/verification/backlog3/timing/README.md): 88 required cells, 56 identical-image programs and 11,200 independently checked retirements per positive campaign. The full campaign repeats after exact missing-witness and retirement-corruption controls. Twenty-seven archive controls include removal of the required evidence binding and mismatched observation ordering. |
| CPU06-V011 | [Failed-quiesce retry](../../cores/cpu06/verification/backlog3/retry/README.md): both harts and both dirty-writeback failure beats over three timing configurations, giving 12 positive cases. The unchanged bench rejects an RTL variant that falsely reports successful quiescence. Thirty-seven archive controls and an independent relocated check validate the evidence. |
| CPU06-V005 | [Response-channel ownership](../../cores/cpu06/verification/backlog3/responses/README.md): six remaining response boundaries, 48 positive program cells and 28 exact rejections. Passive replay controls establish checker sensitivity; four actual L2-to-fabric wire injections exercise the production identity/type assertion. The existing external-memory-to-L2 controls remain part of the original archive. |
| CPU7–10 archive acceptance | [Independent publication checks](../../cores/cpu07/verification/backlog3/publication-review.md) require exclusive expected diagnostics and ordered cell, success and completion markers. All seven original campaigns and 22 execution records pass. Of 91 damaged-log controls, 61 reproduce acceptance by the old parser followed by rejection under the new gate. |

The supplementary simulations have their own source inventories, build records,
binary identities and execution logs. The original campaign records remain
unchanged. The independent CPU7–10 review is mandatory in the composed coverage
gate; its checks add no simulator coverage. None of these repairs introduces a
new requirement ID or increases the batch count.

The dedicated `backlog-archives` GitHub Actions job runs `make backlog-check`
on pushes and pull requests. It needs no simulator installation and checks the
same committed evidence and damaged-archive controls as a clean local checkout.

## Reproducible review

From a clean checkout with Python and make:

```sh
make backlog-check
```

This revalidates archived execution evidence. It requires neither the original
build tree nor an installed Verilator, UVM library or formal solver. The command
executes the portable checks for both prior batches, all new campaign validators,
their damaged-evidence tests, and the final original-contract/status audit.
The exact command inventory and captured output are in [results.json](results.json)
and [checks.log](checks.log). Fresh simulation/formal reproduction commands are
provided in each per-core README and require the stated toolchain.

Four already-checked CPU1 rows had source-bound summaries but no raw artifacts
in the available checkout. Their unchanged control-transfer, byte-memory and
UVM reset benches were rerun and their complete new evidence was archived in
[`cpu01/verification/backlog3/inherited`](../../cores/cpu01/verification/backlog3/inherited/README.md).
Those four refreshed rows contribute **zero** to the 50 new closures. Other
previously completed campaigns are revalidated from their existing artifacts.

Earlier aggregate reports remain immutable. They bind the README text that
existed when they were recorded; exact copies are retained as
`previous-root-README.txt` and `previous-standalone-README.txt`. This lets the
current documentation report the new totals while validating the actual prior
execution records, rather than rewriting historical results with current hashes.

## Remaining scope

The 78 open requirements retain their original obligations. They include broader
inherited regression/qualification, additional finite products, reduced formal
proofs and stage-specific firmware/platform work. CPU1 and CPU3 mandatory
scenario closure does not imply full-stage graduation. No ISA certification,
unbounded system correctness, synthesis timing, physical implementation or
tapeout signoff is claimed by this batch.

The portable backlog gate validates the fifty new rows and the earlier 67
archived closures. It does not establish every historical checked row. A
[separate strict audit of all checked CPU1–10 rows](legacy-strict-audit.log)
currently stops at pre-existing CPU01-G003 because its original checker-negative
receipts still point into an unavailable `build/results` directory. That row
predates this batch and contributes zero to its closure count. Restoring those
raw receipts or rerunning and archiving the exact experiments remains necessary
for the broader stage qualification; CPU01-G002 remains open.
