# CPU9 incremental requirement closure

This publication starts at commit
`38bb58a2c8a861508a74c2753fefc916e8817758`, with CPU9's original G007, G008 and
G009 still open. It preserves the original requirement IDs, titles and required
interactions, and every previously checked CPU9 row. A requirement changes to
checked only after its canonical evidence validator passes.

## Published progress

| Requirement | Status | Evidence |
| --- | --- | --- |
| CPU09-G009, external firmware and OS | Checked | [Cold two-hart OpenSBI/Linux archive](../../cores/cpu09/verification/backlog7/boot/results.json) and [revalidation](../../cores/cpu09/verification/closure/g009/README.md) |
| CPU09-G008, reduced formal qualification | Checked | [All 57 original obligations](../../cores/cpu09/verification/backlog7/formal/results.json), including the [reset-to-drain witness](../../cores/cpu09/verification/backlog7/formal/drain/README.md) |
| CPU09-G007, complete stage graduation | Open | Requires the formal gate and complete inherited/adversarial qualification |

CPU9 has 20 checked rows and one open row, G007. The repository has 21 canonical
open requirements. These are requirement counts, not percentages of hardware
correctness. The OS evidence already satisfies the original userspace and
secondary-hart requirement; no scope reduction was needed.

## Reduced formal milestone

The final actual-source qualification composes all 57 original obligations:
51 accepted original solver queries, 55 arithmetic/range/predicate-partition
and equivalence certificates for five expensive obligations, and one new
reset-reachable drain witness. The new witness follows the unchanged source
model from reset through step 18 and independently checks six ordered
allocations and retirements, both ROB slots, final emptiness and register values.
Its fixed external service schedule applies only to this existential cover;
no safety or progress premise is changed. Sixteen damaged-record controls pass.

The proof configuration has two circular ROB entries, four architectural names
per integer/FP namespace, six allocated lifetimes, both allocation/retirement
lanes, all five FU ports and full-width values and identity comparisons. Safety
permits arbitrary service delays; eventual progress requires the stated fairness
assumptions. This is reduced backend qualification, not unrestricted ISA,
physical implementation or 64-bit lifetime-exhaustion signoff. The previously
accepted source, model and solver records remain unchanged.

```sh
python3 tools/cpu09-backlog7-formal-drain.py check
python3 tools/cpu09-backlog7-formal-drain.py self-test
```

## Historical evidence and current acceptance

The previous CPU8 publication intentionally bound all earlier source and ledger
bytes. Applying any later CPU9 closure directly to that frozen view would fail
its integrity check. The new gate reconstructs exactly 14,888 tracked files at
the CPU9 starting commit, verifies their Git blob identities and recursive Git
root tree, and executed the original CPU8 publication checker in its recorded
input view. That completed execution is retained in the
[historical receipt](history/receipt.json), including all seventeen original
command outputs and negative controls. Later publications rehash every original
input and reuse this exact successful execution; current CPU9 checks still run.
Historical records and their negative controls remain unchanged. Seven baseline files are retained as compressed
originals because the current publication can update their status or routing.
All other baseline files must still match their recorded identities.

The starting commit also contains later CPU9 boot and adversarial additions
that were absent from the frozen CPU8 receipt. Those files are verified against
the starting inventory and retained for CPU9 acceptance, but excluded from
the older checker's directory discovery. No file named by either the CPU8
receipt or its earlier baseline inventory can be excluded. This preserves the
older execution's actual input set without rewriting its recorded hashes.

The current view independently reconstructs each newly closed CPU9 row from
its immutable original contract, exact reviewed scope and complete validated
cell inventory. Both the proposal and registered row must match. Source-bound
raw evidence and damaged-evidence controls remain required.
G007 cannot close before both G008 and G009. Unfinished rows and all other CPUs'
canonical requirement ledgers remain unchanged. The gate recomputes remaining
counts using the canonical audit, including the synchronized CPU24–26 records.

```sh
make backlog-check
make cpu09-completion-check
python3 tools/cpu09-completion.py self-test
python3 tools/coverage-audit.py --cpu 9 --validate-evidence
# Optional full replay of the unchanged historical publication:
python3 tools/cpu09-completion.py history
```

The [publication receipt](results.json) binds the current source/evidence bytes
and the [transcript](checks.log) records the executed checks. These commands
review archived executions; they do not rerun successful simulations or replace
formal proof with simulation. New proof results remain a separate prerequisite.
The existing GitHub Actions archived-evidence job runs the same `backlog-check`.
