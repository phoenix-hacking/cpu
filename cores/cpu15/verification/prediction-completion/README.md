# Actual prediction-consumer timing supplement

This supplement targets the unchanged six-wide `cpu15_runahead_core`, with
runahead disabled so that prediction ownership is isolated. It retains the
independent RV64 interpreter and coherent memory oracle used by earlier waves.
It adds an explicit sixteen-cell product: ALU, branch, dependent address and
**direct store data**, each with correct/wrong values and authoritative validation
before/after the observed consumer milestone. Eight prediction-disabled programs
supply exact matching retirement traces. Two memory timing seeds execute all
24 programs. The public prediction-enable input closes the target cohort when
the fourth parent load (or its authoritative retry) retires. This prevents a
second, independent prediction of the address consumer from changing the
intended matrix identity; all subsequent architectural execution remains checked.

Timing means accepted ALU result, accepted branch result, accepted dependent AGU
address, or accepted direct store-data capture. Address timing does not claim
that a dependent external read completes before its parent on the serialized
provider. Validation-first wrong values cancel an actual in-flight predicted
operand route before capture; cancellation is the required outcome, and no
completion is invented for the killed consumer. A fixed legal operand latency
of 128 cycles and a short real response hold create these cases. The other cases
use one-cycle operand delivery and a 96-cycle physical response hold. These are
fixed configurations within each cold-reset domain, not internal signal forcing.

Every prediction is bound to accepted allocation and true ROB-head identity.
Every retired instruction is checked by the independent interpreter and compared
with its matching prediction-disabled trace. Every physical store is authorized
from the next independent architectural instruction, and coherent serialization
must match that authorization. Predictor training must match a unique real
eligible retirement; no squashed prediction can earn training credit. The
independent confidence history checks admission after three identical committed
observations and records reset/saturation on committed truth. The target lookup
is compared with hardware; the complete hardware confidence-boundary,
replacement and domain-switch product remains open.

The negative run changes one compiled expression in the actual production
operand fabric so that the predicted route carries value plus one. Acceptance
requires the independent `CPU15_PC_ROUTE_VALUE` checker to reject that exact
mutation. Earlier source and evidence files remain unchanged.

```sh
python3 cores/cpu15/verification/prediction-completion/run.py run
python3 cores/cpu15/verification/prediction-completion/run.py validate
python3 cores/cpu15/verification/prediction-completion/test_validator.py
```

The runner preserves compile receipts, exact source/binary hashes, simulation
logs, raw coverage databases and the compiled mutation in a relocatable archive.
Validation reconstructs the complete generation, linking and execution commands,
including assertions, source order, output paths and seed/coverage arguments;
each binary is bound to its healthy or mutated build. Five focused corruption
controls rehash internally consistent records and require rejection of an
unsupported scope, removed assertions, changed linker, exchanged build binary
and execution of the wrong variant.
This is local reproducibility evidence, not external execution attestation.
`evidence.json` must be present and independently validate before any passing
result is claimed. This supplement does not graduate CPU15, prove arbitrary
programs or supply full privileged, ordering, runahead, inherited or performance
qualification.
