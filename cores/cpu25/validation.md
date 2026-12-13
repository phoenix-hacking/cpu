# CPU25 validation results

**All 12 scenarios and G001 passed for the independent CPU22-based profile.** The [measured record](verification/results.json) contains 2,808 distinct cells, including 1,794 inherited fabric cells, 481 G001 cells and 533 CPU25 scenario cells. The [auditor](verification/report.py) rejects 23 deliberately incomplete transcript samples. These are counts of the finite checks described here. They do not measure the fraction of all possible hardware behaviors explored.

## Processor and kernel runs

| Program | Harts | Fabric cycles | Retired | Local / remote grants | DRAM columns |
|---|---:|---:|---:|---:|---:|
| Fixed placement | 128 | 7,017 | 1,408 | 96 / 288 | 772 |
| Move page 0 to controller 3 | 128 | 29,842 | 1,408 | 96 / 288 | 1,796 |
| Linux leader 0 | 8 | 335,875 | 26,622 | 1,849 / 2,133 | 2,562 |
| Linux leader 7 | 8 | 338,125 | 26,634 | 1,153 / 2,820 | 2,582 |

The [processor test](tb/cpu25_system_tb.sv) checks the [ticket program](tb/scale.S) at retirement, including the 0 through 127 AMO permutation, private store, fence, reload and park. In the moving-page run, 256 grants used the old mapping and 128 used the new mapping. The manager reported one move and generation 1. The difference of 22,825 cycles includes quiescence, recall, copy, invalidation and restart.

The [ordering test](tb/cpu25_litmus_tb.sv) retired 466 instructions in 2,549 cycles with 47 AMOs, 33 SC retries, 124 remote grants and eight successful message transfers. It checks word and doubleword tickets, reservation consumption, fenced store buffering and release/acquire visibility. This samples a specific schedule.

The instrumented Linux 6.12.60 image reached `start_kernel` on hart 0 at cycle 67,104 and on hart 7 at cycle 68,597 in separate runs. Each other hart reached `smp_callin`. The [probes](kernel/cpu22_probe.c) check topology and distances, vector arithmetic, the atomic barrier and 24 local, next-node and interleaved store/readback pairs per boot. The runs observed 1,536 and 1,526 page walks. The stop point is early kernel execution. Normal scheduling, automatic NUMA balancing, user space and 128-hart Linux are outside this test.

## Replay and measured traffic

Each [link profile](tb/cpu25_link_tb.sv) delivers 512 payloads. Clean runs keep the receiver ready. Stalled runs withhold readiness every seventh test tick during injection. Loss runs add a dropped launch when the pre-launch frame counter is 12 modulo 37. Latencies are admission to downstream acceptance in simulated fabric clocks. Logical bit counts include all transmitted frame and ACK bits, including retransmissions, and exclude idle slots and lane padding.

| Payload / width | Flight / slots | Schedule | Cycles | Useful bits / cycle | Wire bits | Replays | p95 / p99 |
|---|---|---|---:|---:|---:|---:|---:|
| 64 / 128 | 3 / 4 | Clean | 1,030 | 31.81 | 98,304 | 0 | 5 / 5 |
| 64 / 128 | 3 / 4 | Stalled | 1,030 | 31.81 | 98,304 | 0 | 6 / 6 |
| 64 / 128 | 3 / 4 | Loss | 1,462 | 22.41 | 107,008 | 64 | 32 / 33 |
| 192 / 64 | 5 / 8 | Clean | 2,567 | 38.30 | 163,840 | 0 | 35 / 35 |
| 192 / 64 | 5 / 8 | Stalled | 2,567 | 38.30 | 163,840 | 0 | 36 / 36 |
| 192 / 64 | 5 / 8 | Loss | 3,719 | 26.43 | 201,592 | 143 | 99 / 100 |
| 64 / 256 | 1 / 2 | Clean | 1,025 | 31.97 | 98,304 | 0 | 3 / 3 |
| 64 / 256 | 1 / 2 | Stalled | 1,637 | 20.02 | 111,088 | 94 | 17 / 17 |
| 64 / 256 | 1 / 2 | Loss | 1,785 | 18.36 | 114,352 | 118 | 17 / 29 |

The two-slot channel incurred 94 retries with zero injected loss. When the receiver holds a word and cannot accept the next number, the sender eventually retries it. Link retries alone therefore overestimate wire faults. The clean 128-bit configuration occupied 1,024 of 1,030 forward slots. With losses it occupied 1,152 of 1,462. If a technology estimate assigns a cost of `e` pJ per logical transmitted bit, the clean and lossy runs cost `3e` and `3.265625e` pJ per delivered payload bit before idle power, padding and clock costs. No measured PHY energy is assumed.

The [pressure sweep](tb/cpu25_pressure_tb.sv) filled the two-entry replay window on each of six channels at flight latency 9. Each setting completed 416 grants, 160 dirty returns and 658,080 transmitted bits. Holding architectural replies while filling writeback traffic exercised the reservation policy. The two tiers took 4,828 and 4,834 cycles for 48 serial reads with the additional delay disabled. With the capacity delay enabled they took 4,835 and 5,049 cycles. These are end-to-end times including asynchronous crossings and the DRAM scheduler.

## Coherence and page placement

Five [fabric runs](tb/cpu25_tb.sv) at seed 25 completed 51,598 transactions and 110 migrations. A separate byte and reservation model observes directory installation, tracks private acknowledgement debt, verifies every completion and checks copied data. The [scenarios](tb/scenarios.svh) include all 64 combinations of requester, home and dirty owner with three masks, nine AMO functions, stale acknowledgements, protection changes and all 16 source/destination node pairs.

| Tiles and routing | Requests | Probes | Dirty returns | Peak directory slots | Remote lock p95 / p99 | Longest request |
|---|---:|---:|---:|---:|---:|---:|
| 8 direct | 8,886 | 8,369 | 2,996 | 32 | 165 / 172 | 272 |
| 8 hashed | 8,886 | 8,369 | 2,996 | 64 | 166 / 173 | 251 |
| 8 broadcast | 8,886 | 31,784 | 2,996 | 32 | 194 / 213 | 290 |
| 64 direct | 12,470 | 11,177 | 5,684 | 32 | 928 / 1,253 | 1,262 |
| 64 hashed | 12,470 | 11,177 | 5,684 | 64 | 929 / 1,252 | 1,269 |

At 64 tiles with hashed homes, the 128-operation bandwidth workload took 7,558 cycles on a single domain and 2,898 striped across four. Eager migration of the stable client's page raised controller-local reads from 0 to 128 while increasing total time from 2,335 to 20,462 cycles. Eager migration in the changing-client case moved the page four times. Fixed, eager and conservative placement took 2,330, 87,503 and 2,335 cycles. These short phases favor avoiding the copy. The serial-read comparison and placement experiments measure different access patterns.

## Requirement evidence

| Requirement | Executed checks |
|---|---|
| V001 | [Frame checker](tb/cpu25_link_tb.sv) flips every bit of 136- and 264-bit frames. It checks malformed lengths with recomputed CRCs, all 56 ACK bit positions against independent division and one undetected generator-multiple difference for each payload size. |
| V002 | [Atomic cases](tb/package.svh) cross lost or held-and-reordered ACKs with one to three retries, ADD or SWAP and ready or stalled architectural response. All 24 cases require one effect, the old value and a correct independent readback. |
| V003 | Three window configurations at depth 2, 4 and 8 reach full occupancy, retain a frame past three low-index wraps and deliver held ACKs after newer cumulative ACKs. Full 32-bit sequence exhaustion is a design guard, separate from the exercised low-index wrap. |
| V004 | Ordered streams drop the first one, two or three attempts, discard future packets behind a gap and reject stale ACKs. The six-class tests exercise independent streams. There is no programmable ACK coalescer. |
| V005 | Permanent corruption, disappearance, lost ACKs, lost state and held reset must contain failures. Four integrated injections stopped after 81, 64, 1 and 4,096 fabric cycles respectively, followed by 48 observation cycles each. The dirty owner remained recorded and the partially copied page stayed unpublished. |
| V006 | [Reset cases](tb/cpu25_recovery_tb.sv) cross TX, RX and simultaneous reset with accepted or unaccepted data, retained or lost state and an initial or repeated reset during training. The link suite also reinjects prior-epoch frames and ACKs. |
| V007 | One corrupted message per path, full replay windows, dirty writebacks, blocked architectural replies and the eight-hart ordering program check end-to-end progress. |
| V008 | Sideband reads check blocked data, retraining, epoch 255, refusal to wrap and the 1,024-edge outage deadline. The terminal flag is sticky and needs no ready signal. |
| V009 | [FIFO campaign](tb/cpu25_cdc_tb.sv) checks 1,024 words per case at four clock ratios, two release orders, pointer wrap and stopped/resumed clocks. Structural and bounded checks are described below. |
| V010 | [Package](tb/package.svh) and [device](tb/cpu25_device_tb.sv) runs move pages in both directions. They check a blocked DMA completion, retained dirty data, revocation, stale and wrong-context denials, address and write permissions, CPU visibility after DMA, and five interrupts for successful commands. |
| V011 | The nine link measurements above reconcile frame and ACK bits, busy clocks, useful traffic, retries and latency. Pressure and placement sweeps cover controller and coherent traffic. |
| V012 | [Compiled mutations](verification/mutations.py) permit a duplicate, release an unacknowledged entry, omit the epoch check or delay containment. The expected runtime failures are `EXACT_ID`, `REPLAY_CONSERVATION`, `EXACT_ID` and `TERMINAL`. A compile error cannot count as detection. |
| G001 | CPU22 archive audit, standalone processor and VM regressions, UVM, ordering and scale programs, both early kernel runs, proof controls and source-bound coverage. CPU23 and CPU24 are deferred under the parallel build agreement. |

## Additional checks and limits

The [UVM environment](verification/uvm/cpu25_uvm_top.sv) uses a virtual sequence, passive observation, an analysis port and a response scoreboard. All 64 source-domain × home × sibling × read/AMO bins have 16 samples each. The result was 1,024 transactions, zero errors and zero fatals. The two UVM warnings were `NO_DPI_USED` and `NO_VISIT_CHECK`. Link fault scheduling, device and migration checks use separate self-checking SystemVerilog benches. The inherited processor test ran 21 workload pairs on each of two seeds. Each of three translation seeds produced 540 queries, 506 completions and 34 cancellations.

The [transport proof](verification/formal/link.sv) uses the actual RTL with two slots, a two-bit payload, symbolic data, stalls, losses and warm resets. It checks ordering and conservation through 15 steps, with a separate duplicate-and-drain witness at step 16. The [FIFO proof](verification/formal/fifo.sv) checks two-bit words through 13 arbitrary edge steps and reaches five reads at step 16. The local owner-debt proof uses widths 4 and 16 through 13 steps. Broken full detection and early owner release each produce counterexamples. The [structural check](verification/formal/structure.py) checks two RAM paths, four Gray chains and two sideband chains and rejects a synchronizer bypass.

The integrated hardware build checks 560 bounded loops and elaborates the 64-tile system. A declaration was moved ahead of its first use for Slang portability during verification. The [comparison](verification/compare_link.py) checks byte-identical generated Verilator C++ and headers in 18 parameter profiles. This is scoped simulator evidence. These runs establish neither unbounded progress nor physical CDC/RDC, timing, power or protocol compliance. See the [contract](contract.md) for modeling limits and the [wave plan](wave-plan.md) for a fresh run.
