# CPU5 AMO interaction evidence

`results.json` binds the current stage-local L2 RTL, the independent SystemVerilog
byte-memory oracle, the runner, exact commands, build logs and raw observations.
The positive run completed 4,815 transactions, including 1,368 AMOs. It observed
all 1,350 declared AMO interaction cells:

| Axis | Values |
|---|---|
| Operation | add, swap, xor, or, and, signed min/max, unsigned min/max |
| Lane and width | lower W, upper W, D |
| Old-value class | zero, one, signed maximum, signed minimum, all ones |
| Operand class | the same five width-specific representatives |
| Residency | observed L2 hit or miss |

Cells are emitted only after the old value, resulting bytes, response identity,
error behavior and requested residency have been independently checked. The
serialized L2 interface admits one transaction at a time. This closes the finite
CPU05-V004 contract; it does not establish an exhaustive operand proof or general
weak-memory ordering.

The negative control builds an isolated RTL copy with AMOXOR changed to OR. It
must terminate at exactly `CPU05_L2_CHECK old value returned exactly`; unrelated
errors, success markers and other exit statuses are rejected. Production RTL is
unchanged by that experiment.

```sh
python3 tools/cpu04-07-backlog.py run --cpu 5
python3 tools/cpu04-07-backlog.py check --cpu 5
```

The `check` command reparses retained observed cell identities and validates
current source and log hashes without needing the original build directory.
