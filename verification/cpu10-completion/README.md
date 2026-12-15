# CPU10 incremental completion

Starting commit: `50823858c35dd3f10151d935ee955a07d4f22c93`.

CPU10 starts with 18 checked requirements and three open requirements. The
original IDs, titles, required interactions and previously checked rows remain
the acceptance contract. Completed milestones are published independently so a
later interrupted simulation or proof does not lose earlier work.

| Requirement | Current state | Completion evidence required |
| --- | --- | --- |
| CPU10-G008 | Open; actual-source proof work in progress | Reduced inductive safety, reset-reachable antecedents, explicit fair-progress reasoning and semantic negative controls |
| CPU10-G009 | Open; platform preparation in progress | Genuine cold OpenSBI/Linux execution, both harts, checked synchronization and retained source-bound logs |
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

The [baseline](baseline.json) and compressed tracked-file inventory preserve
the starting Git tree. Original status/routing files are retained verbatim as
compressed files so later CPU10 updates can coexist with the frozen historical
publication checks. No requirement is closed by this preparation checkpoint.

## Remaining engineering

Formal work must use the production physical-register backend, with a stated
reduced geometry and environment assumptions. Simulation assertions alone do
not satisfy G008. The OS gate requires actual execution of CPU10; another CPU's
boot log is not CPU10 evidence. Final graduation composes only complete,
validated prerequisites and retains explicit optional-feature status.
