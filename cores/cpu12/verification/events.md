# Public frontend observation stream

`cpu12_core.front_event_o[32]` exposes combinational transactions for the current
clock edge. A monitor samples them with the accepted handshakes, before sequential
state advances. `valid` selects records; numeric `kind` is five bits. Identity,
epoch, token and addresses are all 64 bits. Events are emitted in dependency
order within an edge, including commitment before registered retirement and
recovery before physical-slot release.

| Kind | Number | Independent monitor action |
|---|---:|---|
| ALLOC | 1 | Require inactive monotonic region `id`; remember allocation epoch. |
| DISPATCH | 2 | Move one queued reference to backend token ownership. |
| RETIRE | 3 | Require exact committed token ownership; release its reference. |
| DEMAND | 4 | Allocate a transport token for a binding fetch. |
| PREFETCH | 5 | Allocate a transport token for a nonbinding fetch. |
| REFILL | 6 | Observe matching response; `mask` identifies authorized halfwords. |
| STALE | 7 | Rejected obsolete response; `late=1` distinguishes backing prediction. |
| OVERRIDE | 8 | Accept the matching, still-undelivered region's backing correction. |
| DECODE_CORRECT | 9 | Cancel younger predicted regions after instruction inspection. |
| RECOVER | 10 | Remove queued references and killed uncommitted tokens. |
| TRAIN | 11 | Reserved event code; predictor training counters provide current observation. |
| FREE | 12 | Require both queued and backend reference counts to be zero. |
| DROP | 13 | Nonbinding candidate or service prefetch rejection. |
| IRQ | 14 | Backend injection without an FTQ-owned instruction byte record. |
| FENCE | 15 | Full context/code synchronization at the inherited service boundary. |
| DECODE | 16 | Add one queued reference to a live region. |
| COMMIT | 17 | Mark raw backend commitment protected pending registered retirement. |

For RECOVER/FENCE, `token` is the backend cutoff; `taken` means inclusive and
`fault` means cutoff zero/full flush. For transport events, `token` is the fetch
request lifetime, `pc` is the requested address, and `next_pc` is the original
instruction PC when a request is emitted. `prefetch` distinguishes request class.

DECODE, DISPATCH, COMMIT and RETIRE retain the **original allocation epoch** of
their owning FTQ region, even after the current fetch epoch advances. An epoch
advance does not by itself invalidate an older committed metadata owner. A FREE
may therefore correctly occur after an old-epoch architectural retirement.

A checker must not release all owners on a full recovery: commitments already
observed at the same edge survive until RETIRE. The unit and UVM ledgers model
queued, dispatched and committed ownership independently; they do not read the
DUT's internal reference counter. Expected negative tests corrupt the observed
lifecycle, not the ISA or an unspecified DUT implementation detail.

For OVERRIDE, `value` records the previous fast-region target and `next_pc` the
accepted backing target. This lets a monitor classify a target-changing override
against the independently observed eventual control outcome. An override that
changes history/context but retains its target is counted separately from a
beneficial or harmful target change.

An IRQ drain cancels decoded queued bytes while allowing already dispatched
instructions to finish. Its RECOVER record has `late=1`, meaning queue-only
recovery: a monitor clears queued references and preserves every backend owner.
The eventual IRQ injection is kind14 with id0 and a unique backend token. It has
no FTQ byte reference, but its COMMIT and RETIRE must still match that token.
A monitor must never create or decrement an FTQ slot zero for the interrupt.
FENCE kind15 follows the same full owner-recovery rules as kind10, preserving
already committed tokens until their registered observation.
