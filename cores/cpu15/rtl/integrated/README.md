# CPU15 real-core value-prediction integration

This directory is a CPU15-local derivative of the qualified CPU14 core. It
implements a deliberately narrow value-prediction path. The unchanged CPU14 and
CPU15 wave-one files remain the definitions of their previously qualified
components; the new core requires its own execution evidence. These sources and
their assertions alone do not constitute CPU15 graduation, whole-core formal
proof, privileged-domain support, multiple simultaneous predictions or runahead.

## Supported prediction admission

The core preserves the complete qualified-core interface and adds
`value_prediction_enable_i`, `value_prediction_debug_o`, and
`value_prediction_use_o[ENTRIES][3]`. Its supported widths remain four and six.
Prediction is enabled only for centralized delivery (`mode_i == 0`), hart zero
and fixed domain zero. Other configurations and an explicit disable execute the
ordinary path, without predictor training or retirement-prefix throttling.
Existing CPU14 runtime-configuration stability requirements still apply.

One prediction may be outstanding. The candidate must be the actual registered
ROB head, with a nonzero integer destination, a plain integer `LD`, checked
translation and permissions, an aligned eight-byte access, and an address in the
inherited cacheable region. The LSQ must not already have completed the actual
observation, and a currently offered architectural memory result also prevents
admission. All other instructions execute normally.

The unchanged last-value table uses sixteen entries, full PC/domain tags,
two-bit saturating confidence and threshold two. It needs three equal committed
observations to predict after a cold entry install. A full-owner-tagged pipeline
stage separates table lookup from tracker allocation. The current head must
still match all 280 owner bits when that lookup is admitted. The table is
invalidated by service context/trap/FENCE.I invalidation and synchronous local
reset. A plain `FENCE` does not change the fixed prediction domain or erase its
training. Disable prevents lookup admission and training while preserving table
contents; an already live prediction still has to validate or recover.

## Actual delivery and validation

The unchanged wave-one tracker is instantiated with one entry, 64-bit age and
`OWNER_W = $bits(value_prediction_owner_t)`, which is **280 bits**:

| Field | Width | Actual binding |
| --- | ---: | --- |
| `epoch` | 64 | Cold-domain transport guard's completed warm-reset count |
| `hart` | 64 | Core `HART_ID`, zero for prediction admission |
| `token` | 64 | Real allocated, monotonic ROB token |
| `generation` | 64 | Actual integer physical-register owner; equal to its allocating token |
| `domain` | 16 | Fixed zero in this integration profile |
| `physical` | 8 | Real renamed integer destination |

The tracker allocation edge precedes any speculative offer. The operand fabric
matches the offered token, generation and physical register to a real busy
source owner and a younger consumer. Epoch, hart and domain are shared within
the declared running/reset domain; the complete tuple remains in every stored
speculative route and public capture event. Existing consumer ownership and
recovery checks cancel killed routes. At most one speculative route launches per
cycle. It uses explicit route encoding three, separate from an actual-result
bypass, and the configured local delivery latency.

A guess sets neither the load's ROB completion bit nor its durable register
value, and never clears its actual busy bit. It enters only the real captured
source path. Actual dependent issue, execution results, subsequent operand
captures and store-data capture use the ordinary pipeline. The public use event
reports a due route's actual capture; it does not claim that execution accepted
that operand. The independent testbench must observe accepted issue and result
separately.

Value validation consumes only a matching `memory_result_o.valid &&
memory_result_ready_o` event, including its architectural `value` and `fault`.
Raw transport words and memory completion debug words are not validation values.
The original transport/completion machinery continues to drain canceled and
stale responses; tracker backpressure never holds that transport.

The LSQ's positive order verdict requires a still-live actual head LD with the
checked address attributes, an executed and completed nonfaulting observation,
and no older live LSQ owner. It is independent of external commit readiness.
The existing exact LSQ overlap/coherence replay signal can revoke this verdict,
including after equal-value validation. A negative verdict overrides the
positive verdict on the same edge.

## Retirement, stores, training and recovery

A registered validation mirror is updated only by accepted tracker observations.
It requires actual equality, no fault, and legal order before permitting the
real retiring prefix. Raw matching negative value offers and order revocations
also block that edge immediately, independently of memory completion readiness.
This avoids a retirement-to-recovery-to-completion-ready combinational loop.
An assertion requires every actual tracked retirement to have tracker commit
permission, and another binds tracker training to the same real load record.

Normal unpredicted loads also train, using their real committed architectural
value. When prediction is enabled, the retiring prefix stops after its first
eligible training load, so the one-port table never silently drops another
observation. There is no training queue. `debug.trained` is accepted predictor
training on the backend's **pre-edge architectural retirement**; the inherited
service reports public `retire_o` on the resulting registered edge. This timing
must be accounted for by an independent retirement ledger.

A prediction blocks formation of every new LSQ store request through allocation,
validation and retirement/recovery. The gate acts at candidate selection. A
previously formed, held transport request remains stable and must finish under
its original ownership; the integration does not withdraw it by changing its
valid signal. Under the head-load restriction, no younger store may already be
an irrevocable head-store obligation when prediction is admitted.

A predicted head's genuine LSQ violation reaches the tracker first and blocks
visibility immediately. On the following cycle the tracker's held request
participates in real backend recovery arbitration. Acknowledgment requires the
actual accepted inclusive redirect with matching restart token and PC. Inclusive
recovery removes the failed load and every younger owner, including completed
consumers, then uses the inherited committed-map/free-list reconstruction.
Younger unrelated recoveries preserve an older live prediction. A non-self
recovery that kills the prediction clears its offer immediately at the edge and
uses a registered cancellation flush to drain the tracker on the next edge;
this separates replay arbitration from tracker flush combinationally.

A successful prediction replay records the failed PC, binds the next matching
head instance, and suppresses prediction until that retry actually retires. The
new instance still executes its real load and trains at retirement. If another
recovery kills the retry, suppression remains pending for the replacement.
There is no repeated prediction loop on the failed dynamic instance.

## Reset and finite identity obligations

The original cold-domain reset/transport guard remains unchanged. Core reset is
synchronous and must span a rising clock. An explicit registered bridge drives
the standalone tracker's asynchronous reset: the required core reset edge clears
it, and it becomes available one edge after core reset releases. New admission
waits for the tracker's actual allocation-ready signal.

The epoch starts at zero after cold reset. A completed, fully drained warm reset
increments it before new ownership is admitted. Token wrap is prohibited by the
inherited token-exhaustion assertion; epoch wrap is likewise prohibited and
asserted. These are finite-identity lifetime obligations, not an unbounded
rollover proof. Transport
identifiers retain the existing no-reuse and explicit external epoch-recycle
obligations. A cold reset is a reset of the complete external response domain:
it is not permission to accept old external responses after reusing identifiers.
The integration does not claim to solve arbitrary uncoordinated cold resets.

The core's occupied bitmap includes live prediction and delayed cancellation
state as well as the original operand, execution, LSQ, cache and transport
obligations. Quiesce stops fresh frontend admission and waits for those accepted
obligations to drain before local reset. Predictor table contents and a pending
one-shot retry policy are not outstanding transport obligations.

## Public event timing

All new debug event flags describe the current pre-edge handshake. `admitted`,
`actual_validated`, `order_validated`, `order_revoked`, `replay_accepted`,
`trained`, `tracker_commit`, `tracker_train` and `retry_suppressed` are events.
`replay_requested` may remain asserted until accepted. `active`, actual value,
actual match/fault and full owner remain state observations while that prediction
is live. Cumulative counters report the state before the current edge. A true
speculative capture event carries the full producer owner, real consumer token,
source index and captured value.

The integrated qualification campaign belongs under `verification/wave2/`.
It must independently demonstrate early dependent execution, correct and wrong
predictions, inclusive recovery, equal-value order revocation, actual retirement
training, failed-instance suppression and disabled-path compatibility. Passing
this milestone does not close broader original CPU15 requirements.
