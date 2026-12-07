# CPU13 integration interface

`cpu13_core` retains the CPU12 memory request/response, interrupt, CSR, retirement, lifetime, memory-speculation, predictor and FTQ interfaces. Its default width is four original instructions. `cpu13_smp` connects two such harts to the inherited coherent fabric and retains the quiesce-before-reset requirement.

The added control inputs are `fusion_enable_i`, `opcache_enable_i` and `single_step_i`; the SMP wrapper has one control bit per hart. Feature switches are verification/experiment controls. Turning fusion off prevents new pair formation while already owned work drains. Turning the decoded cache off selects fresh decoding and rejects pending installation; current authorized-byte checks still apply.

| Observation | Meaning |
|---|---|
| `fusion_issue_o`, `fusion_issue_ready_o` | One actual accepted fused request, containing both unchanged original uops and both dynamic tokens |
| `fusion_result_o[2]`, `fusion_result_ready_o[1:0]` | Independently backpressured original completions at the backend arbiter |
| `fusion_debug_o` | Allocated/issued/dissolved pairs and live/stale completed members |
| `fused_operations_o` | Actual fused-unit accepted execution requests |
| `opcache_events_o[6]` | Valid-tagged lookup, consumption, capture, install/reject and invalidation observations |
| `opcache_debug_o` | Lookup/source/decoder activity, fill/invalidation counts, payload occupancy and code epoch |

All existing ordinary issue and result ports retain their original meanings. A fused pair is not represented by fake ordinary issue events, and the second member's internal producer edge is explicitly checked by the CPU13 observers. Retirement continues to expose original encoding, length, PC, order, privilege and architectural effects separately for each member.

`OPCACHE_SETS` and `OPCACHE_WAYS` are elaboration parameters on the core/frontend/cache. The supported cache range is 1–16 sets and 1–4 ways; partial merge and compaction are absent at every geometry. The measured default remains 4 sets by 2 ways.
