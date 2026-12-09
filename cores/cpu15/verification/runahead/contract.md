# CPU15 runahead component foundation

These four synthesizable components implement checkpoint control, dependency
poison, temporary byte communication, and reserved admission capacity. They are
new CPU15-local sources. They do not instantiate the CPU14 core, its ROB or LSQ,
the coherent memory system, privilege machinery, or architectural retirement.
They contribute executable foundations toward V004–V007 and V011; none of those
full-core requirements is closed by this component campaign.

## Identity and reset boundary

Every owner is an opaque complete token. The caller must encode the applicable
domain, hart, epoch, transaction and destination generation and must not reuse a
complete token while an old response can recur. These modules compare all owner
bits. They do not implement a wrapping token allocator or establish whole-core
domain noninterference.

`rst_n` is asynchronous, active low, and is a **cold, transport-quiescent reset**.
All externally owned accepted requests must already be terminated or canceled by
the enclosing transport before asserting it. A delayed notification for a retired
token is rejected after reset; that rejection does not itself drain an external
memory transaction that was improperly abandoned by cold reset.

Architectural warm reset uses the controller's `warm_reset_i` and the credit
ledger's cancellation inputs. Accepted exploration obligations remain recorded
until their matching responses are consumed. The checkpoint is restored before
`warm_reset_done_o` acknowledges completion. The caller applies architectural
reset after this acknowledgement and after all **other** system drainage gates.
The acknowledgement covers this runahead cohort, not every CPU14 transport.
A pulse request is latched during an epoch; a request held high keeps normal
admission/architectural permission blocked, with acknowledgement high after the
return to NORMAL. Deassertion releases that hold. No free-running epoch counter
is silently reset or wrapped.

## Controller and real snapshot storage

`cpu15_runahead_controller` defaults to a 128-bit owner, 64-bit restart PC,
256-bit opaque committed-state image, and two exploration slots. One instance
owns one architectural recovery stream.

| State | Permitted action | Exit condition |
|---|---|---|
| NORMAL (0) | Admit an eligible head miss; normal permissions are otherwise available | Accepted entry → ENTRY |
| ENTRY (1) | Hold a checkpoint request; capture `committed_image_i` on its handshake; wait for a matching checkpoint acknowledgement | Matching acknowledgement → EXPLORE, or DRAIN if a stop was observed |
| EXPLORE (2) | Admit bounded exploration owners and accept pseudo-retirement events | Accepted trigger return, budget stop, cancel, or warm reset → DRAIN |
| DRAIN (3) | Accept existing responses; admit no new exploration or pseudo-retirement | No accepted exploration obligations remain → RESTORE |
| RESTORE (4) | Present the original owner, PC, and complete saved image, stable under backpressure | Accepted restoration → NORMAL |

Entry requires enable, ROB-head eligibility, a long-latency miss, restartability
and domain-policy eligibility. These are independently gated ports supplied by
the future core adapter. A matching trigger notification accepted on the entry
edge suppresses entry. A trigger notification is observed independently of the
normal load's authoritative data response: the adapter must continue delivering
that actual response to the normal memory/retirement path.

The controller holds normal architectural retirement/store **permission** low
from the entry edge through restoration. Those outputs are additional gates,
not complete architectural authorization. Pseudo-retirement has a separate
handshake and never becomes a normal permission. Real-core wiring to the actual
retirement and coherent visibility boundaries remains required.

Checkpoint request acceptance stores the full committed image in RTL registers.
The separately tagged acknowledgement controls whether exploration may begin.
A matching acknowledgement on the same edge as request acceptance is supported;
an acknowledgement before any accepted request, or with another owner, is
consumed as a rejected diagnostic. The caller keeps the committed image coherent
until its accepted capture. Subsequent changes to the live image cannot change
the saved restore payload.

Cancellation during ENTRY does not abandon a presented checkpoint request or its
accepted acknowledgement obligation. The controller completes that handshake,
drains, and restores. During RESTORE, cancellation/reset does not withdraw or
change the held restore image. The saved exit reason freezes upon reaching
RESTORE. Before then, reason priority is RESET (4), CANCEL (3), BUDGET (2),
TRIGGER (1), NONE (0). A reset arriving during RESTORE is still acknowledged after
the restore handshake even though the original exit reason remains unchanged.

An exploration issue handshake adds a complete owner to the controller ledger.
An accepted matching response removes it; stale responses and duplicates are
consumed but cannot remove another owner. A matching response on the same edge
as a new admission is supported and leaves no outstanding entry. Allocation does
not bypass an already occupied slot freed by a different same-edge response.
`response_allow_i` supplies finite consumer backpressure to all three notification
channels. Trigger completion and every stop block new exploration and pseudo-
retirement on that same accepted edge.

Budget/cancel exit may restore before the original trigger returns. A later
trigger notification outside the retired cohort is rejected by this observer;
the enclosing normal load path must still service its real response. Checkpoint
restoration by itself does not fabricate a completed head load.

## Dependency poison map

`cpu15_runahead_poison_map` stores values, complete owners and poison for a
power-of-two register population of at least two. `INDEX_W` must equal
`$clog2(REGS)`. It implements actual ADD (0), XOR (1), equality/branch (2), and
address ADD (3) operations; these are component operations, not an RV64 decoder.

Allocation seeds a register from a known snapshot value or an unavailable value.
An operation unions invalidity from each used source: missing register,
different full owner, poisoned value, or concurrent source reallocation. The
optional forced-poison input adds invalidity. Source 1 can instead be an immediate.
An accepted destination write records the result and its poison. A stale
destination is explicitly rejected; allocation wins a same-index collision.

Poisoned data is returned as zero together with asserted poison. That zero is
**not a valid value**. A poisoned branch produces no valid branch decision and a
poisoned address produces no request event. Known independent operands can still
issue valid exploratory addresses. The future rename/execute integration must
preserve these owner and poison qualifications on every consumer path.

## Temporary byte store

`cpu15_runahead_temp_store` is a direct-mapped temporary structure. It stores
full line address/context tags, individual byte-valid bits, individual poison
bits and byte data. It has no architectural memory-write interface.

All requested store bytes are processed in increasing byte-address order.
Unaligned requests can span lines. A changed full line tag or context evicts the
previous resident bytes at that index. A poisoned write overwrites the old known
byte with an unknown byte; it must never expose the overwritten known value.
An invalid/poisoned address, zero byte mask, or requested address overflow rejects
the entire store. Loads and stores on the same edge use read-before-write order.

Load results distinguish known forwarded bytes, matching poisoned bytes, and
missing temporary information. `load_complete_o` requires every requested byte
to be known. **A missing or evicted byte does not prove that old architectural
memory is a legal fallback.** The adapter must preserve store-alias/poison
obligations and either prove an independent memory read safe, poison the consumer,
or abandon that exploratory path. This component supplies no memory disambiguation
oracle. In particular, eviction is information loss, not permission to forget a
preceding exploratory store's semantic effect.

Changing context prevents a hit on an old context even without clearing the
array. Clear discards every temporary byte; it is expected at entry/restore as
appropriate to the enclosing epoch. WORDS/BYTES are powers of two. The component
supports WORDS=1; the positive campaign uses at least two so a two-line request
can remain resident without self-eviction.

## Reserved admission ledger

`cpu15_runahead_credits` allocates one dedicated trigger slot, one dedicated demand
slot, and EXP_SLOTS exploration slots. Exploration cannot borrow the two reserved
slots. At most one admission is accepted per edge. An available critical class
outranks exploration. Simultaneously eligible trigger/demand offers alternate,
so a continuously eligible critical offer is served within two arbitration
opportunities, including at maximum exploration occupancy.

A grant transfers an owner obligation to an external memory adapter; it is not a
held AXI/cache request. The adapter must have the real queue/MSHR resources to
accept each granted admission and eventually service it. Addresses, permissions,
coherence, bus stability and real-cache allocation remain integration work.

The ledger retains canceled requests until their full-owner response arrives.
Cancellation marks responses killed, including a same-edge cancellation/response.
Cancellation never prematurely frees capacity. Stale/duplicate notifications
cannot release another credit. Zero-latency admission/completion is supported for
all three classes. Critical progress follows only under explicit fairness: the
memory adapter eventually returns every accepted request, and response consumer
backpressure is finite. No end-to-end bounded-memory theorem is claimed here.

## Qualification boundary

The adjacent testbench observes public handshakes and values only. Its controller
uses an ordered accepted-owner queue, the poison model carries sets of unavailable
ancestors, the temporary-store model uses a byte-address dictionary, and the
credit model uses an owner/class obligation queue. None reads DUT internals.
Root-owned wave-two tooling records exact source bytes, native execution logs,
native counters and exact RTL mutation controls. Standalone simulation does not
replace the normative full CPU15 UVM/core, inherited workload, formal or CDC/RDC
obligations.
