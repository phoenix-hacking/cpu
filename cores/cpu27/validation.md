# CPU27 measured results

The tests ran with Verilator 5.054, GCC 14.2.0, Accellera UVM 2020.3.2 and Pyosys 0.71.post40. The [kernel pins](kernel/pinned.json) include compiler and symbol records and the image digests. The Linux 6.12.60 binary inputs were reused by digest. The CPU27 simulations ran again. The [parent record](verification/lineage.json) pins CPU26 revision `271a848084ebb1c4dd24e8150fdf0e0be9fb3ed9`. Graduation rechecks the archived prerequisite chain.

## What ran

| Check | Observation |
|---|---|
| Integrated wide RV64 core | Two programs retired 271 instructions each. Their translated loads and dependent arithmetic matched. Both stopped at PC 1088, one on an illegal instruction and the other on a taken misaligned branch. Peak occupancy reached 512. Launch and retirement each reached eight. |
| UVM | 576 of 576 measured race cells. Both wakeup methods, three orderings, three operands, two latency classes and all 16 positions. Zero UVM errors and fatal reports. |
| Directed window | Two hart identities at depths 16, 192 and 256 per bank. Per run, 80 event combinations, 36 prefix boundaries, eight service cases, 40 ownership cases, 24 vector cuts, 34 physical allocations across two generation rollovers and eight reset cases. The four larger runs add 12 bank cases each. |
| Mutation controls | 24 of 24 terminated at the intended monitor. Lost bypass, forgotten checkpoint, wrong wrap order and ignored generation each failed on both harts at all depths. |
| SMT and ablations | 60 campaigns, 46,080 retirements checked against a sequential operand and state model. The two large profiles filled both quotas on all six workloads. |
| Platform | 84 paired profile workloads and 1,620 translation queries across three seeds. Live handoff, shootdown, protected scratchpad, directory poison and cold restart passed. |
| Manycore | 64 tiles, 128 harts, 1,408 retirements and 384 memory grants per run. Baseline took 3,011 cycles. Live page movement with one corrected directory error took 9,504 cycles, with 256 grants before the move and 128 after. |
| Hardware view | The 64-tile system elaborated under the synthesis define. The bounded-loop check counted 626 loops. |

## Eight-hart early Linux probes

| Mode | Leader | Cycles | Retirements |
|---|---:|---:|---:|
| Host | 7 | 269,395 | 26,616 |
| Guest with driver | 7 | 277,381 | 26,474 |
| Host launches guest | 0 | 328,905 | 28,167 |
| Host launches guest with directory and scratchpad correction | 0 | 328,905 | 28,167 |

Every run reached all 24 placement checks. The paired runs reached the host at cycle 39,309, launched the guest at 40,230 and reached its kernel at 83,405. The guest driver revoked an active mapping, rejected a stale interrupt and verified a fresh matrix result. CPU27's small active selector participates in the platform issue path. The wide core's evidence comes from its integrated ROM test and decoded sweeps.

## Fixed-workload experiment

Cycles for 768 useful retirements per cell. Divide 768 by the cell to obtain aggregate retired instructions per cycle. These measurements come from the decoded two-bank harness with deterministic execution latencies and one shared read channel.

| Configuration | Compute | Branch | Memory | Vector fragment | Mixed SMT | Chain |
|---|---:|---:|---:|---:|---:|---:|
| 0. Baseline | 190 | 150 | 534 | 765 | 577 | 771 |
| 1. ROB only | 190 | 150 | 534 | 765 | 577 | 771 |
| 2. Active IQ only | 175 | 147 | 534 | 765 | 570 | 771 |
| 3. PRF only | 174 | 148 | 534 | 765 | 566 | 771 |
| 4. Flat selection | 175 | 147 | 534 | 765 | 570 | 771 |
| 5. Broadcast wakeup | 190 | 150 | 534 | 765 | 577 | 771 |
| 6. Early release | 174 | 149 | 534 | 765 | 590 | 771 |
| 7. Age-only promotion | 184 | 155 | 534 | 765 | 576 | 771 |
| 8. Combined 512 | 159 | 139 | 534 | 765 | 574 | 771 |
| 9. Combined 384 | 160 | 147 | 534 | 765 | 575 | 771 |

Baseline per hart uses 192 ROB positions, 12 active positions, 64 physical slots, indexed readiness and conservative release. Individual increases use 256, 32 and 200 respectively. Combined profiles enable early release and use 32 active positions and 264 or 200 physical slots per hart.

ROB growth alone had no effect here. Compute improved from 4.04 to 4.83 retired instructions per cycle in the combined 512 configuration. Early release alone slowed mixed SMT from 577 to 590 cycles. Dependencies and the load response model dominated three workloads. The [observations](verification/observations.json) also contain occupancy integrals, promotion counts, ready-but-idle cycles, per-hart pressure, dispatch-to-launch delay and dependent issue distance. The branch stream tests checkpoint pressure, without a modeled predictor. The injected load delay is deterministic. Predictor and cache MPKI cannot be inferred from these streams.

The [SAT run](verification/prove.py) checked the eight-position selector in 16 head and priority partitions. Mapping that isolated selector to generic four-input LUTs produced 1,026 LUTs and a longest combinational path of 53 LUTs. This is a warning about rank and routing cost. The generic mapping gives no placed timing or full-window area. Equal-power and equal-area performance remain unmeasured.
