# Concurrent transport guard: finite native campaign

The new core admits concurrent trigger, instruction-fetch and data-prefetch
obligations. Its cold-domain guard therefore retains multiple local/external
identity mappings across warm reset and accepts out-of-order responses. The
focused component campaign qualifies that changed transport boundary separately
from the architectural programs.

`cpu15_runahead_guard_tb` instantiates the actual production guard at two and six
slots, each with an eight-tag finite provider epoch, and runs seeds 1 and 42.
An independent ledger indexes accepted ownership by external identity rather
than copying the production implementation's slot array. Before each clock it
checks admission against capacity and remaining identities, complete outgoing
payload/tag substitution, exact returned local ownership and response payload,
stale response drainage, accepted/completed conservation and live occupancy.

The response provider in this component fixture is synthetic. These handshakes
are transport-contract observations, not architectural memory transactions or
additional core performance measurements. The integrated campaign separately
uses the actual coherent memory service.

## Twenty-four checked behaviors

The native covergroup records only completion of the corresponding independent
checks. It covers delayed response; immediate response; an immediate response
held by consumer backpressure; full capacity; reverse-order returns; a new
request coincident with a different old return; stale drainage while the
consumer is blocked; duplicate rejection while the same local identity has
already been reused by a new external owner; held outgoing request; held response;
warm-reset drainage; reset blocked by owners; completed warm reset; quiesce and
resume; exhausted transport tags; explicit provider-epoch recycling; late
pre-reset response rejection; concurrent owners; seeded reordering/stall stress;
the occupied bitmap barrier; the coherent-idle barrier; held recycle
acknowledgement; the conservative full-capacity return bubble; and unsolicited
response rejection for a not-yet-allocated tag.

Each seed also executes 24 variable-depth request batches with independently
chosen response order and finite response stalls. Every accepted request must
return exactly once before a complete cold-domain restart. A cold restart is
used only after that ledger is empty; the test does not treat an uncoordinated
cold reset as permission to reuse outstanding external identities.

The explicit finite-tag case reaches the tag limit, checks that a held local
offer cannot allocate another external identity, performs the provider epoch
barrier, holds its acknowledgement, and admits the waiting request only after
the acknowledgement is released. The provider promise is that the barrier has
closed the earlier response epoch. This is a finite native case, not an
unbounded external-system lifetime proof.

## Exact negative

The `guard-immediate` mutation removes the actual production expression that
recognizes a matching response for a just-accepted external request. The
independent ledger expects immediate local-owner forwarding, so the mutant must
terminate at `CPU15_W3_GUARD_RESPONSE_OWNER`. A later timeout or internal RTL
invariant failure is insufficient. The run must have a nonzero native exit and
no positive completion; it earns no functional-coverage credit.

Both positive profiles declare 24 ordinary and one illegal native functional
bins. Every ordinary bin must be hit and the illegal bin must remain zero. The
full identities are bound in the campaign's coverage inventory.
