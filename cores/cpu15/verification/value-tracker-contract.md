# CPU15 wave-one prediction tracker contract

`cpu15_value_tracker` is a standalone validation and recovery control component.
It does not execute instructions, maintain a rename checkpoint, perform a memory
transaction, or implement runahead. Its outputs are intended for a later CPU15
integration with the qualified CPU14 core. The original CPU15 stage requirements
remain open until that integration and its declared campaigns are qualified.

## State and identity

The component retains up to `ENTRIES` live predictions. Each accepted allocation
stores the complete `OWNER_W`-bit owner token, age, PC, domain, and predicted
value. The real value and memory-order verdict arrive independently. Defaults
are four entries, a 128-bit owner, 16-bit age, 64-bit PC/value, and 16-bit domain.
All widths and the number of entries must be positive.

An owner is opaque to this component. Its caller must encode every relevant
domain, hart, epoch, transaction, ROB, physical-register, and allocation-generation
field without truncation or ambiguity. All response and commit comparisons use
the entire owner token. Matching only a recycled table or physical-register index
is insufficient.

One instance serves one architectural retirement/recovery stream. The supplied
ages and restart checkpoints must refer to that stream; this is not a multi-hart
checkpoint controller. A full owner can distinguish late responses from another
hart or context without implementing the architectural context-switch boundary.
Draining/flushing that boundary before a new context is admitted remains an
integration obligation.

An allocation is accepted only when an entry is already free, its full owner is
not live, and its unsigned age is strictly greater than every current live age.
Consequently, a wrapped or nonmonotonic age cannot enter an occupied cohort. A
commit does not supply a same-edge free-entry bypass. Allocation and a successful
commit may coincide when a different entry was already free.

There is also no allocation-to-response bypass. A response for an owner that is
not yet live is rejected even when that owner is being allocated on the same
edge. The caller establishes the record before presenting its authoritative
completion or order verdict.

The caller must not reuse a complete owner token while a prior response carrying
that token can recur. This component does not manufacture epochs or establish an
external response-drain barrier. Full token rollover/exhaustion and minimum-width
counter qualification belong to the later CPU15-V009 integration. Emptying the
cohort permits a new age sequence; it does not authorize full-owner reuse.

## Handshakes and observation

All inputs and combinational outputs describe the transfer at the next rising
clock edge. A transfer requires `valid && ready`. The diagnostic accepted/rejected
signals and `train_valid_o` are combinational transfer indicators, not delayed
completion pulses. A monitor samples them before the accepting edge. An accepted
value or verdict becomes available to commit on a later edge; there is no
same-edge validation bypass.

The value and order interfaces are ready whenever reset/flush is inactive and no
replay request is pending. A stale or duplicate input is consumed with the
corresponding `*_rejected_o` asserted, without changing a record. This allows an
external transport to drain old identities. The two response ports can transfer
independently in the same cycle, including transfers for different owners.

`value_accepted_o` requires a live complete owner and no previously accepted real
value. A second actual completion is rejected even if its value or fault bit
differs. The transport is required to provide one authoritative completion per
owner; it cannot correct a previous completion by sending a duplicate.

`order_accepted_o` accepts the first verdict for a live owner. A later negative
verdict can revoke a previously accepted legal verdict before commit. Repeated
legal verdicts are rejected. A legal verdict after an accepted violation cannot
resurrect that owner: the violation initiates replay and cancels the cohort.
The caller must present a store/coherence/fence violation before the affected
owner commits. Discovering an ordering violation after architectural retirement
is outside this component's contract.

Reset is asynchronous and active low. Reset and `flush_i` suppress all
handshakes, training, and replay-valid immediately. On reset or the next flush
edge, every record and replay payload is cleared. Pending responders must retain
their own obligations; the tracker does not claim to cancel the external
transport. A shared reset sequence must also satisfy the predictor's synchronous
reset contract by spanning a rising edge.

## True commit, training, and stores

`commit_ready_o` is a query for the supplied complete owner, independent of
`commit_valid_i`. It is asserted only for the oldest live prediction when:

- Its real value has arrived without a fault and equals the stored prediction.
- A legal memory-order verdict has been accepted and remains unrevoked.
- No same-edge accepted failure, pending replay, reset, or flush blocks commit.

An accepted commit clears that record and produces exactly one training transfer.
`train_owner_o`, `train_pc_o`, and `train_domain_o` come from the retained record;
`train_value_o` is the actual completed value. Inactive training payloads are zero.
The predictor must never be trained from allocation or speculative consumer
execution. An integration connects training only to actual retirement, preserving
the other CPU14 architectural and exception conditions.

`store_allow_o` is a conservative **additional speculation barrier** for the
queried `store_age_i`. It is false when any live prediction has an age less than
or equal to that age, even when that prediction is validated but not yet retired.
It is also false during reset, flush, a pending replay, or any accepted same-edge
failure. A new prediction accepted on the same edge also blocks permission when
its age is less than or equal to the queried store age. A committing prediction
remains part of the pre-edge barrier until the next cycle. With no such dependency
permission can be true, including for a store older than all tracked predictions.

This signal is not complete store authorization. The eventual integration must
also enforce CPU14's live ROB-head ownership, legal address/data, permission,
ordering, and coherent-memory conditions. This standalone component cannot by
itself demonstrate that an architectural store was prevented or performed.

## Replay state transition

| Current state / event | Accepted work and next state |
| --- | --- |
| Reset or flush | No transfer or training; clear all records and replay state. |
| Normal, no failure | Accept eligible allocations/responses/oldest commit independently; retain other live owners. |
| Normal, accepted wrong value, actual fault, or order violation | Block same-edge allocation, commit, training, and store permission; retain response observations; register one replay request. |
| Replay pending, receiver stalled | Hold the entire replay payload and all live records; block allocation, commit, training, stores, and both response ports. |
| Replay pending, receiver accepts | Clear the entire prediction cohort and replay payload; return to normal on the next cycle. |

The registered replay request becomes visible after the failure edge, even if
`replay_ready_i` was already high. Its restart target is the oldest live,
unretired prediction's stored owner/age/PC, which can be older than the failure.
This deliberately conservative restart includes every prediction in the cohort.
The receiver's acknowledgment promises that the relevant checkpoint/restart has
been accepted and that the corresponding speculative work will be canceled.
Actual checkpoint restoration and suppression of stale CPU execution results are
later integration obligations.

The failed owner is selected from the accepted failures on that edge, using the
smallest age. If both response interfaces fail the same owner, the reason order
is actual fault, then ordering violation, then unequal value:

| `replay_reason_o` | Meaning |
| ---: | --- |
| 0 | No recorded replay reason. |
| 1 | Real value differs from its prediction. |
| 2 | Memory-order verdict is illegal, including equality plus an ordering violation. |
| 3 | The authoritative real completion reports a fault. |

No later response can change a held replay request because both response ports
are backpressured. Flush/reset explicitly cancel it. A stale response following
acknowledgment is rejected unless the caller incorrectly reused its complete
owner identity.

## Independent checking and mutation boundaries

The wave-one verification environment models the live owner set, allocation ages,
real observations, order verdicts, and accepted commits independently from DUT
state. It must observe payload stability during replay backpressure, block a
younger commit, and reject a commit on the same edge as an ordering revocation.
An equal actual value without legal ordering never earns commit or training.

Two unique source anchors support real, temporary RTL mutations in the build
directory. `CPU15_MUTATION_ANCHOR_ORDER_GATE` identifies the real commit condition
`order_seen_q[commit_index] && order_legal_q[commit_index]`. Removing that condition
must trigger the independent missing-validation checker.
`CPU15_MUTATION_ANCHOR_FULL_OWNER_VALUE` identifies the comparison
`owner_q[i] == value_owner_i`. Comparing only low index bits must trigger the
independent stale-owner checker. Neither mutation adds a production injection
port or changes the original checked production file.

These component observations contribute to CPU15-V001, V003, V008, V009, V010,
and V011. They do not close the original full-core dependency, precise exception,
coherence, domain-switch, epoch-exhaustion, or reset interaction products.
