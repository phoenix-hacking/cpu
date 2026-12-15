# CPU10 incremental completion

Starting commit: `50823858c35dd3f10151d935ee955a07d4f22c93`.

CPU10 starts with 18 checked requirements and three open requirements. The
original IDs, titles, required interactions and previously checked rows remain
the acceptance contract. Completed milestones are published independently so a
later interrupted simulation or proof does not lose earlier work.

| Requirement | Current state | Completion evidence required |
| --- | --- | --- |
| CPU10-G008 | Open; actual-source proof work in progress | Reduced inductive safety, reset-reachable antecedents, explicit fair-progress reasoning and semantic negative controls |
| CPU10-G009 | Checked | [Complete cold two-hart OpenSBI/Linux qualification](../../cores/cpu10/verification/backlog7/boot/README.md), including checked userspace synchronization |
| CPU10-G007 | Open; archived prerequisite audit passes | All original graduation clauses, inherited campaigns, formal and external OS prerequisites |

## Verified starting evidence

The [prior-evidence check](prior-evidence-check.log) revalidates the committed
CPU10 archives. It does not rerun successful simulations. The check accepts all
56 declared runs, all 57 ordinary native UVM bins, all twelve mandatory scenario
rows, the finite backend and actual-core interaction products, exact mutation
failure/repair evidence, and five controlled equal-retirement-trace experiments.

```sh
python3 tools/cpu07-10-backlog4-closures.py check --cpu 10
```

## External firmware and OS milestone

The unchanged CPU10 RTL completed one cold OpenSBI 1.6 / Linux 6.12.60 execution
at **102,195,372 cycles** across 21 contiguous segments. Both harts executed
supervisor and userspace instructions under Sv39. The guest independently
checked its hart assignments and the shared atomic result of 1,024. The raw
console contains `CPU_BOOT_SMP_SHARED_OK`, the matching independent observer
summary, and normal simulator completion. The original source-bound archive
validator passed, and all 44 damaged-evidence controls were rejected.

CPU10 now has **19 checked requirements and two opens**, G008 and G007. The
repository has 19 canonical opens. The [publication receipt](results.json)
binds the exact current sources, complete raw boot archive, unchanged original
requirement text and remaining counts.

```sh
python3 tools/cpu08-10-backlog7-boot.py check --cpu 10
python3 tools/cpu08-10-backlog7-boot.py self-test --cpu 10
make cpu10-completion-check
```

## Historical preservation

The [baseline](baseline.json) and compressed tracked-file inventory preserve
the starting Git tree. Original status/routing files are retained verbatim as
compressed files so later CPU10 updates can coexist with the frozen historical
publication checks. The initial preparation checkpoint closed no requirement;
later closures require their complete canonical evidence and negative controls.

## Remaining engineering

Formal work uses the production physical-register backend, with a stated
reduced geometry and environment assumptions. Simulation assertions alone do
not satisfy G008. The OS gate is now complete using CPU10's own execution.
Final graduation composes only complete,
validated prerequisites and retains explicit optional-feature status.
