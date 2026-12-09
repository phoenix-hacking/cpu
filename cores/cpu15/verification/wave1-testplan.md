# CPU15 wave-one independent verification

This campaign checks the standalone last-value predictor and prediction
validation/commit/replay tracker. It is an executable control-boundary campaign,
not a CPU15 ISA execution campaign, runahead implementation, or stage-graduation
claim. The twelve original CPU15 scenarios and graduation requirement remain
open until the corresponding core and platform integrations are exercised.

Acceptance is determined by the current source-bound runner receipts, real
native coverage databases, and exact mutation outcomes. This document does not
turn a planned run into a passing result.

## Real RTL and independent observations

`cpu15_wave1_uvm_top` instantiates both production RTL modules. The Accellera
UVM test contains a sequencer, driver, passive monitor and analysis-port-connected
scoreboard. The driver changes public inputs on falling edges. The monitor
copies pre-rising-edge public inputs and outputs before RTL nonblocking state
updates. Neither the stimulus nor scoreboard reads DUT arrays, indices, state
registers, valid bits, counters or internal ready decisions.

The predictor oracle retains a separate history of permitted committed actual
values, full PCs/domains, and saturating confidence. Its index calculation folds
multi-bit arithmetic chunks; the RTL folds individual bits. Every accepted
write, lookup tag, eligibility result and visible confidence is compared. The
tracker oracle uses an age-ordered transaction queue rather than physical DUT
slots. It independently derives accepted/rejected responses, complete-identity
matches, oldest retirement, store barriers, recovery selection and the training
packet. The linked test path derives its predictor-training expectation from
the oracle's true commit event, not the RTL's training output.

## Fixed finite configurations

| Profile | Predictor entries | Confidence threshold | Tracker entries | Age bits |
| --- | ---: | ---: | ---: | ---: |
| Small | 4 | 1 | 2 | 3 |
| Default | 4 | 2 | 4 | 4 |
| Larger predictor | 16 | 3 | 4 | 4 |

Confidence is two bits in each profile. Both seeds 1 and 42 run every directed
boundary and a deterministic seeded traffic supplement. `CPU15_W1_BEGIN`
records the actual seed and elaborated configuration. All response and
allocation identities are 128 bits, with 64-bit data/PC and 16-bit domains.

## Required observations

- Train confidence through installation, every level, saturation, changed actual
  values, PC replacement, and same-PC domain replacement. Exercise disabled,
  uncommitted, missing-actual, missing-order, squashed, globally flushed,
  domain-flushed and reset training rejection separately.
- Compare old-state lookup on an accepted training edge. Train and read every
  table index. Construct equal-index wrong-tag probes spanning every PC and
  domain bit; full tags must reject the aliases. Check another domain's training
  on the same edge as a domain flush.
- Exercise actual-value-first, order-first and same-edge arrivals for legal
  commits, value mismatches, ordering violations and actual faults. Equality
  alone cannot authorize commit. A legal order observation can be revoked by a
  later violation before true retirement.
- Attempt dependent store permission at allocation, validation and recovery
  boundaries. An accepted same-edge older/equal prediction also blocks the
  additional speculation barrier. This output is not the full CPU14 physical
  store authorization rule.
- Flip every one of the 128 identity bits on both completion channels, including
  changes above unchanged low ROB/PRF-like indices. Stale and duplicate responses
  must drain without altering a current owner. A same-edge allocation does not
  make a response immediately live.
- Fill the tracker, complete/retire an older owner under allocation pressure,
  and reuse the vacated slot. Reject duplicate live identities and age rollover
  while an older cohort remains live. Reuse ages only after drain, with distinct
  complete identities.
- Validate a younger prediction before an older one and reject its early
  retirement. Fail a younger prediction and check restart at the oldest live
  checkpoint metadata. In each four-entry profile, keep four distinct owners
  live, validate the two middle owners, fail the youngest, and require restart
  at the oldest while commit/allocation/store requests coincide with failure.
  Exercise older-value versus older-order failure priority
  and equal-age order-versus-mismatch and fault-versus-order priorities.
- Hold replay and response payloads under finite backpressure, accept replay,
  and reject the late canceled responses. Check failure coincident with commit,
  allocation and store permission so no unsafe same-edge action escapes.
- Reset and flush each observed state: empty, awaiting actual value, awaiting
  order, validated-but-unretired, and pending replay. Drive coincident and late
  responses and retirement requests across each cancellation boundary.
- Link the tracker training packet to the real predictor. Only actual validated
  commits train; failed predictions and equality without final order do not.

## Coverage is sampled from checked public events

Native SystemVerilog covergroups cover fourteen predictor events, eight rejected
training gates, all four confidence levels, every accepted table index, twenty-one
tracker events, the complete four-outcome by three-arrival cross, the complete
five-state by two-cancellation-action cross, both training paths, five recovery
priority outcomes, all eight identity regions crossed with both response types,
and all eighty PC/domain tag bits.

Every sample is taken only after the corresponding public result has matched
the independent oracle. Recovery outcomes are sampled when the actual registered
replay request is observed. Stale-identity samples require an actual rejected
response and an independently identified changed identity region. Tag-bit
samples require an observed miss against a valid different full tag at the
reference index. Loop indices alone do not earn evidence.

| Profile | Required observed points | Native ordinary bins | Native illegal bins |
| --- | ---: | ---: | ---: |
| Small/default | 176 | 200 | 14 |
| Larger predictor | 188 | 212 | 14 |

The additional 24 native bins are the marginal coverpoints of the declared
crosses. Every ordinary bin must be reached and every positive illegal-bin
counter must remain zero. The native database, including zero counters, is
retained; the runner independently parses and hashes it. The scoreboard also
requires its complete observed-point inventory, a drained tracker and nonzero
actual training, retirement, recovery and stale-response populations.

## Actual RTL mutation controls

The runner copies the production RTL into a separate build directory and makes
one exact, count-guarded source edit. The ordinary scoreboard remains unchanged.

| Mutation | Required exact rejection |
| --- | --- |
| Remove the predictor's squashed-training guard | `CPU15_W1_TRAIN_GATE` |
| Remove stored legal-order qualification from tracker commit readiness | `CPU15_W1_VALIDATION_GATE` |
| Compare only the low eight owner bits on actual-value completion | `CPU15_W1_OWNER_MATCH` |

Each negative run must reach its one intended UVM fatal, emit no positive
completion, and contribute no coverage credit. Other UVM failures, native
failures, a missed mutation, or a changed production input invalidate the run.

Scoreboard checks latch the first failure and return directly from the active
`write` or `check_phase` caller. This prevents a UVM fatal that schedules
termination from resuming the same observation and reporting another checker.
Later callbacks cannot produce a positive completion after that failure.

## Scope retained for later waves

The tracker reports checkpoint identity/PC/age; it does not yet restore the
CPU14 rename map or execute a precise architectural restart. The store output
is an additional speculation barrier, not a coherent-memory visibility port.
Full-identity uniqueness is a caller contract; the test does not claim safety
after reusing an entire identity while an old response can recur. An epoch
allocator with drain/exhaustion behavior, actual predicted operand consumption,
CPU14 LSQ/coherence ordering integration, runahead state/poison/temporary stores,
MSHR reservation, privilege controls and inherited core/platform replay remain
separate CPU15 obligations. No speedup, energy benefit, whole-core proof or
full-stage completion follows from this component campaign.
