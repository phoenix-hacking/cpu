# CPU20 on the CPU19 mesh

CPU20 runs its shared translation cluster and adaptive banks on a local copy of CPU19's qualified mesh design. The [platform](rtl/cpu20_platform.sv) instantiates sixteen SMT2 tiles and sixteen [homes](rtl/cpu20_full_home.sv). Each home has an independent [four-way bank](rtl/cpu20_full_bank.sv). All RTL and all testbenches are SystemVerilog. Python drives the tools and verifies the records. C code belongs to the guest.

## Reproduction

Run these from the repository root. A report rechecks saved evidence without building a simulator or downloading a kernel. The CPU20 checks also run in a detached stage via `make -f graduation/tests.mk check`. The repository adds a check of CPU19's own graduation record and compares its common profiles to CPU20's live measurements preserved here.

```sh
make report CPU=20
make hardware-check CPU=20
make claim-test CPU=20
make full-uvm CPU=20
make g001 CPU=20 JOBS=2
make mesh-kernel CPU=20 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
```

Use the repository Verilator 5.054 and Accellera UVM 2020.3.2 setup. The controller proof requires Pyosys 0.71.post40. `g001` repeats the mixed programs, common fabric and load tests, UVM tests, bounded proof, and RTL mutations. It checks the preserved kernel results. `mesh-kernel` runs both new simulations against a fresh kernel build or a matching packed directory supplied as `GUEST_DIR`. The earlier `kernel-sweep` uses a different two-hart image. `make qualification CPU=20 LINUX_TAR=/path/to/linux-6.12.60.tar.xz` includes the earlier waves and rebuilds both guests. For per-hart numbers, run `python3 graduation/verify.py metrics` in the CPU20 directory.

[The pin file](kernel/pinned.json) identifies CPU19 commit `2fdab2c`, the corresponding graduation record, Linux archive, compiler versions, symbols and 21 input files. Keeping CPU19 symbol names, guest filenames and legacy output prefixes allows direct comparison. The firmware ABI is common. CPU20 builds and executes its own RTL. CPU19 need not import or build any CPU20 files. The source archive and simulator binaries are external to this folder.

## An address translation to follow

[The mixed program](tb/mixed.svh) starts all 32 harts with ASID 15 and independent page tables. Each first reads 16 values from a 2 MiB mapping. A supervisor store replaces that leaf with a pointer to a level-zero table. After local SFENCE.VMA each hart reads eight lines on each of four private 4 KiB pages. The independent retirement checks cover instruction number, PC, privilege, the PTE store, returned bytes, physical addresses and destination data.

| Hart 0 retirement order | Action | Expected result |
|---|---|---|
| 19 | Read virtual address `0x40000000` with root `0x80010000` | Physical address `0x80200000` returns `0x2020123480200000` |
| 35 | Store `0x20004801` at `0x80011000` | A non-leaf PTE points at `0x80012000` |
| 36 | Execute SFENCE.VMA | The old leaf must no longer supply a translation |
| 37 | Read the same virtual address | Physical address `0x80c00000` returns `0x2020123480c00000` |

The first and last lines alias at the low bank tag. A disposable [truncated-tag build](alias.py) must trigger `G20_MIRROR` when the pressure test returns the wrong line. In the unmodified comparison all 16 bank-index bits participate. In a second control, [feeding an unaccepted address to the prefetch manager](claim.py) must trigger `G20_PHANTOM_CLAIM`. This catches a cancellation that could otherwise preserve the final data and still corrupt usefulness measurements.

## Fixed-capacity results

Each program retires 2,624 instructions and issues 2,096 mandatory bank operations. These comprise 1,536 checked data reads, 128 setup reads, 32 PTE writes and 400 walk reads. The two placements steer the data streams to four or sixteen homes. Setup and page-table traffic are additional. The baseline uses unpartitioned SRRIP. The adaptive profile uses signature insertion, two ways per SMT group and four enabled prediction sources. Capacity stays at 1 KiB in both profiles.

| Data homes | Policy | Hits | Home MPKI | Read P50 / P95 / P99 | Walk P50 / P99 | Last retirement | End cycle | Retirements per 1,000 cycles |
|---|---|---:|---:|---|---|---:|---:|---:|
| 4 | Baseline | 128 | 750.0 | 55 / 299 / 568 | 177 / 1,580 | 29,133 | 29,140 | 90.05 |
| 4 | Adaptive | 187 | 727.5 | 55 / 299 / 568 | 177 / 1,580 | 29,133 | 29,141 | 90.04 |
| 16 | Baseline | 71 | 771.7 | 35 / 83 / 195 | 162 / 1,455 | 17,898 | 17,905 | 146.55 |
| 16 | Adaptive | 969 | 429.5 | 35 / 83 / 195 | 162 / 1,455 | 17,898 | 17,905 | 146.55 |

Home MPKI counts mandatory home misses per thousand retired instructions, including walk and store misses. Latency runs from packet injection to grant delivery, in cycles. The sorted sample at floor((N−1) × percentile / 100) sets each percentile. Throughput includes drain. The per-hart slowdown divides each last-retirement cycle in the four-home run by the same hart's cycle in the sixteen-home run with the same policy. That ratio ranges from 1.012× on hart 6 to 2.254× on hart 8, with a median of 1.394×. This comparison measures placement interference relative to a concurrent run. It does not measure solo performance.

| Adaptive placement | Issued | Filled | Late | Canceled | Useful | Evicted unused | Left unused in cache | Useful / issued |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 4 homes | 329 | 221 | 40 | 68 | 85 | 119 | 17 | 25.8% |
| 16 homes | 1,085 | 1,029 | 32 | 24 | 885 | 121 | 23 | 81.6% |

Spreading traffic reduced P99 read latency from 568 to 195 cycles. Switching policies at a fixed placement left each hart's last retirement unchanged. Draining the last speculative work added one cycle in the four-home run. A home can serve its backing array in the same time as a hit. The extra hits therefore cannot establish a speedup with external DRAM.

## Full-bank UVM

[The UVM sequence](tb/cpu20_full_uvm.sv) primes a new page, reads a source line, then targets its predicted successor and reads the target back. An analysis port publishes observed transfers to an independent subscriber. The subscriber reconstructs line addresses and data and checks the prefetch counters at the fourth transfer. Bus values change while acceptance is blocked for one or eight clocks.

The native cross combines five outcomes, two target tags, two SMT groups and two hold times. The outcomes are a read after fill, an early read, a competing walk, a write and a read after a page change. Each policy hit all 40 cells 32 times. The baseline recorded 1,280 hits. The adaptive run recorded 1,536 hits, 256 useful lines, 256 late requests and 768 cancellations. Each run checked 256 write readbacks, with zero UVM errors and fatals. The two startup warnings concern disabled DPI and component-name validation.

## CPU19 comparison and recovery

The [pressure harness](tb/cpu20_pressure_tb.sv) uses an independent serialized RAM model, two seeds, 768 stressed requests per seed, a nine-operation AMO sweep on three lanes and directed LR/SC success and failure. Each seed observed all eight message kinds under joint backpressure, 453 victim probes, 458 dirty replies and 405 clean replies. Worst observed service was 2,452 cycles under the stated stalls. The watchdog limit of 8,192 is a test condition.

The [load harness](tb/cpu20_load_tb.sv) holds work at 128 atomic operations. It tests distributed, single-home, transpose and adjacent mappings at three offered gaps each, plus a live retrain. At gap one the distributed profile took 581 cycles with P99 of 79. One home took 6,898 cycles with P99 of 2,047. The repository gate checks every node, edge count and summary against CPU19.

The [retraining test](tb/cpu20_restart_tb.sv) crosses 48 directed links, four virtual channels, six phases and two endpoint choices. Across 2,304 rotations it rejects 18,432 old flits and 18,432 stale credit returns. The [controller proof](tb/prove.py) checks ten assertions through step 12, requires a reachable delayed-training witness at step seven and rejects both missing-guard variants. A reconstructed dependency graph covers 368 resources and 848 edges, assuming reserved receive capacity and dimension-ordered routing. These checks do not prove unlimited network liveness, arbitrary clock crossings or physical link behavior.

## Kernel boundary

[The monitor](tb/cpu20_platform_tb.sv) checks every accepted and delivered message against its full identity and payload. Firmware selects the primary by delaying retirement on the other harts for 700 cycles. Each hart must obtain a distinct lottery ticket, take its expected Sv39 relocation fault, enter its assigned kernel routine, arrive exactly once at the barrier and park with a distinct supervisor marker. The leader checks all 128 values produced by the [vector probe](kernel/cpu19_probe.c). The two counted vector arithmetic/configuration opcodes per hart exclude the separate vector load and store.

The loader zeroes BSS, and the [instrumentation](kernel/install.py) skips the redundant flat-image clear. Instrumentation enters the probes inside `start_kernel` and `smp_callin` before normal scheduling. The test stops after WFI and eight quiet clocks with all traffic and speculative work accounted for. This is early kernel entry with vector execution. It excludes general device support, a scheduler handoff and user space.
