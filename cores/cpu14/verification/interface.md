# CPU14 wave-one interfaces

The authoritative declarations are the CPU14 RTL modules. The central core and the standalone operand-delivery components are separate test targets in wave one; the components are not connected inside `cpu14_core`. All handshakes described below are sampled on the active clock edge. Reset is active low.

## Central core

`cpu14_core` retains the CPU13 public port types and controls. Its default configuration is `WIDTH=6`, `ENTRIES=16`, `INTEGER_REGS=48`, `FP_REGS=48`, `CACHE_LINES=8`, `MSHRS=4`, `FTQ_ENTRIES=8`, `IC_WORDS=16`, `FETCH_SLOTS=4`, `BACKING_LATENCY=2`, `OPCACHE_SETS=4` and `OPCACHE_WAYS=2`. `WIDTH=4` is also supported. Default reset PC is `0x80000000` and hart ID is zero.

| Interface | Payload / dimension | Meaning |
| --- | --- | --- |
| `req_valid_o`, `req_ready_i`, `req_o` | `cpu05_pkg::mem_req_t` | Lower-memory request acceptance |
| `rsp_valid_i`, `rsp_ready_o`, `rsp_i` | `cpu05_pkg::mem_rsp_t` | Lower-memory response acceptance |
| `retire_o`, `retire_token_o` | `cpu05_pkg::retire_t[WIDTH]`, 64-bit tokens | Ordered architectural retirement records |
| `allocation_o` | `cpu08_pkg::allocation_t[WIDTH]` | Actual accepted dispatch owners |
| `live_o` | `cpu11_pkg::live_t[ENTRIES]` | ROB lifetime observation consumed by inherited memory machinery |
| `issue_o`, `issue_ready_o` | Five `cpu08_pkg::issue_t` requests and ready bits | Two ALUs, MDU, FP and serial service; independent of `WIDTH` |
| `result_o`, `result_ready_o` | Five `cpu08_pkg::result_t` records and ready bits | Ordinary unit completion observations |
| `memory_result_o`, `memory_result_ready_o` | `cpu08_pkg::result_t` | Inherited memory completion path |
| `fusion_issue_o`, `fusion_issue_ready_o` | `cpu13_fusion_pkg::fusion_request_t` | One fused execution request with two original owners |
| `fusion_result_o`, `fusion_result_ready_o` | Two `cpu08_pkg::result_t` records | Independently accepted original completions |
| `recover_valid_o`, `recover_pc_o`, `recover_token_o`, `recover_inclusive_o` | Valid, PC, 64-bit token, cutoff mode | Recovery boundary; service redirection takes priority |
| `front_event_o` | `cpu12_pkg::front_event_t[32]` | Existing frontend events with lane masks large enough for six lanes |
| `opcache_events_o` | Existing CPU13 event array | Decoded-operation-cache observations |

Inputs `fusion_enable_i`, `opcache_enable_i`, `single_step_i`, `prediction_enable_i`, `gshare_i`, `commit_ready_i` and `memory_policy_i` retain their earlier-stage meanings. Interrupt/time, snoop, CSR/halt, reservation-clear and memory-event ports are retained. A live result producer must retain its record when its acceptance bit is low; the core's common result path accepts at most one result per cycle across ordinary, memory and fused sources.

`cpu14_backend` exposes `dispatch_valid_i[WIDTH]`, `dispatch_i[WIDTH]` and `dispatch_ready_o[WIDTH]`. A lane transfers only when both valid and ready are asserted; accepted lanes form an ordered prefix. Its legal width range is one through six, with `WIDTH <= ENTRIES <= 32` and 33–256 physical registers per namespace. The core and frontend require width four or six. The frontend FIFO holds sixteen operations and its aligner/cache producer remains four wide. `cpu14_predictor` accepts up to six retirement-training lanes.

The inherited `quad_dispatch` debug field and `dispatch_pairs_o` count exactly four-lane dispatches. A six-lane test must count the actual allocation/retirement valid vectors instead of reinterpreting these legacy fields.

## Shared standalone operand types

`cpu14_operand_pkg` defines three sources per collector request, 8-bit physical indices, 64-bit instruction tokens and 64-bit generations. These leaf payloads contain no integer/FP namespace bit. Integration must use separate namespace instances or an explicit namespace mapping before connecting a shared PRF fabric.

| Type | Essential fields |
| --- | --- |
| `collector_request_t` | Consumer `token`; three sources with `used`, `kind`, `physical`, `generation`, `value` |
| `bank_request_t` | `valid`, `consumer_token`, `physical`, `generation` |
| `bank_response_t` | Request identity plus `value` |
| `operand_bypass_t` | `valid`, `physical`, `generation`, `value` |
| `operand_packet_t` | Consumer `token`, `valid`, source `used`/`captured`, retained physical/generation/value arrays |
| `writeback_owner_t` | Current `valid`, `token`, `generation` for one physical destination |
| `writeback_result_t` | `valid`, `token`, `physical`, `generation`, `value` |

## Bank arbiter and collector

`cpu14_bank_arbiter` defaults to 18 requester slots, four banks and one read port per bank. `request_i` selects pending slots, `bank_i` names each slot's bank, `grant_o` selects this cycle's physical read opportunities and `grants_o` reports each bank's grant count. Bank indices must be in range while requests are asserted. The module performs arbitration, not storage or read-response delivery.

`cpu14_operand_collector` defaults to six consumers, four banks, one read port per bank and two bypass ports. Its bank mapping is `physical % BANKS`.

| Interface | Contract |
| --- | --- |
| `allocate_valid_i`, `allocate_ready_o`, `allocate_i` | Allocate an empty consumer slot with a nonzero owner token; no same-edge free/refill |
| `kill_i`, `kill_token_i` | Cancel only a slot whose retained owner token matches; `flush_i` cancels every slot |
| `read_o`, `read_grant_o` | Pending PRF requests and this edge's bank allocation, indexed by consumer and source |
| `response_i` | Sampled only for a current grant; token/index/generation must match the retained source |
| `bypass_i` | Matching index/generation supplies PRF or bypass-only sources without a bank read |
| `operand_o`, `consume_ready_i` | Transfer one complete retained operand packet per consumer slot |
| `occupied_o`, `captured_o` | Slot and partial-source state observations |
| Counters | Granted reads, ungranted pending-source cycles, bypass captures, rejected response identities |

Unused, zero and immediate sources do not consume read grants. Allocation does not capture a transient bypass on that same edge; matching data must be offered after the slot is allocated. A response with no current grant is ignored. Completed packets become visible from registered captured state, so this interface makes no same-cycle allocate-to-execute or read-to-execute promise.

## Staged writeback queue

`cpu14_writeback_queue` defaults to six producers, two write ports, three entries per write-port FIFO and 64 physical ownership entries. A one-write-port configuration is supported. Queues are assigned at ingress; a blocked write lane does not borrow another lane's output port.

| Interface | Contract |
| --- | --- |
| `result_i`, `result_ready_o` | Producer transfers a result into a queue, or drains an obsolete response; retain a live unaccepted result |
| `owner_i[REGISTERS]` | Externally supplied current destination token/generation ownership |
| `write_o`, `write_ready_i` | Retained output record and durable destination acceptance |
| `durable_write_o`, `busy_clear_o` | Assert only for a live output handshake; integration couples both to real PRF/busy-state updates |
| `recover_i`, `recover_token_i`, `inclusive_i` | Remove younger owners; inclusive recovery also removes the cutoff owner |
| `flush_i` | Suppress and discard every owner |
| `occupancy_o` | Registered per-output-lane queued entry count |
| `enqueued_o`, `written_o`, `discarded_o` | Separate accepted queue, durable output and obsolete/duplicate discard events |

The queue rechecks ownership before offering an output. An owner killed or replaced during backpressure is suppressed instead of writing its value. Reset clears queue ownership and counters. The PRF, namespace selection, physical-bank routing, busy map, execution scheduler and core recovery integration remain outside this module in wave one.
