# Independent unit oracles and required evidence

The unit benches use transaction models, public outputs and independent byte
storage. They never read the DUT's private FTQ reference counters or use the
DUT's history/decode helpers to compute expected values.

## Aligner

`cpu12_aligner_tb` enumerates eight starting halfword offsets and all sixteen
four-lane length patterns. `layout_mask` is a 128-bit, per-cell witness and must
be all ones. Each layout also faults each possible lane and removes either the
first or, for a 32-bit instruction, second authorized halfword. The reference
constructs expected instructions from bytes and requires a strict valid prefix,
original instruction PC, and exact missing/faulting address. It executes 1,666
checks, including 768 permission-hole cases and an odd-PC fault.

## Predictor

`cpu12_predictor_tb` stores base/direction state as integers and independently
models tagged counters, usefulness, allocation and aging. It compares every
public table entry after each transaction. All four providers, three allocatable
tables, eight signed-counter states and four usefulness states are mandatory.
The 36-cell RAS action/depth mask must be all ones; all sixteen x1/x5/non-link
register combinations are exercised at depths zero through eight.

Saved-history checks train after changing the speculative history, one case for
each of 64 raw history bits. A targeted alias test makes the fast direction table
disagree with a correct backing provider; training that fast steering metadata
must not allocate an unnecessary longer-history entry. Tagged indirect contexts
have eight distinct expected targets. Multi-position blocks verify every possible
first-taken halfword position and an all-not-taken block; discarded suffixes must
not affect history. Complete RAS snapshots recover nested wrong-path calls.

## Frontend

`cpu12_frontend_tb` uses a delayed, reorderable response BFM and an in-order
commit BFM. Response bytes are captured when a request is accepted, allowing
old code bytes to return after a fence/context change. The independent event
ledger distinguishes queued, backend-owned and committed-before-observed
references. Its raw-byte oracle and retirement PC oracle do not trust predictor
outputs as architectural truth.

The normal campaign requires every accepted prefix from zero through four,
multiple epoch race classes, every bounded lookahead degree, both pressure
classes, four-wide dispatch and retirement, live retirement backpressure,
committed-owner recovery, stale refills/predictions, nonbinding prefetch drops,
partial permissions, active joint reset and a precise 32-bit straddling fetch
fault. The `FTQ=2,BACKING=8` configuration exercises the minimum queue with the
maximum implemented backing delay. In particular, full FTQ pressure must drain
an available partial dispatch prefix: otherwise metadata retained by fewer than
four queued instructions can block allocation of the region needed to assemble
a four-instruction batch.

`+OVERRIDE` trains a conditional branch at the end of its block and independently
resolves outcomes. Both beneficial and harmful accepted backing target changes
must occur, as must exact-token branch recovery. The ordinary and tiny queue
configurations use the same oracle and marker with campaign-specific metrics.

`+IRQ` makes backend emptiness coincide with the final service-registered
retirement prefix, separately for widths one through four. Its independent
architectural PC oracle requires interrupt injection to use the youngest
visible retirement's next PC; a one-cycle-old committed-PC register is
insufficient. The BFM retains committed observations separately from live
backend occupancy, matching this timing boundary.

`+NEGATIVE=early_ftq_reuse` changes the id of a real observed allocation to that
of an already-owned region. `+NEGATIVE=obsolete_refill` changes the epoch of a real
observed executable refill. The modified observations enter the same normal
checker used by positive runs. They must fail `FRONT_FTQ_EARLY_REUSE` and
`FRONT_OBSOLETE_REFILL`, respectively. A positive run does not claim these
expected-failure campaigns ran; the runner records them separately.

## Integrated ownership checks

Both CPU12 multicore wrappers attach `cpu12_frontend_owner_monitor` to each
actual hart's public event and registered-retirement streams. The independent
ledger accounts for queued references, exact backend tokens, commit protection,
transport lifetimes, recovery and final release. It compares raw commitment to
the next registered architectural prefix and checks every retirement's identity.
The SMP campaign requires a real IRQ, queue-only drain and context/code fences.
The focused coherent-snoop campaign requires actual killed ownership on hart 0;
its workload does not issue interrupts or instruction/translation fences.

After architectural halt, the wrappers wait for all frontend and accepted
transport owners to drain, with a 4,096-cycle bound. No additional instruction
stream is launched to make the accounting pass. Final conservation equations
must hold for every hart, including allocations/releases, commits/retirements,
dispatch/recovery ownership and request/response pairs.

## Scope of closure

The complete length-layout and RAS action/depth cell masks are exact evidence for
those bounded subproducts. They do not automatically close the larger products
in the curriculum verification table. Inherited full-core, memory, privilege,
coherence and architectural trace suites remain necessary. `requirements.json`
preserves each original full product and any unresolved feasible interactions.
