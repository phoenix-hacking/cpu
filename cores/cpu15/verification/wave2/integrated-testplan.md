# CPU15 integrated value prediction: finite execution campaign

This plan describes the native SystemVerilog campaign in
[cpu15_integrated_tb.sv](cpu15_integrated_tb.sv). Its accepted result, when
present, is recorded by the wave-two runner in `evidence.json` and
`evidence-run.zip`. Source presence and elaboration alone do not constitute an
executed result. All original CPU15 stage requirements remain open.

## Actual execution boundary

The test instantiates `cpu15_core` and the unchanged
[CPU11 coherent fixture](../../../cpu11/tb/cpu11_serial_fabric_model.sv), which
contains the real CPU06 coherent fabric. It initializes an external byte image,
fetches ordinary RV64 instructions, and observes accepted public core and fabric
transactions. It does not initialize predictor arrays, supply execution results,
or read internal scheduling readiness to determine expected behavior.

The independent [RV64 interpreter](../../../cpu05/tb/cpu05_ref_pkg.sv) checks every
architectural retirement. A separate accepted-owner queue tracks the live ROB
population and head. An architectural rename map and free-register ledger track
source generations, physical destination allocation, retirement reclamation, and
recovery reconstruction. The full predicted tuple is checked as cold-reset
epoch, hart, token, generation, domain, and physical destination. This campaign
uses epoch/hart/domain zero; it does not claim warm-reset or multi-domain closure.

Physical writes require authorization from a cloned interpreter at the next
architectural instruction. Their exact byte masks and values are checked before
acceptance. A second ledger follows accepted write IDs to actual successful
coherent serialization events. The coherent fixture independently checks its
physical-memory and architectural-byte histories.

## Programs and required observations

The original five cases cold-reset the entire core/fabric domain and run the same
27-record program. Four calls reach one shared `LD x5; ADD x6,x5,x7; SD x6; RET`
routine. The first three committed loads return 7; `x7` is 3. A real source
store, followed by an architectural FENCE, precedes the fourth call. The fence
prevents a younger victim load from completing through an older outstanding
store before it reaches the prediction admission boundary.

| Case | Prediction | Fourth actual value | Required outcome |
| --- | --- | --- | --- |
| Disabled correct | Off | 7 | Independent baseline; no guesses, captures, training, or value replay |
| Enabled correct | On | 7 | Real dependent ALU executes 7+3 before actual completion, then validated retirement |
| Disabled changed | Off | 9 | Independent changed-value baseline; final x5=9, x6=12, stored value=12 |
| Enabled mismatch | On | 9 | Real early result10 and store-data10; no wrong physical write; inclusive replay; true retry retires9/12 |
| Equal-value order revocation | On | 7 | Accepted actual/order validation, real peer write7, same-edge commit rejection, inclusive replay and correct retry |

The test holds the fourth load's genuine external response for 64 cycles. For
enabled cases, it requires three distinct observations before releasing that
response: accepted execution using predicted operands, an accepted real ALU
result, and real dependent store-data capture. A predictor lookup or isolated
capture event is insufficient. The disabled baselines must lack early guessed
execution. Enabled architectural traces must match the relevant disabled trace
record for record.

The order case holds external commit readiness after victim launch, releases the
equal-valued actual response, and waits for independently checked actual and
positive-order validation. A peer request then writes 7 through the real
coherent fabric. The core snoop input comes from that request's successful
serialization event. Commit readiness rises on the revocation edge; the
prediction must neither retire nor train. The value-equal order failure must
produce a reason-2 inclusive replay of the original dynamic owner.

Both failure cases require the original load and its executed dependent add and
store owners to disappear through the public inclusive recovery boundary. The
replacement load must have a new accepted owner, an observed retry-suppression
event, a real actual result, and a correct architectural retirement. Wrong or
revoked instances never count as committed predictor training.

## Branch and dependent-address extensions

Five additional cases preserve the preceding programs and checks. They add a
disabled/enabled branch pair and a disabled/correct/revoked address trio. The
branch programs retire 29 records each; the three address programs retire 27
records each. The complete intended inventory is 274 architectural records,
including each terminal trap, and 164 enabled-versus-disabled trace comparisons.
These counts are acceptance criteria until a matching execution certificate is
present.

The branch routine loads 7 during its three committed warm-up calls. A `BEQ`
compares the loaded value with an independently initialized 7, skipping an add
when equal. Before the fourth call, a real source store changes the actual value
to 9. The enabled case must accept the real branch issue and taken result using
predicted7 before the held actual response returns. A younger, non-inclusive
branch redirect must preserve the older predicted load and its complete owner.
The checker derives the required branch target from the accepted operands and
encoded displacement; it does not use the observed redirect as its own expected
cause. The subsequent value mismatch must replay the load and branch. Actual9
then takes the non-equal fall-through path, computes 12, and stores 12. The
complete trace must match the disabled branch baseline.

The address routine loads a real aligned pointer from the source location and
uses it directly in `LD x6,0(x5)`, followed by a store of x6. The pointed-to byte
image contains 7. In the enabled cases, the child's accepted AGU event and cache
request must precede the parent's authoritative response. Both carry the actual
child token and the independently expected pointer address. These observations
are distinct from the later external read: the inherited physical service is
serialized, so the child's external transaction follows parent value validation
while external commit readiness keeps the parent unretired. The correct case
requires the real child memory completion after parent validation, followed by
the same architectural trace as the disabled address baseline.

For the address-revocation case, a one-entry external transport buffer copies
the genuine coherent child response on its accepted handshake. It preserves the
complete response payload and tag. Consuming that response at the fabric side
allows a real peer write of the same parent pointer to serialize while the core
still waits for the child's response. This real snoop must revoke the parent and
cause inclusive replay. Only after the public recovery removes both owners does
the buffer release the old child response to the core. The checker requires an
unchanged late physical response, a real stale-return observation, and no accepted
completion or architectural retirement for the killed child. A fresh child
owner must subsequently load the true value7 and retire correctly. No response
payload, execution result, or DUT readiness state is fabricated.

The additional timing observations deliberately separate instruction completion
from address generation and physical transport:

| Consumer observation | Executed timing cell |
| --- | --- |
| Dependent ALU completion | Before actual-value validation in the original enabled cases |
| Dependent branch completion and redirect | Before actual-value validation, preserving the older prediction |
| Dependent load AGU and cache acceptance | Before the parent's actual-value validation |
| Dependent load authoritative completion | After parent value validation and before parent retirement |
| Killed dependent load physical response | After inclusive recovery, with no architectural completion |

The full V001 consumer-by-timing product remains open. In particular, these
programs do not claim both timing directions for every consumer kind, a direct
predicted store-data consumer, or a physically concurrent lower transport.

## Falsification and coverage

The runner's disconnected-offer negative modifies one expression in the actual
new production operand route. The unmodified test must reject it with exactly
`CPU15_W2_PREDICTED_USE_BEFORE_ACTUAL` at the finite response-release deadline.
No testbench switch fabricates a failure. This test specifically distinguishes
real early dependent execution from a disconnected predictor/controller wrapper.

A second production mutation removes the LSQ's negative-order override for the
queried predicted owner. The test derives the expected revocation directly from
the real coherent snoop, independently tracked active owner, accepted actual
response, and previously legal order. It requires the negative verdict and
blocks every architectural retirement lane on that edge. The exact expected
checker is `CPU15_W2_ORDER_COMMIT_GATE`; a missing DUT verdict cannot suppress
the test's expected collision.

[cpu15_wave2_cov_pkg.sv](cpu15_wave2_cov_pkg.sv) declares 42 ordinary native
functional bins and six illegal-default bins: ten completed cases, eight
accepted mechanism observations, four checked visibility/timing barriers, four
architectural completions, four ownership observations, and twelve branch/address
extension observations. All 25 original ordinary bins remain present. Samples follow
checked public events or a completed independently checked case. Separate
Boolean hit maps provide an independent finite closure check; native counter
records remain the runner's evidence. No loop index by itself credits execution
or mechanism coverage.

The strict runtime envelope is `CPU15_W2_BEGIN seed=N width=N`, followed by one
`CPU15_W2_PASS` only after every case and required observation passes. Metrics
count actual interpreter comparisons, public transfers, executions, validations,
recoveries, and committed training. Component transactions are not counted as
architectural instructions.

## Scope still open

This campaign covers one ROB-head plain integer LD prediction at a
time in CENTRAL mode, with fixed domain/hart and width profiles supplied by the
runner. It exercises ALU and branch execution, predicted address generation, a
real dependent read, and derived store data. The remaining consumer/timing cells,
direct predicted store-data consumption, arbitrary overlapping predictions,
translation faults, interrupts, reset with live predictions, mode changes, and
runahead execution require additional evidence. It is a native architectural
campaign, not a claim that a new UVM architectural environment or the complete
CPU15 verification plan has been finished.
