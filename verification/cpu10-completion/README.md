# CPU10 graduation

**21 of 21 original requirements passed. CPU10 has zero opens.** The repository has 17 remaining canonical opens, using the synchronized CPU24–26 ledgers. The production CPU10 RTL is unchanged.

| Gate | Evidence |
| --- | --- |
| G008 · Reduced formal qualification | [Proof and assumptions](formal.md) and [73 checked obligations](../../cores/cpu10/verification/backlog7/formal/results.json) |
| G009 · External OS | [Cold two-hart OpenSBI 1.6 and Linux 6.12.60 boot](../../cores/cpu10/verification/backlog7/boot/README.md) to checked userspace |
| G007 · Final graduation | [205 checks covering ten original clauses](../../cores/cpu10/verification/backlog7/graduation/qualification.json) and [an annotated backend trace](../../cores/cpu10/verification/backlog7/graduation/teaching-trace.md) |

## Evidence and scope

The [starting audit](prior-evidence-check.log) verifies the prior eighteen requirements. The final gate rechecks all twelve scenarios, 56 declared runs, 57 ordinary native UVM bins, pressure with 33 and 36 physical registers per namespace, negative controls and five controlled workload comparisons. The Linux archive covers 102,195,372 consecutive cycles across 21 segments. Both harts executed in supervisor and user mode under Sv39 and the guest checked the shared atomic sum of 1,024. Existing successful simulations and the OS run were revalidated from their archives.

The direct safety and recovery proofs use the two-entry production backend with 34 registers per namespace. The proof allows arbitrary writeback delays. Eventual drain requires explicit service fairness. These results establish the finite curriculum contract. They exclude unrestricted geometry, ISA certification, PPA, CDC/RDC and physical signoff.

## Reproduce the checks

Run from the repository root. The archived checks require no simulator, installed solver or earlier build directory.

```sh
python3 tools/cpu10-backlog7-formal-completion.py check
python3 tools/cpu10-backlog7-formal-completion.py self-test
make graduation CPU=10
make cpu10-completion-check
```

The [publication receipt](results.json) and [transcript](checks.log) bind the accepted ledger, source files and evidence. The checker verifies 15,298 original tracked files against the [baseline](baseline.json) at commit `50823858c35dd3f10151d935ee955a07d4f22c93`. The [original inventory](historical-file-inventory.json.gz) and compressed copies preserve historical inputs. The original titles, interactions, prior eighteen checked rows and every other CPU ledger are unchanged. Preparation records describe the state at their original checkpoints.
