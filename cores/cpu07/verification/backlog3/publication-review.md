# Independent publication review of CPU7–10 backlog3

This review strengthens the acceptance gate for the existing **18 CPU7–10
requirements** in the third batch. It adds no requirement closures or simulator
coverage. The original simulator sources, campaign runners, test files,
execution reports, raw logs, binary hashes and build/run receipts are unchanged.

## Finding and correction

The original CPU7 predictor and CPU8–10 core negative-log parsers matched the
expected fatal and its corresponding stop, but could also accept an unrelated
diagnostic with a logger prefix. The original positive parsers recognized UVM
errors only at the beginning of a line. Successful runs also lacked an explicit
check that the final observed cell preceded the success summary and normal
simulator completion.

`tools/cpu07-10-backlog3-review.py` first runs each original campaign validator,
including its source fingerprints, expected cell inventory, command identity,
binary correspondence and exact negative diagnostic. It then independently:

- Rejects UVM error/fatal tokens anywhere in a log line.
- Requires exactly one fatal and one matching stop for a negative run, counting
  diagnostic tokens even when a logger or timestamp prefixes them.
- Rejects normal completion and coverage/success markers in negative runs.
- Rejects prefixed, foreign or repeated campaign success markers.
- Requires all positive cell markers before the unique success summary, followed
  by the unique normal simulator finish.

The composed-coverage binding script calls this review as a mandatory gate and
binds its current source and test files separately. Only the composition indexes
are regenerated: earlier simulator receipts are neither rewritten nor described
as executions of the new reviewer.

## Validation

All **seven original campaigns and 22 execution records** pass the stricter
review, preserving **164,202 existing observed cells**. The count comprises the
CPU7 predictor campaign and each CPU8–10 backend and production-core supplement.
It is not an additional simulation or a count of new requirements.

The dedicated adversarial test executes **91 damaged-log controls**. It copies
each archive into a temporary directory, changes a raw log, updates that copied
run receipt's log hash and re-signs the copied artifact inventory. Rejection must
therefore come from the content review rather than a stale checksum. **61 controls
also explicitly demonstrate that the prior campaign validator accepts the damaged
log before the new mandatory review rejects it.** Repeated acceptance of the same
error class across campaigns is counted as test instances, not separate RTL bugs.

No production RTL defect was found in this review. The original finite backend
and predictor scope remains: these records do not establish complete inherited
regression, external OS qualification, unbounded formal progress or tapeout
signoff.

```sh
python3 tools/cpu07-10-backlog3-review.py check
python3 tools/cpu07-10-test-backlog3-review.py
python3 tools/cpu07-10-backlog3-bind.py check
```
