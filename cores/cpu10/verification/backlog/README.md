# CPU10 backlog: lifetime and recovery checker controls

This campaign closes **CPU10-G003**, the two checker-negative experiments required
by the stage plan. It preserves all broader PRF interaction and formal gates as
open.

The native backend executes the three declared seeds with **36 integer / 36 FP**
physical registers and repeats them with **33 / 33**. Every positive run must meet
its source-manifest configuration, twelve-scenario mask and event gates. These
include independent free/owned partitions, exact prebranch-owned → older-commit-
freed → younger-reallocated → branch-killed lineages in both namespaces, protected
old consumers, late-response reuse, nested recoveries, precise faults and resets.

The two intended negative experiments are paired with a passing run of the same
36/36 binary:

| Deliberate observation corruption | Required exclusive diagnostic |
|---|---|
| A noncurrent source appears free while a consumer still owns it | `CPU10_LIFETIME` |
| Post-recovery free-set observation hides a location that should be free | `CPU10_RECOVERY_LEAK` |

These are observer-negative controls, not RTL mutations. Each requires simulator
exit 1, exactly one intended fatal, its matching source-location `$stop`, no pass
banner, and no negative-run coverage. Source-bound build receipts, raw run logs,
commands and hashes are retained beside this file. A timeout or unrelated error
does not satisfy the gate.

```sh
python3 tools/cpu08-10-backlog.py run --cpu 10 --jobs 2
python3 tools/cpu08-10-backlog.py check --cpu 10
```

`results.json` is the archived evidence entry point. Checking it revalidates the
recorded outcomes and source/artifact hashes without rerunning simulation.
The campaign does not establish complete PRF cross coverage, arbitrary-latency
proofs, whole-core UVM qualification, or stage graduation.

The recorder snapshots the complete source inventory before running and rejects
any change during the campaign. Archive checks compare canonical build and run
fingerprints, embedded source maps and runner identities, require the exact
artifact inventory, and regenerate each reviewed matrix-mutant transformation.
The targeted validator rejection controls can be rerun with:

```sh
python3 tools/cpu08-10-test-backlog.py
```
