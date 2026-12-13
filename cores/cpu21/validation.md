# CPU21 validation record

The [controller and 32-tile profile](contract.md) pass the first two [waves](wave-plan.md) on Verilator 5.054. The archive covers a fixed digital timing model and an uncached processor workload. The coherent hierarchy, inherited suites, formal bank-state proofs and Linux entry remain open. Neither ISA certification nor physical closure is claimed.

## What ran

| Test | Evidence |
|---|---|
| [Mapping and command probes](tb/cpu21_units.sv) | 50,331,648 byte reconstructions across three maps. The independent inverse agrees with every input byte and verifies the unused geometry bit. Across two ranks and eight banks the guard and [history model](tb/cpu21_history.sv) agreed on 3,104 checks, including 272 early commands, 112 illegal state cases and 192 four-activate-window trials. |
| [Split-transfer campaign](tb/cpu21_tb.sv) | For each of 21 field boundaries per mapping, test 16 starting alignments and 16 lengths. Each pair writes masked data and reads back. All 16,128 pairs drained through the [byte scoreboard](tb/cpu21_monitor.sv). |
| [Traffic sweep](verification/measurements.csv) | 15 modes × 3 seeds × 2 offered loads. Across these 90 runs and the three boundary runs, 142,782 transactions completed, including 465 intended error outcomes. Every run checked duplicate refusal, saturation, an old conflicting read, partial writes, four restart points, six rejected profiles, and an idle refresh tail. |
| [UVM](verification/uvm/cpu21_uvm_top.sv) | 1,190 completions under sequence-controlled response stalls. The analysis subscriber matched key, direction and fragment count. All 64 channel × rank × bank × operation bins have matching native and subscriber counts. Zero UVM errors or fatals. The no-DPI build emits the library warnings NO_DPI_USED and NO_VISIT_CHECK. |
| [Deliberately faulty RTL](verification/mutations.py) | Shortening tRCD, suppressing refresh, flipping an epoch bit and removing age intervention each triggered its designated diagnostic. A build failure, timeout or unrelated assertion fails this check. |
| [64-hart program](tb/cpu21_system_tb.sv) | Four runs, 1,536 instructions per run. Each hart publishes a value, reads a peer on a different tile, exchanges a receipt, then publishes and checks a second value. The checker follows the retired PC, instruction, register and memory effects of each hart. Every run observed 192 loads and 192 stores and drained all 384 DRAM requests. |

## Measured tradeoff

The rows below use the same seed 21, eight entries and continuous injection. The measured interval spans the first request through the last response of the 1,024-request mixture, excluding setup, directed tests and idle refresh tail. Each row completed 12,740 useful bytes in 2,159 column commands. Masked-out bytes and bus padding do not count. Row hits count a second or later column transfer since ACT, including later fragments of one request.

| Mode | Channels | Page | Age override | Ticks | Useful bytes/tick | Row hits | p99 ticks |
|---|---:|---|---|---:|---:|---:|---:|
| 0 | 1 | Open | On | 15,814 | 0.806 | 842 | 179 |
| 1 | 2 | Open | On | 6,020 | 2.116 | 1,321 | 90 |
| 4 | 2 | Closed | On | 12,166 | 1.047 | 0 | 167 |
| 13 | 2 | Open | Off | 4,386 | 2.905 | 1,386 | 81 |

In this sample, opening a second channel and retaining rows helped. The conservative age override cost throughput and raised mixed-workload p99. Its benefit appears in a different test. A sustained row-hit stream delayed the isolated conflicting read beyond 60 ticks when intervention was removed. The baseline is first-ready with direction preference and age tie-breaking, without the forced age override. It makes no starvation guarantee.

The CSV gives three seeds (21, 42, 197), both offered loads, channel mapping, queue depth, page policy and the comparator. Paced traffic inserts 17 idle ticks before each request. That rate can still saturate slower configurations. Each class supplies 256 requests. Vector, scalar, writeback and shared columns report mean completion latency in ticks for synthetic traffic. These classes describe request patterns. They do not establish vector or cache-coherence execution. The processor program above is a separate measurement.

| System seed | Interleave | Page | Ticks | Simultaneous column edges | REF commands |
|---:|---|---|---:|---:|---:|
| 20 | Direct | Open | 1,010 | 6 | 38 |
| 21 | XOR | Open | 999 | 7 | 38 |
| 22 | Direct | Closed | 3,137 | 6 | 125 |
| 23 | XOR | Closed | 3,137 | 6 | 125 |

The seed also controls commit stalls, so the system rows do not isolate the effect of hashing.

## Replay and review

After the repository bootstrap, use `make wave1 CPU=21`, `make regress CPU=21` and `make report CPU=21`. The regression writes fresh results under the local build directory. The report checks the [archived measurements](verification/results.json) against the current source hashes, geometry, expected runs, request and byte totals, coverage, processor results, mutation diagnostics and CSV. The [archive tests](verification/test_archive.py) reject eleven damaged or overstated records. The [requirement ledger](verification/requirements.json) retains all original scenarios and the outstanding graduation work.

The controller also passed `make hardware-check CPU=21` with 22 statically bounded loops. This check preprocesses the synthesis view and elaborates the controller. It does not synthesize or time the full system.
