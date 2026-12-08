# CPU14 qualified-core interface

Sources: [`cpu14_qualified_core`](../rtl/cpu14_qualified_core.sv),
[`cpu14_predictive_fabric`](../rtl/cpu14_predictive_fabric.sv),
[`cpu14_reset_guard`](../rtl/cpu14_reset_guard.sv), and
[`cpu14_qualification_pkg`](../rtl/cpu14_qualification_pkg.sv).
This interface contract makes no additional verification or requirement-closure claim.

## Added control and observation ports

| Ports | Contract |
| --- | --- |
| `predictive_enable_i` | Enables reservations for eligible integer ALU operand routes. The existing `prediction_enable_i` controls frontend branch prediction separately. |
| `prediction_o[ENTRIES][3]`, `prediction_cancel_o[ENTRIES][3]` | Per-consumer, per-source reservation and cancellation events of type `prediction_event_t`. |
| `prediction_debug_o` | Reservation totals and current pending count. |
| `quiesce_i`, `warm_reset_i` | Request admission stop and drain; warm reset additionally requests local reinitialization after drain. |
| `external_coherent_idle_i` | Provider assertion that external coherent obligations are drained; keep asserted throughout local reset. |
| `admission_stop_o`, `dispatch_blocked_o` | Admission is disabled; a frontend dispatch offer is currently being held by that disable. |
| `dispatch_offer_o[WIDTH-1:0]` | Actual frontend offer mask before admission gating; observation does not accept an instruction. |
| `quiescent_o`, `warm_reset_done_o`, `core_reset_no` | Established idle pause, one-cycle warm-reset completion pulse, and actual active-low local reset respectively. |
| `occupied_o[7:0]`, `reset_debug_o` | Internal drain groups and cold-domain transport/reset observations. |
| `transport_recycle_request_o`, `transport_recycle_ack_i`, `transport_recycles_o` | Provider epoch-barrier handshake and completed-barrier count. |

Sample valid observation events at clock edges; they have no ready inputs.
Request/response channels require stable payloads while held. Placement, port
limits, and route latencies must remain stable between local resets.

## Operand promise, result, and cancellation

A reservation requires an accepted `OP_ALU` producer on integer execution port 0
or 1, a matching busy physical-register owner/generation/home, and an unchanged,
live consumer descriptor. Loads, multiply/divide, serial operations, and
unaccepted producers cannot create these promises. Remote reservations also
require directed-link capacity and the reservation epoch permitted by the fabric.

`prediction_event_t` contains `valid`, `port_id`, `result_cycle`, `reason`, and
`route`. The route identifies the consumer token, source index, namespace,
physical register, producer generation/home, destination cluster, and promised
capture `due_cycle`. Its initial value field is zero and supplies no operand.
Result is due next fabric cycle; capture adds the configured local/remote latency.

At `result_cycle`, the selected producer result must be valid, carry the promised
generation token, and be fault-free; register ownership must still match. Success
emits `launch_event_o` using the actual result value. Only the later
`arrival_event_o` captures it and makes the source ready. Result validation uses
the producer's valid result, independently of its completion-buffer handshake.
The reservation itself neither wakes the consumer nor clears register busy;
busy clearing remains tied to durable writeback.

Cancellation emits the original promise through `prediction_cancel_o` with
`PREDICT_KILLED` for lost consumer ownership/recovery, `PREDICT_OWNER` for changed
register ownership, `PREDICT_FAULT` for a matching faulted result, or
`PREDICT_MISSING` otherwise. An unfulfilled source can subsequently use ordinary
delivery. These cancellation events are separate from `cancel_event_o`, which
reports already-launched route cancellation.

## Quiesce and occupied groups

Admission stop gates both backend dispatch-valid and frontend dispatch-ready,
including interrupt offers.
A held IRQ or decoded offer sets `dispatch_blocked_o` without allocating backend
entries. Accepted instructions, memory requests,
and physical writes continue draining. Completion and commit must remain able
to progress; permanent downstream backpressure can prevent quiescence.

| `occupied_o` bit | What keeps the group occupied |
| --- | --- |
| 0 | Backend nonempty. |
| 1 | Pending operand routes, captured consumer sources, or pending predictions. |
| 2 | Completion-buffer entries, accepted execution/fusion obligations, or live issue/result offers. |
| 3 | Accepted fetch obligations or fetch request/response offers. |
| 4 | Accepted translation obligations, translation offers, or translation queue entries. |
| 5 | Upper cache obligations, cache offers, memory result, or LSQ entries. |
| 6 | Lower cache/service obligations, lower offers, or occupied MSHRs. |
| 7 | Presented snoop. |

Ledgers count accepted requests and completed response handshakes. Dead cacheable
read waiters may cancel without an upper response; held responses take precedence
over cancellation. Stores and uncached requests cannot use that cancellation
path. Their lower/MSHR/physical obligations remain separately tracked.

## Cold and warm reset

`rst_ni` is the cold reset and requires the external transport/provider reset
domain to reset with it. `warm_reset_i` leaves the guard alive, stops admission,
and waits for all occupied groups, the guard's accepted transfer, held physical
request, presented response, and external coherent work to drain. The guard
requires two consecutive idle edges before entering the reset sequence. It
asserts `core_reset_no` low for two edges, then pulses `warm_reset_done_o`.

Warm reset reinitializes the local frontend, backend, architectural registers,
CSR/service state, caches, and local counters; execution restarts at `RESET_PC`.
The provider's coherent memory state survives. `reservation_clear_o` also
asserts through service reset. Guard tags and cumulative guard counters survive.
A held warm request does not repeatedly reset. Holding quiesce keeps the core
paused after reset; releasing both requests allows admission to resume.

## Transport tags and provider recycling

The guard accepts one external transfer at a time, substitutes a monotonically
allocated 16-bit external tag, and restores the saved core-local ID on a matching
response. Unmatched responses are consumed and counted as stale, including under
core response backpressure. Warm reset does not reuse external tags.

At 65,536 allocated tags, admission fails closed. Recycling has four phases:

1. The guard raises `transport_recycle_request_o` when exhausted, transport-idle,
   with no presented response and external coherent idle. A held core request
   or occupied backend is allowed.
2. The provider raises `transport_recycle_ack_i` only during that request,
   guaranteeing that no old-epoch response, including any delayed duplicate,
   can ever recur. Local idleness alone does not establish this guarantee.
3. The guard resets only its tag allocator, increments `transport_recycles_o`,
   and lowers request. Traffic remains blocked while acknowledgement stays high.
4. The provider lowers acknowledgement; the guard releases the barrier hold.

An old response before acknowledgement can temporarily remove request eligibility.
An unsolicited acknowledgement is an assertion failure. Without acknowledgement,
exhaustion remains closed. After tag reuse, stale-response isolation depends on
the provider's epoch guarantee.

## Observation counters

`prediction_debug_o` reports `reserved`, `fulfilled`, `cancelled`, and `pending`,
with `reserved = fulfilled + cancelled + pending`. These reset locally.
`reset_debug_o` reports `outstanding`, `exhausted`, `accepted`, `completed`,
`stale`, `warm_resets`, and `allocated_tags`. The accepted/completed difference
equals the single outstanding bit. `allocated_tags` is the current epoch's
17-bit allocation count; the cumulative transport/reset totals and
`transport_recycles_o` reset only on cold reset.
