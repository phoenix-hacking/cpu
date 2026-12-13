# CPU21 validation record

The [ledger](verification/requirements.json) has 13 checked rows and zero open rows for the [declared contract](contract.md). The controller archive records 227 cells, the [original Wave 3 integration](verification/wave3/results.json) adds 76, and [G001](graduation/results.json) records 3,095 finite obligations. The 64-hart scale program and the 32-hart coherent kernel runs are distinct profiles. The results exclude full ISA certification, unbounded liveness and physical signoff.

## Waves 1 and 2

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

## Wave 3 integration

The [coherent program](verification/wave3/cpu21_mesh_tb.sv) runs on 32 SMT2 tiles. Every run checks all 64 hart identities, 192 stores, three stages of peer handoff and a contended atomic counter that returns each ticket from 0 through 63 exactly once. The monitor compares every delivered message against its injected payload and header. At quiescence, all home grants, receipts, probe replies and DRAM completions must reconcile. The DRAM request count equals demand misses plus speculative fills plus dirty writebacks.

| Seed | Cache | Ticks | Retired | Messages | Hits / accesses | Useful / filled prefetches | Writebacks | Reloads | DRAM requests |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 21 | Baseline | 6,665 | 1,728 | 2,110 | 402 / 468 | 0 / 0 | 2 | 1 | 68 |
| 21 | Adaptive | 6,672 | 1,734 | 2,115 | 332 / 471 | 4 / 81 | 73 | 93 | 293 |
| 22 | Baseline | 7,406 | 1,970 | 2,175 | 414 / 481 | 0 / 0 | 3 | 2 | 70 |
| 22 | Adaptive | 9,098 | 1,976 | 2,336 | 377 / 518 | 7 / 81 | 77 | 90 | 299 |

Seed 21 selects XOR mapping and open pages. Seed 22 selects direct mapping and closed pages. The seed also changes network and commit stalls. Compare policies within a seed. A reload is a read of a line written back earlier in the same run. Poll loops vary with latency, and retired reads and fabric requests are counted independently. The adaptive combination increased traffic on this program. Seed 21 consumed 4.31 times as many DRAM requests for seven more ticks. Only four of the 81 prefetch fills were used. A policy study should isolate the three knobs before assigning a cause.

### Live traffic and load calibration

[The mixed-source test](verification/wave3/cpu21_mix_tb.sv) uses 32 vector instructions loading four 64-bit elements each, 14 deterministic scalar sources with 140 reads each, and a real home processing 128 stores. The home loops its four virtual channels back through registers. Its 16-tag stream produces 112 dirty owner replies, 128 line fills and 124 dirty evictions. This isolates the controller from the long mesh routes. All eight runs complete 2,340 requests, 2,592 data beats and 20,736 useful bytes. An independent byte model checks read values and write masks.

| Channels | Pages | Offered load | Ticks | Full ticks | Blocked ticks | Peak live | p99 ticks |
|---:|---|---|---:|---:|---:|---:|---:|
| 1 | Open | Saturated | 21,040 | 16,408 | 16,404 | 8 | 105 |
| 2 | Open | Saturated | 11,296 | 6,193 | 6,181 | 8 | 81 |
| 1 | Closed | Saturated | 22,398 | 16,216 | 16,212 | 8 | 115 |
| 2 | Closed | Saturated | 15,275 | 7,805 | 7,794 | 8 | 95 |
| 1 | Open | Paced | 224,568 | 0 | 0 | 1 | 33 |
| 2 | Open | Paced | 224,568 | 0 | 0 | 1 | 33 |
| 1 | Closed | Paced | 224,590 | 0 | 0 | 1 | 33 |
| 2 | Closed | Paced | 224,578 | 0 | 0 | 1 | 33 |

Pacing permits a new acceptance every 96 ticks. At full offer, an available request must stall behind a full queue for at least half the measured run. Full ticks also include intervals with no new offer during drain. Latency starts at controller acceptance and ends at response consumption. The archive records each class separately.

### Timing, ordering and restart

- [Policy test](verification/wave3/cpu21_policy_tb.sv) checks the first eligible rank refresh at ticks 97 and 98 when idle, and 108 and 117 with all 16 banks initially open. The supported profile has fixed rank refresh with zero postponement beyond the deadline. Both channels also refresh concurrently under controller traffic.
- With each read and write rank pair, the oldest read waits 14 ticks for a four-write batch or 26 for a continuous backlog. The latter permits eight writes because the write-to-read constraint can still block the read after write preference ends. In 16 conflict cases, every domain and rank sees eight younger hits. Crossing age 24 stops younger demand. Service occurs at age 34 without refresh or 46 with refresh.
- [Controller stress](verification/wave3/cpu21_stress_tb.sv) fills and drains all eight entries 128 times per dependency mode. Final data transfers complete together on the two channels 40 times at full occupancy for independent requests and 32 times for dependent traffic. The egress still has one response port. Eight warm restarts cross four phases with acknowledged and outstanding writes. Every case checks stale rejection, retention and cold clearing after drain.
- All 65,536 byte masks at 16 starting offsets are followed by an exact read and two aligned neighbor reads. The independent byte checker matches 4,194,304 completions and 10,223,616 data beats. CPU21 orders overlapping requests and does not merge them.
- [Formal checks](verification/wave3/prove.py) use Slang and Yosys SAT. A symbolic bank index checks one legal transition from an arbitrary state, including reset. A second check bounds bank-zero recovery and rank-zero exclusion to 16 steps from reset. A write-to-precharge witness is reachable at step 12. A separate two-step proof checks all 33,554,432 reset pin combinations with unrelated pins after release. The proof covers first-edge admission, restart availability and command silence. These checks establish neither arbitrary-depth progress nor a complete controller proof.

### Linux entry

[The kernel test](verification/wave3/cpu21_kernel_tb.sv) executed the pinned Linux 6.12.60 image twice on one hart. Both runs retired the 16-record M-mode stub followed by 2,083 S-mode records, took the expected Sv39 relocation fault, and entered `start_kernel` at `0xffffffff800d4650`. Entry occurred at tick 29,129 with direct mapping and 29,052 with XOR. Each run checked two atomic adds, 236 read commands, 734 write commands and vector output **3, 5, 7, 9** in DRAM. No user instruction executed.

The [guest preparation](verification/wave3/kernel/install.py) adds an early probe and uses loader-zeroed BSS. The unchanged CPU18 guest symbols and device tree preserve image identity. Only the primary runs and the simulation stops at its first arrival, before the 16-hart barrier. This test uses a separate single-master bridge. The later [G001 campaign](graduation/README.md) exercises the 32-hart coherent boot path on a separate 16 MiB configuration.

### Replay Wave 3

Run `make wave3-check CPU=21` from the repository root for these first two archives. Use `make report CPU=21` to include G001 and the inherited CPU20 comparison. The Wave 3 tests are SystemVerilog harnesses with independent monitors. The Wave 2 controller and G001 full-memory bank each have their own UVM campaign.

A fresh run requires Verilator 5.054, `pyosys==0.71.post40` with Slang and ABC, and the pinned guest. Reuse its build directory containing `cpu18.hex` and `symbols.json`, or build it once from the upstream Linux 6.12.60 tarball using Debian RISC-V GCC 14.2.0, GNU ld 2.44, DTC 1.7.2, Make, host C tools, flex, bison and bc. The build script verifies the source digest. The [guest runner](verification/wave3/guest.py) verifies both input digests. The first command needs an empty destination.

```sh
bash cores/cpu21/verification/wave3/kernel/build.sh /path/to/linux-6.12.60.tar.xz /tmp/cpu21-guest
make wave3 CPU=21 GUEST=/tmp/cpu21-guest/build JOBS=4
```

The runner writes logs and a fresh JSON report under `cores/cpu21/obj_dir/wave3`. The committed archive remains unchanged.

## G001 on the graduated CPU20 platform

The [local implementation and experiments](graduation/README.md) exercise 16 SMT2 tiles, shared page walkers, full-tag homes and two timed channels. The repository check pins CPU20 revision `46077ea` and the same Linux 6.12.60 artifacts. The [early hooks](graduation/kernel/install.py) run before scheduling. The testbench gates retirement for the initial spin-table publication and the arrival barrier. Execution stops after every hart reaches WFI and the system drains.

| Primary | Map | Primary entry | Last secondary entry | Drain tick | Retirements | Grants | Page walks | Demand / speculative / writeback | Refresh commands |
|---|---|---:|---:|---:|---:|---:|---:|---|---:|
| 0 | Direct | 64,750 | 95,640 | 613,141 | 62,153 | 44,023 | 33,301 | 618 / 79 / 491 | 25,240 |
| 31 | XOR | 65,184 | 97,517 | 215,329 | 17,099 | 10,420 | 7,201 | 619 / 75 / 486 | 8,834 |

Each run reached `start_kernel` on the primary and `smp_callin` on all 31 secondaries. The monitor required the expected relocation fault, distinct lottery and arrival tickets, vector configuration and arithmetic, supervisor markers and zero user records. The leader verified 128 vector values. Leadership and mapping varied together, so the boot times cannot isolate a mapping effect.

The hardware check elaborated the 94-file platform under `SYNTHESIS` and checked 539 bounded loops. Five disposable RTL modifications failed at their designated monitors. The local archive checker also rejected 36 damaged records. Run `make report CPU=21` for the archive and upstream checks. The [design review](graduation/README.md) includes the per-hart trace, controlled workload results, formal assumptions and simulation commands.
