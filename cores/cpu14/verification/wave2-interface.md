# CPU14 wave-two observed interfaces

The complete port/type declarations are in `cpu14_scalable_core.sv`,
`cpu14_scalable_backend.sv`, `cpu14_scalable_pkg.sv`,
`cpu14_completion_pkg.sv` and `cpu14_memory_pkg.sv`.

| Interface | Accepted meaning |
|---|---|
| `allocation_o` + `allocation_cluster_o` | Accepted rename prefix, dynamic token and final execution/home placement |
| `issue_o` + `issue_ready_o` + `issue_cluster_o` | Held request accepted by its compatible unit with already captured source values |
| ordinary/memory/fused result + ready | Producer ingress into staged completion; no busy clear yet |
| `durable_result_o[2]` + `durable_accept_o[2]` | Owner-qualified durable ROB completion; faults/no-destination records also count |
| `write_event_o[2]` | Actual destination PRF write and atomic replica update, a subset of durable completions |
| `launch_event_o[ENTRIES][3]` | Granted PRF/bypass route with consumer, source identity, immutable value and promised capture cycle |
| `arrival_event_o[ENTRIES][3]` | Actual capture at that edge; integer-zero captures use `ROUTE_CONSTANT` and require no launch |
| `cancel_event_o[ENTRIES][3]` | A retained route's consumer was killed or replaced before capture |
| `wait_event_o[ENTRIES][3]` | Eligible source deferred by bank/remote capacity, or source still awaiting matching ready ownership |
| `agu_event_o` / `store_data_event_o` | Selected address-add / independent store-data capture edge, with token and producer identity |
| `translation_enqueue_o` / `translation_accept_o` | Distinct translation FIFO ingress / MMU-service acceptance edges |
| `cache_accept_o` | Actual LSQ-to-cache request acceptance; not a memory completion |
| `retire_o` + `retire_token_o` | In-order architectural records; independently compared with the interpreter and byte memory |

All valid events describe the upcoming rising edge. Fabric `cycle` is the
pre-edge `fabric_debug_o.cycles`; its counters reflect the event after the edge.
A route's `due_cycle` names its capture edge. Source readiness becomes observable
after that edge, and execution consumes the captured value through a subsequent
registered request. Reset discards speculative delivery/completion state jointly.

`completion_debug_o` distinguishes ingress, durable outputs and discarded owners.
`fabric_debug_o` separately counts PRF reads, bypass launches, local/remote
launches, arrivals/cancellations, zero captures, waits, physical writes and replica
writes. `memory_capacity_o` describes actual stage acceptances, occupied resources
and backpressure. Tests reconstruct these counts from public events instead of
trusting the implementation's totals.

Runtime mode, steering policy, port limits and route latency are changed under
reset only. `writeback_enable_i` and ordinary downstream ready inputs may vary
during execution. The contract does not permit withdrawing an accepted external
memory transaction merely because the speculative owner is killed.
