# CPU19 validation for Waves 1 and 2

The [ledger](verification/requirements.json) maps nine checked scenarios to 2,845 distinct cells in the [cumulative record](verification/results.json). V007, V009, V011 and G001 remain open. A cell is a particular checked interaction in this finite configuration. Repeating a cell at another seed increases its hit count.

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

At the hotspot, reducing the gap from 16 cycles to one reduced elapsed time from 4,509 to 4,232 cycles, while peak accepted work rose from 138 to 165 messages. This is a useful saturation symptom. The reserved classes still share the final physical ejection port. Full application saturation and budget-controlled design comparisons remain part of V011.

### Executable system

The [machine-mode program](tb/cpu19_system_tb.sv) reads each five-bit hart ID, writes a unique value, polls the opposite tile using hart ID XOR 30, exchanges receipt flags and publishes a second value. Siblings use opposite halves of one line. A final AMOADD.D.AQRL at a single address returns each value from 0 through 31 exactly once. Every retirement checks order, PC, instruction, privilege and expected register or memory effects. The transport ledger compares all packet headers and payloads, independently of completion order.

| Seed | Harts | Retirements | Loads | Stores | Atomic adds | Delivered messages | Cycles |
|---|---:|---:|---:|---:|---:|---:|---:|
| 19 | 32 | 864 | 96 | 96 | 32 | 990 | 2,467 |
| 73 | 32 | 864 | 96 | 96 | 32 | 990 | 2,469 |

Both runs observed 224 grants, 159 probes, 127 dirty data returns and 256 acknowledgements including receipts. No live messages remained when all harts stopped. This is a real 16-tile execution on the [small platform](contract.md). It excludes Linux execution and live retraining.

### Negative controls

The [fault runner](verification/faults.py) compiles each change in a temporary directory. A compiler failure, timeout or unrelated fatal cannot count as detection. Reproduce all four with `make rtl-mutation CPU=19`.

| Edit | First required fatal |
|---|---|
| Count a returned credit twice | `N19_CREDIT_RETURN` |
| Keep ownership past the last word | `N19_TAIL` |
| Send westbound traffic east | `N19_ROUTE` |
| Place a grant in the blocked request class | `N19_PROGRESS` |

## Verification boundaries

Run `make report CPU=19` to rebuild the cell mapping from event rows, recheck source hashes and the [XY graph](verification/dependency.py), and exercise the [archive damage tests](verification/test_archive.py). For fresh runs use Verilator 5.054 and Accellera UVM 2020.3.2. The two cumulative commands write `obj_dir/wave1.json` and `obj_dir/results.json` under CPU19. Fresh output never replaces the committed record automatically.

Run `make hardware-check CPU=19` to reproduce the hardware checks. The mesh passes synthesis-view lint and the bounded-loop check. The processor and home each pass separate synthesis-view lint. Hierarchical elaboration of the full system with SYNTHESIS defined also passes. Its 75 RTL inputs contain 498 statically bounded loops. These are digital RTL checks. Timing, power, physical signoff, general protocol deadlock freedom and full ISA/platform graduation are outside the first two waves.
