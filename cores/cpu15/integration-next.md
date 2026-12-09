# CPU15 next milestone: execute a predicted load value

**Historical wave-one plan.** The scoped integrated core and runahead foundations
have now been implemented. See the [wave-two validation report](validation-wave2.md)
for accepted execution evidence, current limits and remaining full-stage work.
The original prospective design below is retained for traceability.

**Prospective implementation plan.** This note describes work after the standalone
wave-one predictor and validation tracker. It is not an implementation receipt,
an architectural test result, or closure of any original CPU15 requirement.
The [implementation waves](wave-plan.md) and original [verification plan](verification.md)
remain the stage contract.

## Smallest meaningful integrated scope

Build a CPU15-local derivative of the qualified CPU14 core that admits **one
outstanding prediction for a plain scalar integer `LD` at the actual ROB head**.
Require a real integer destination, natural alignment, checked translation and
permissions, a cacheable address, and no accepted actual completion before
prediction admission. Allocate the tracker record before making the guessed
operand available. Ineligible loads execute normally.

Begin with one declared single-hart, fixed-domain, centralized-delivery profile
and a supported four- or six-lane qualified-core configuration. Limit prediction
admission rather than changing the core to an unsupported width. These scope
restrictions do not establish privileged domain control, general speculative
load admission, multiple live predictions, or runahead.

The milestone must let a real dependent instruction execute with the guess before
the real load returns, then preserve the architectural trace on both equality
and mismatch. Conservative inclusive recovery can cancel the predicted load and
every younger owner. Selective dependent replay and full prediction-ancestry
tracking remain later work.

Keep the qualified CPU14 and shared source files unchanged. Proposed new modules
such as `cpu15_core`, `cpu15_backend`, `cpu15_operand_fabric`, and
`cpu15_prediction_control` are future code names, not existing implementations.

## Actual interfaces to extend

| Inspected CPU14 source / block | Existing behavior | CPU15 change |
| --- | --- | --- |
| [Qualified backend](../cpu14/rtl/cpu14_qualified_backend.sv): `entry_t`, dispatch allocation, `fabric_ownership` | Real tokens, physical destinations, source tokens, source generations and cluster ownership are allocated together. `allocation_o` reports accepted owners. | Bind prediction identity to the actual load token and destination generation; retain prediction metadata separately from actual completion. |
| Same backend: `delivery` instance and operand selection in `transition` | `delivery_ready` enables issue; `delivery_value` is captured into registered `request_d[].operand`. `live_o` supplies captured operands to memory execution. | Deliver a qualified speculative operand through this real path, with public observation of its producer and consumer owners. |
| [Predictive operand fabric](../cpu14/rtl/cpu14_predictive_fabric.sv): `transition`, `route_q`, `captured_q`, `operand_q` | Existing predictions reserve a delivery cycle for accepted integer ALU producers. A matching **actual** `producer_result_i` supplies the value. | Add an explicitly speculative value offer, bounded route admission, capture and cancellation. Distinguish it from an actual-result bypass. |
| Qualified backend: `retirement_outputs` | `retire_plan` uses completed ROB state, global commit readiness, serial/fault conditions and replay. Accepted retirement updates committed rename maps. | Stop the actual retiring prefix at an unvalidated predicted owner. Accept tracker commit only on the same real architectural retirement event. |
| Qualified backend: `recovery_outputs` and rename reconstruction | Inclusive replay removes the selected owner and younger owners, then reconstructs maps and free registers from committed names and survivors. | Arbitrate tracker replay with existing recovery; acknowledge only an accepted matching recovery. Suppress prediction for the restarted instance. |
| [Qualified core](../cpu14/rtl/cpu14_qualified_core.sv): backend, LSQ, execution and service connections | Wires authoritative memory results, memory replay, backend/frontend redirects and architectural retirement. | Connect predictor/tracker control to these real events. Include active prediction obligations in quiesce/reset drainage. |
| [Bounded memory pipeline](../cpu14/rtl/cpu14_memory_pipeline_bounded.sv): `lsq` instance; [bounded LSQ](../cpu14/rtl/cpu14_lsq_bounded.sv): `exact_recovery` and candidate search | Actual captured address/data feed memory execution. Store/coherence violations request replay. Eligible stores become held transport requests. | Add the order-validation/revocation adapter and propagate an additional store barrier into request formation/admission. |

## Connection rules

### Separate predicted readiness from actual completion

A guessed load operand may authorize a matching consumer capture. It must not
set the load's `done`, clear its actual-value busy state, fabricate a memory
result, or write the guess as the load's ordinary durable PRF value. Continue to
obtain the real load through the existing memory/completion path.

Use the accepted `memory_result_o` packet's architectural `value` and fault
information for actual validation. Raw bus words and `memory_completion_o.value`
are not interchangeable with an extended architectural load result. Preserve
exact ownership and handshake accounting when results are held, canceled or
stale; do not block drainage of canceled transport responses behind tracker
backpressure.

The first cohort may conservatively contain every younger owner. Their
speculative execution results can propagate through normal physical-register
ownership, but none may enter architectural state ahead of the unvalidated
head load. Failure must cancel the entire affected suffix, including already
completed consumers, pending routes and held execution requests.

### Bind true retirement and training

The [tracker contract](verification/value-tracker-contract.md) defines
`commit_ready_o` as a query for the oldest **tracked prediction**, not a complete
architectural commit decision. The real backend must retain all its existing
retirement conditions and add prediction validation to the retiring prefix.
Drive `commit_valid_i` only for an owner actually included in that prefix.

Use real committed load observations to train the [predictor](verification/value-predictor-contract.md),
including normal unpredicted loads needed to establish confidence. The one-port
training interface needs an explicit policy for multiple eligible retirements:
queue their observations or limit the relevant retirement prefix. Never repeat
a held training-valid event or silently reinterpret completion as retirement.

The core's internal backend `retired` event is the pre-edge commit consumed by
`cpu11_service`; public `retire_o` is registered by that service. Choose and
document the training edge so the same instruction is observed exactly once.

### Establish real order validation and revocation

The existing bounded LSQ exposes negative replay from late older-store address
resolution and matching coherence snoops. It has no general positive final-order
handshake. Add a documented adapter that derives a positive verdict from the
actual load, LSQ and retirement state, and forwards a later violation before
commit. ROB-head-only admission simplifies the first obligation but does not
make a constant legal verdict sufficient.

An equal actual value with a same-edge order revocation must not retire or train.
Do not wait for the tracker's registered replay request before suppressing that
edge. When another recovery occurs, retain an older surviving prediction or
cancel it through an explicitly accepted recovery; an unconditional tracker
flush on every younger branch redirect would lose its validation obligation.

### Gate stores before a transport obligation exists

CPU14 permits a live ROB-head store with checked address/data to become
irreversible before final retirement, including while global `commit_ready_i`
is low. The [qualification contract](../cpu14/verification/qualification-contract.md)
states this boundary. Therefore, gating retirement alone does not connect the
tracker's store barrier to memory safety.

Apply the additional barrier when the CPU15-derived LSQ selects/forms a store
request. Preserve existing live-head, translation, permissions, byte-mask and
ordering checks. Once a request has been presented or accepted, retain its
stable payload and transport-drain contract; do not withdraw it by changing
combinational valid gating. Check the resulting writes at the accepted physical
and coherent serialization boundaries, not only at store-data capture.

### Preserve recovery and lifetime contracts

Use the real inclusive token/PC recovery and verify the reconstructed rename
state. A tracker acknowledgment must mean that the matching restart was accepted.
The restarted instance must execute without the failed prediction, including
when its real completion faults.

Document the complete owner encoding from the CPU14 token and relevant
epoch/context identity. Zero-extension of the token alone does not establish
cross-reset lifetime. CPU14's monotonic-token exhaustion assertion and retained
transport/reset guard remain necessary; include the new prediction state in
their drainage obligations.

## Directed architectural acceptance test

Adapt the real-core environment in
[cpu14_qualification_core_tb.sv](../cpu14/tb/cpu14_qualification_core_tb.sv).
Retain its independent [RV64 interpreter](../cpu05/tb/cpu05_ref_pkg.sv), separate
physical/architectural bytes, accepted-store authorization, and actual execution
units. Extend public observations for prediction admission/use, actual validation
and recovery. Do not seed predictor arrays or inject fabricated consumer results.

Use one repeatedly executed load PC with `x7 = 3`:

```assembly
loop:
    ld    x5, 0(x10)
    add   x6, x5, x7
    sd    x6, 0(x11)
    # Architectural loop counter and branch.
```

First retire at least three same-PC loads of `7` for threshold two. For the
mismatch case, execute a real architectural store of `9` to the source after
training and before the victim iteration. This exercises normal cache
invalidation. Hold the victim's real data response while keeping the short
instruction loop available. Observe dynamic allocation tokens to distinguish
warmup stores from the victim's speculative store.

| Case | Required mechanism observation | Architectural result |
| --- | --- | --- |
| Enabled, correct value `7` | The dependent add is accepted with operand `7` and produces `10` before the authoritative load response; validation then permits retirement. | Reference trace agrees; the visible store contains `10`. |
| Enabled, actual value changes to `9` | Before the real response, the accepted add produces `10` and the real store-data stage captures it. No victim store becomes visible. Actual `9` triggers inclusive recovery; the restarted instance does not predict again. | Original speculative consumer owners do not retire; re-execution produces `x5=9`, `x6=12` and the intended visible store of `12`. |
| Prediction disabled | No predicted-operand use occurs before actual completion. | The same program/input has the same architectural result as its enabled counterpart. |

The early-use checker must observe `issue_o[p].valid && issue_ready_o[p]`, the
victim load's source token, the predicted operand, and an actual ALU result
before the matching authoritative memory result. A lookup, route announcement
or prediction counter alone earns no credit. Observe the dependent store's real
data capture separately from physical/coherent visibility.

Add a focused equality-plus-ordering case: hold commit after equal actual data
arrives, introduce a real matching coherence probe, and release commit on that
violation edge. Require replay with neither retirement nor training. The
[existing recovery composition fixture](../cpu14/tb/cpu14_recovery_composition_tb.sv)
and [coherent fabric model](../cpu11/tb/cpu11_serial_fabric_model.sv) provide inspected
examples of real peer traffic and serialization-event observation.

Finally, mutate the new production integration to disconnect its speculative
operand offer while leaving predictor/tracker bookkeeping active. Require an
exact independent rejection such as `CPU15_W2_PREDICTED_USE_BEFORE_ACTUAL`.
The architectural interpreter alone cannot distinguish a correct baseline from
a disconnected predictor; this negative establishes that the mechanism test can.

Publish acceptance only after these real-core cases, the exact disconnected-offer
negative, and the changed-path regression obligations have source-bound results.
This milestone still leaves the original full CPU15 interaction products and
runahead graduation requirements open.
