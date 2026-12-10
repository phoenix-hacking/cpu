# CPU15 final-policy integration boundaries

The current implementation target is `cpu15_policy_core`. The qualification
index distinguishes executions of this target from preserved tests of earlier
CPU15 tops and isolated components. A passing old certificate is not promoted
into new-core coverage merely because source files are imported.

## Supported mechanisms

The value predictor supplies one plain integer ROB-head load at a time. The
owner includes the warm epoch, hart, software/privilege domain, ROB token,
physical destination, and destination generation. Operand delivery propagates
that owner, while the actual load still executes. Retirement requires actual
value validation and the revocable LSQ ordering verdict. The first
implementation uses an inclusive producer-and-younger replay rather than
selective dependent-only replay. Retried instances suppress prediction.

Runahead admission requires an eligible issued, unresolved ROB-head load, a
corresponding accepted physical request, machine mode with bare translation,
no MPRV or active PMP configuration, hart zero, centralized operands, no pending
interrupt or admission stop, and no live value-prediction cohort. Runahead
captures architectural state, executes its explorer, drains accepted owners,
restores state, and restarts the triggering load. Its stores use temporary byte
state and cannot become coherent architectural stores.

The external enable pins are configuration caps held stable for a program.
Fetched legal machine-mode policy CSR writes are the supported runtime control
mechanism. They take effect at actual retirement; lower-privilege writes trap.
Domain writes and the inherited context boundaries flush predictor history.
These labels are neither cache partitions nor a noninterference proof.

## Reachability and recovery obligations

| Combination | Implemented boundary | Required qualification interpretation |
|---|---|---|
| Live value prediction and runahead in ENTRY through RESTORE | Entry requires no live prediction; the active runahead barrier masks prediction admission and flushes the normal backend | Overlap with that active controller interval is excluded by the current admission contract. A delayed physical trigger response can outlive restoration; the exclusion does not cover every later response coincidence. This source argument does not substitute for an exhaustive proof. |
| Older unresolved store or fence with a newly admitted prediction | Prediction admission selects the actual ROB head; serialized older instructions cannot remain behind that head | Exercise ordering/coherence verdicts that are reachable; preserve the original broader store/fence obligation until reviewed against the admission boundary. |
| Younger branch and live predicted load | Predicted operands may execute younger branches while their producer remains unresolved | Check branch recovery preserves the older producer, then require inclusive producer replay when actual value/order fails. Same-edge arbitration needs its own observed case. |
| Trap or interrupt during runahead | Runahead blocks ordinary retirement and reacts to cancellation; the normal precise boundary is reached after restoration | An external pending event and an architecturally taken trap are different events and must be counted separately. |
| Warm reset during a live prediction | Fresh admission stops; already accepted work and physical owners drain | Continue the sequential oracle through drainage; require empty ownership before local reset. Warm request is not an immediate halt of all retirement. |
| Response retained across warm reset | External transaction identities survive local reset; new owners use a new warm epoch | Reinject genuine prior responses while a fresh owner is live; check rejection and subsequent real completion, including repeated epochs. |
| Transport ID exhaustion/recycling | New traffic fails closed at exhaustion; recycling requires the explicit external acknowledgment contract | A finite no-wrap execution or a fabricated acknowledgment does not prove provider-certified safe recycling. |

The separate policy recovery campaign supplies actual runahead-state reset and
repeated-prediction-epoch witnesses. It does not claim every pairwise event
occurs on the same clock or that minimum-width exhaustion is proved. The
architectural UVM and inherited campaigns retain their declared program and
configuration sets. Component poison/temporary-store products, bounded formal
adapter safety and integrated core execution remain separate evidence types.

## Memory-service composition

The adapter reserves a single ordinary slot shared by trigger/normal demand,
plus separately counted exploration slots. A queued demand can wait for the
ordinary owner to drain. It is not a second simultaneously live ordinary
request. Its finite pressure campaign checks one, two and four exploration
slots under two explicit bounded test providers and checks full transport
owners. The explorer and full-core tests add real admission, cancellation,
checkpoint and coherent-memory paths. These results establish behavior under
those providers; an arbitrary external memory system still needs its own
request, response, ordering, quiescence and recycle guarantees.

## Completion interpretation

Each original requirement remains visible in `remaining.json`. Current passing
certificates qualify their exact source bytes, programs, parameter points,
seeds, negative controls and stated assumptions. Native executions, archived
revalidation, bounded proofs and source-level reachability arguments have
separate meanings. Neither their counts nor a rough engineering completion
estimate are probabilities of correctness.

Remaining cumulative software/platform suites, recovery coincidences,
minimum-width identity/recycle obligations, service composition and physical
implementation measurements must be reviewed before the full curriculum stage
can graduate. No synthesis, timing, power, full operating-system boot or
whole-core information-flow result is inferred from a passing native campaign.
