# CPU10 strict-audit coverage binding

`results.json` remains the original executed, source-bound campaign. Its `cells`
object is grouped by requirement. The shared strict coverage auditor expects a
flat map; `coverage.json` is the exact projection of each original count to
`CPU10-Vnnn/original-cell-key`.

This is an integration mapping, not a new simulation run, new measured cell, or
additional requirement closure. The original runner, README, simulation report,
build/run receipts and raw logs remain unchanged. Requirement wording, status,
interaction definitions and cell membership also remain unchanged; only the
coverage path and namespaced key representation are updated.

The adapter first runs the original full archive validator. The derived index
binds all canonical source and artifact hashes, the exact canonical results.json
SHA-256, its own adapter source, and this explanation. Check mode reconstructs
the entire index and requires exact equality, then calls the unmodified shared
`coverage-audit.validate_checked` directly for every selected requirement.

```sh
python3 tools/cpu08-10-backlog2-coverage.py write --cpu 10
python3 tools/cpu08-10-backlog2-coverage.py check --cpu 10
python3 tools/cpu08-10-backlog2-coverage.py negative-tests --cpu 10
```

The rejection controls include missing, unobserved and fabricated cells; missing
report/adapter/raw-log hashes; a changed canonical-report hash; a foreign
requirement's cell; and direct reproduction of the original nested-cell failure
through the strict auditor. They mutate only in-memory copies and do not run a
simulator or modify canonical evidence.
