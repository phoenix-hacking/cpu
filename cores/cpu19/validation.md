# CPU19 validation

The [ledger](verification/requirements.json) maps all 12 mandatory scenarios and G001 to two independent sets of measured cells. [Waves 1 and 2](verification/results.json) contribute 2,845 cells. [Wave 3](verification/graduation.json) adds 2,566. This total of 5,411 describes the declared interactions for this configuration. It does not estimate the probability of a hardware defect.

## Wave 1

The [traffic environment](tb/cpu19_tb.sv) independently predicts directions using row and column arithmetic. For every launch it checks the next expected router for that exact message and word, the selected VC, input ownership, word data and framing. For every ejection it checks the full header and data, tracks delivery counts and verifies that each word arrived. Held messages and error responses must remain stable. The low transport ID alone never identifies an operation.

| Scenario | Distinct cells | Required observation |
|---|---:|---|
| V001 | 2,048 | 16 sources × 16 destinations × 8 types. Check all turns of each deterministic route, self traffic, boundaries and all distances. |
| V002 | 240 | Four VCs × 10 combinations of packet length and stall position × six framing cases. Insert a packet on the next VC during the gap before the selected word. |
| V008 | 14 | Empty or full endpoint × seven invalid inputs. Each invalid offer is surrounded by valid traffic, with the error blocked for five cycles. |

The framing cases are the valid control, inverted first flag, inverted last flag, wrong index, wrong VC and an invalid destination or changed header identity. The seven admission errors are out-of-range destination, unknown type, class mismatch, wrong source, zero length, oversized length and nonzero padding.

[The UVM test](verification/uvm/cpu19_uvm_top.sv) adds 16 endpoint monitors, a sequence controlling independent sink stalls, analysis ports and a full-message subscriber. It requires exactly one hit in every source × destination × message cross. Verilator's native coverage database must agree on all 2,048 bins. The run completed 2,048 messages with zero UVM errors or fatals. Seeds 19 and 73 also run the exhaustive matrix with unstalled links and sinks.

At zero load the measured handshake latency equals two cycles plus packet length plus twice the Manhattan distance. The type mix uses one through four words equally often.

| Hops | Packets per seed | Mean cycles |
|---:|---:|---:|
| 0 | 128 | 4.5 |
| 1 | 384 | 6.5 |
| 2 | 544 | 8.5 |
| 3 | 512 | 10.5 |
| 4 | 320 | 12.5 |
| 5 | 128 | 14.5 |
| 6 | 32 | 16.5 |

## Wave 2

| Scenario | Distinct cells | Required observation |
|---|---:|---|
| V003 | 64 | Four directions × 16 reachable combinations of pre-edge credits and launch/refund actions. Check the full conservation equation on every cycle. |
| V004 | 64 | Four VCs × four lengths × stall or no stall × release to idle or same-edge handoff. Check lock state through every gap. |
| V005 | 75 | Five starting priorities × 1–5 contenders × short, long or alternating lengths. Require three turns per contender, a bound in accepted service slots and 630 same-edge handovers in total. |
| V006 | 320 | Twenty ordered pairs of distinct outputs × shared or split input queues × depths two and four × four lengths. Check every delivered word and the drain. |
| V010 | 16 | One or two low transport ID wraps × unchanged, changed source, changed domain or both × ordinary or delayed first delivery. Hold payload and address fixed. The coherence ID wraps every four operations. |
| V012 | 4 | One matched control and one designated first checker failure for each temporary source edit. |

Zero credits prohibit launch. Four usable credits leave nothing to refund. Intermediate balances support idle, launch, refund and simultaneous launch/refund. The test independently accounts for every forward pipeline slot from launch and advance history. Across all 48 directed links, seed 19 observed 22,154 simultaneous launches and refunds. Seed 73 observed 22,319. Both seeds filled a four-entry input queue.

[The blocking experiment](tb/cpu19_unit_tb.sv) holds one output closed for twelve cycles at node 5. With the free-destination packet queued behind the blocked packet on VC0, zero free words escaped early. With a separate grant VC, all 400 free words across the split cases passed before service resumed. Both configurations must subsequently drain in order. The experiment compares queue placement. It does not remove the unused hardware VCs.

### Synthetic load

For each seed the driver sweeps four patterns and four minimum inter-offer gaps of 64, 16, 4 and 1 cycle per source. A blocked offer stays asserted. Every run contains 96 messages from each of 16 sources. Forward, refund and ejection enables vary independently with a guaranteed service interval. Every run drains, with 1,536 complete messages and 30,720 payload bytes. Each seed delivers 24,576 messages and 61,440 flits across 16 runs.

The table shows seed 19 with a one-cycle gap. The busiest link column counts launched flits on one directed edge. Percentiles use acceptance-to-completion cycles, so they exclude time spent waiting for admission.

| Pattern | Drain-inclusive cycles | Payload bytes/cycle | Busiest link | P50 | P95 | P99 | Maximum |
|---|---:|---:|---:|---:|---:|---:|---:|
| Uniform | 457 | 67.22 | 280 | 26 | 76 | 108 | 159 |
| Hotspot at node 5 | 4,232 | 7.26 | 1,920 | 65 | 783 | 1,403 | 2,809 |
| Transpose | 966 | 31.80 | 720 | 29 | 120 | 195 | 238 |
| Next column with row wrap | 344 | 89.30 | 240 | 20 | 38 | 51 | 56 |

At the hotspot, reducing the gap from 16 cycles to one reduced elapsed time from 4,509 to 4,232 cycles, while peak accepted work rose from 138 to 165 messages. This is a useful saturation symptom. The reserved classes still share the final physical ejection port. The Wave 3 comparison below holds both the hardware and instruction count fixed.

### Executable system

The [machine-mode program](tb/cpu19_system_tb.sv) reads each five-bit hart ID, writes a unique value, polls the opposite tile using hart ID XOR 30, exchanges receipt flags and publishes a second value. Siblings use opposite halves of one line. A final AMOADD.D.AQRL at a single address returns each value from 0 through 31 exactly once. Every retirement checks order, PC, instruction, privilege and expected register or memory effects. The transport ledger compares all packet headers and payloads, independently of completion order.

| Seed | Harts | Retirements | Loads | Stores | Atomic adds | Delivered messages | Cycles |
|---|---:|---:|---:|---:|---:|---:|---:|
| 19 | 32 | 864 | 96 | 96 | 32 | 990 | 2,467 |
| 73 | 32 | 864 | 96 | 96 | 32 | 990 | 2,469 |

Both runs observed 224 grants, 159 probes, 127 dirty data returns and 256 acknowledgements including receipts. No live messages remained when all harts stopped. This run uses the [small platform](contract.md). The application retrain and the larger Linux profile have separate results below.

### Negative controls

The [fault runner](verification/faults.py) compiles each change in a temporary directory. A compiler failure, timeout or unrelated fatal cannot count as detection. Reproduce all four with `make rtl-mutation CPU=19`.

| Edit | First required fatal |
|---|---|
| Count a returned credit twice | `N19_CREDIT_RETURN` |
| Keep ownership past the last word | `N19_TAIL` |
| Send westbound traffic east | `N19_ROUTE` |
| Place a grant in the blocked request class | `N19_PROGRESS` |

## Wave 3

### V007 • Coherence under pressure

A [16-home test](verification/wave3/cpu19_pressure_tb.sv) gives every source 48 operations. Twelve target home 0, four target home 15 and alternating physical tags cause collisions. An independent model orders each operation at home acceptance, computes the preceding value and checks the eventual CPU response and identity. The driver also sends interrupt masks and exercises the PTE class. The kernel test below uses real page-table walks.

The coverage counter increments only on an admitted packet while a four-entry request FIFO is full, a home has a pending transaction and a real grant is stalled at ejection. The three conditions may be at different nodes. The two seeds filled all eight class bins.

| Seed | Joint cycles | Read | Write | Probe | Ack | Dirty | Grant | IRQ | Walk |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 19 | 20,388 | 35 | 85 | 161 | 242 | 93 | 170 | 710 | 35 |
| 73 | 20,339 | 36 | 84 | 161 | 240 | 93 | 169 | 692 | 34 |

Each run observed 453 victim probes, 458 dirty returns and 405 clean probe acknowledgements. The worst CPU response took 2,452 cycles under the specified periodic gating. The test fails at 8,192 cycles. Its [dependency analysis](contract.md) includes home admission, reserved responses and the shared reply register. A separate serial sequence checks all nine AMO functions across the doubleword and both word lanes, plus two successful and six failed SCs. Cases include a remote write, mismatched address and width, a repeated SC and explicit reservation loss.

### V009 • Retrain with traffic in flight

The [edge test](verification/wave3/cpu19_restart_tb.sv) performs 48 directed edges × four VCs × six phases × two readiness orders. The six phases capture the head, both body positions, tail, held completed message and queued credit returns. Holding refunds makes the first four phases owe one through four credits respectively. The last two owe four. This is a full-mesh drain with sender-last or receiver-last readiness.

For each of 2,304 rotations, the old packet completed once. The checker then offered its four saved fragments and four old release pulses during training and again with a new packet using the same low ID. Exactly 4,608 packets arrived. All 18,432 delayed fragments and 18,432 delayed releases were rejected. Every case ended with empty queues, no locks and restored credits. The test took 65,281 cycles.

Yosys SAT checked ten [controller assertions](verification/wave3/retrain_formal.sv) through step 12 and found the delayed-training witness at step 7. The proof allows arbitrary stalls. Two temporary RTL changes bypass the drain guard and the all-ready guard separately. Both must produce a counterexample while retaining a reachable witness. This bounded proof covers control sequencing. The simulations check payloads, quiescence and credit conservation. The design uses one synchronous clock.

### V011 • Fixed-work comparison

The [32-hart program](tb/cpu19_system_tb.sv) retires 384 instructions per run, including 128 AMOADD.D.AQRL operations. Only destination immediates and retirement opportunities change. A smaller gap allows the cores to offer more traffic. Each source completes eight increments. Every ticket must appear exactly once at the correct address. The checker compares accepted packets minus deliveries to the live ledger every cycle. It also calculates expected flit-hops from packet lengths and Manhattan distances and compares them with the sum of the 48 passive link counters.

| Destination | Gap | Cycles | AMOs per 1,000 cycles | Active links | Busiest link | Peak requests | Mean outstanding | P50 | P95 | P99 | Max |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Distributed | 256 | 2,841 | 45.1 | 48 | 3.4% | 8 | 1.96 | 43 | 60 | 71 | 71 |
| Distributed | 64 | 911 | 140.5 | 48 | 10.6% | 16 | 6.41 | 44 | 65 | 74 | 82 |
| Distributed | 1 | 581 | 220.3 | 48 | 16.7% | 16 | 10.39 | 45 | 67 | 79 | 85 |
| Home 0 | 1,536 | 16,885 | 7.6 | 30 | 3.4% | 14 | 3.52 | 349 | 1,115 | 1,131 | 1,182 |
| Home 0 | 512 | 9,241 | 13.9 | 30 | 6.2% | 15 | 6.83 | 346 | 1,380 | 1,698 | 1,782 |
| Home 0 | 1 | 6,898 | 18.6 | 30 | 8.3% | 16 | 10.45 | 414 | 1,676 | 2,047 | 2,474 |
| Transpose | 256 | 2,841 | 45.1 | 24 | 8.9% | 9 | 1.98 | 42 | 82 | 84 | 84 |
| Transpose | 64 | 1,039 | 123.2 | 24 | 24.3% | 15 | 5.57 | 44 | 83 | 95 | 95 |
| Transpose | 1 | 778 | 164.5 | 24 | 32.4% | 16 | 7.28 | 42 | 80 | 83 | 89 |
| Adjacent | 256 | 2,841 | 45.1 | 16 | 3.0% | 5 | 1.33 | 31 | 33 | 33 | 33 |
| Adjacent | 64 | 793 | 161.4 | 16 | 10.6% | 13 | 4.88 | 31 | 34 | 36 | 38 |
| Adjacent | 1 | 401 | 319.2 | 16 | 20.9% | 16 | 9.41 | 31 | 33 | 33 | 33 |

Latency is measured in cycles from request injection through grant acceptance. Busiest link utilization is launches divided by elapsed cycles including drain. The raw record includes the four direction counts, completed operations and maximum latency for every source. Uniform synthetic traffic and the distributed program each exercise all 48 directed links. The other placements use smaller XY route sets.

At gap 1, moving the same 128 operations from distributed homes to one home increased elapsed cycles by 11.9×. The hotspot recorded 23,522 full request FIFO observations across inputs and cycles, even though its busiest physical link was active for only 8.3% of the run. A single home serializes dirty handoffs and waits for a receipt before accepting the next job. More physical bandwidth alone would leave that bottleneck in place.

Seed 73 adds a live application retrain at cycle 120. The 32 harts completed all 128 increments in 611 cycles across two epochs. The monitor saw no live packet at rotation and exactly one restart. A detached CPU19 build reproduced every measured counter in the edge test and this 32-hart application retrain.

### G001 • Workloads and early Linux

The [local SMT workload test](verification/wave3/cpu19_inherited_tb.sv) pairs seven scalar and vector kernels across lengths 1, 8 and 19, with different programs on sibling harts. Seeds 19 and 73 produce 84 checked hart workloads. This test isolates the processor and provider interface. The coherent program and kernel campaigns use the complete network.

The [Linux builder](verification/kernel/build.sh) verifies the source digest for Linux 6.12.60, sets 32 CPUs and spinwait SMP, builds the linked Image and generates a 16-core device tree. A [simulation loader](verification/kernel/image.py) zeroes RAM including BSS before release. The [test patch](verification/kernel/install.py) skips Linux's redundant flat-image BSS loop and calls an [early supervisor probe](verification/kernel/cpu19_probe.c) inside `start_kernel` and `smp_callin`. The probe publishes secondary stacks and tasks. Each hart enables vector state, loads four 32-bit elements, adds its hart ID, stores results and increments the arrival counter. The leader checks all 128 elements before releasing the group to WFI.

| Leader | Primary entry cycle | Last secondary entry | Drain cycle | Retirements | Grants | Dirty returns | Walks | Packets |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | 83,053 | 156,253 | 266,502 | 133,781 | 54,411 | 871 | 11,986 | 169,985 |
| 31 | 71,845 | 101,256 | 221,660 | 102,558 | 42,325 | 871 | 9,982 | 133,123 |

The [retirement checker](verification/kernel/cpu19_kernel_tb.sv) requires the 16-instruction machine stub, supervisor handoff, exactly one expected Sv39 relocation fault per hart, linked entry PCs, unique lottery and barrier tickets, vector retirement, success markers and complete drain. Each run stops before scheduling and user space. This is an instrumented early Linux test. It does not qualify a stock kernel, traps during vector context switching, a root file system or device drivers.

## Verification boundaries

Run `make report CPU=19` to rebuild both sets of interactions, recheck the graph and source hashes, and reject 23 damaged prior records plus 18 damaged Wave 3 records. The [local Makefile](Makefile) supports the same evidence checks with `make check`. The [lesson](README.md) describes fresh runs. Fresh outputs stay in `obj_dir` until explicitly bound.

`make hardware-check CPU=19` passed synthesis-view mesh lint, separate home and processor lint, bounded-loop checks and hierarchical system elaboration. The system lists 76 RTL files and 502 statically bounded loops. No physical timing, area, power, general deadlock freedom or exhaustive ISA verification claim follows from these checks.
