# CPU17 Wave 3 validation

**All 12 named scenarios passed in the [bounded simulation profile](contract.md).** The [result record](verification/results.json) covers 701 defined combinations, including the 433 rechecked from Wave 2. The additional 268 cover communication, pressure and workloads. These counts describe the interactions below. They are not an estimate of ISA or code coverage. The [separate G001 record](verification/graduation.json) adds 111 obligations covering two kernel boots, differential testing, inherited program cases and expected checker rejections.

## G001 · early Linux on two hardware threads

Both harts boot the same Linux 6.12.60 Image with `CONFIG_SMP=y`, two CPUs, spinwait startup, Sv39 and vector support. Two cold runs reverse the winning hart by delaying the sibling's commit port. In each run Linux elects the primary using AMOADD.W. Its boot code clears BSS and builds the early mapping. Each hart takes one expected instruction page fault when relocating to high virtual addresses. The [kernel hooks](verification/kernel/install.py) run after the stack-end marker in `start_kernel` and at entry to `smp_callin`. The [probe](verification/kernel/cpu17_probe.c) installs the early kernel mapping in the secondary root and publishes a separate stack and task pointer. Linux's own secondary assembly performs the translation switch. This deliberately advances secondary release before normal scheduler startup.

| Event per cold boot | Primary | Secondary |
|---|---:|---:|
| Entry into linked Linux C function, cycle | 793,914 | 795,437 |
| Probe entry, cycle | 794,221 | 795,523 |
| Machine-mode trace records | 16 | 16 |
| Supervisor trace records including relocation | 53,851 | 48,577 |
| User-mode trace records | 0 | 0 |

Each hart retires `vsetivli`, `vle32.v`, `vadd.vi` and `vse32.v` in S mode. Hart 0 writes 4, 6, 8, 10 and hart 1 writes 32, 34, 36, 38. The reference checks the lane addresses, byte masks, values and final words. Three release/acquire messages order the work. Both harts finish in WFI and all 136,409 accepted transactions per boot drain by cycle 797,071. Any user-mode event fails the run. There is no initramfs. Scheduler startup, normal late secondary bring-up and application execution are outside this endpoint.

### What the checkers cover

* The [passive monitor](tb/cpu17_kernel_tb.sv) records both retirement streams, accepted requests and replies. The [independent SV checker](verification/kernel/cpu17_reference.sv) loads its own image, checks code bytes, per-hart next PC and ordering, and compares replies to acceptance-time snapshots by full identity. The observed bank order constrains memory effects. There is no cross-hart instruction retirement order.
* The [RV64 reference](verification/kernel/differential.svh) computes register values, next PCs and store effects for the generated subset. Four seeds cross zero and seven clocks of extra home delay, with 8- and 64-byte flag spacing. It checks publication, acquisition, a forbidden double-zero fenced result, AMOADD.D, and LR.D/SC.D. The earlier V007 cases cover failed exclusives. These are finite ordering tests.
* The [adapted CPU16 bench](verification/kernel/cpu17_inherited_tb.sv) retains the seven programs, lengths 1, 8 and 19, and seeds 1 and 42. The two harts run different workloads for 84 checked hart cases at CPU17's four-wide configuration. Their private address spaces, response timing and completion checks are separate. This complements the unified-memory tests. The cumulative audit also rechecks the current CPU1–14 standalone UVM ledger and CPU15 and CPU16 reports in their own configurations. Earlier-stage graduation status is unchanged.
* Seven intentional trace or checker corruptions target owner, read snapshot, register result, acquired payload, vector data, user mode and the forbidden fenced outcome. Each requires its designated first failing diagnostic. The [compact record](verification/kernel/results.json) retains source, image and trace digests, per-hart results and workload rows. Full traces are generated locally when running the tests.

### Reproduction

From the repository root, `make graduation CPU=17` checks the published evidence without rebuilding Linux. A fresh run uses Verilator 5.054, the GNU RISC-V cross compiler (tested with GCC 14.2 and binutils 2.44), dtc 1.7.2, the kernel build dependencies and a Linux 6.12.60 tarball. The [build recipe](verification/kernel/build.sh) verifies its SHA-256 and edits only a disposable extracted source tree. Set `TMPDIR` to a filesystem with room for the kernel tree.

```sh
make kernel-sweep CPU=17 LINUX_TAR=/path/to/linux-6.12.60.tar.xz JOBS=4
make qualification CPU=17 LINUX_TAR=/path/to/linux-6.12.60.tar.xz JOBS=4
```

The second command includes the first, the full Wave 3 suite and byte comparisons with the archived results. The exact comparison assumes the recorded versions. Inspect local traces and summaries in `cores/cpu17/obj_dir/kernel`.

## Wave 3 replay

Run `make wave3-check CPU=17` from the repository root to recheck source hashes, regenerate the metrics in memory, compare them to the archived CSV, run 19 negative archive tests and audit the requirement links. To build and run the simulations locally, use the following commands.

```sh
make bootstrap
make wave3 CPU=17 JOBS=6
make hardware-check CPU=17
```

The root Wave 3 command runs three shared-memory mutations as well as the main regression. For focused runs use `make communication CPU=17`, `make pressure CPU=17`, `make workloads CPU=17` or `make home-mutation CPU=17`. The component tests are shared between some targets. Count their coverage once. Verilator 5.054, Accellera UVM 2020.3.2 and the recorded seeds produced the archived results. New results go to `cores/cpu17/obj_dir/`. For a detached stage, set absolute `VERILATOR` and `UVM_HOME` paths, run `make regress` and then `python3 verification/check_home.py run --verilator "$VERILATOR"`.

## V011 · 152 measured program runs

Each of four scheduling policies ran five kernels alone on each hart and all 25 ordered pairs. Another three runs per policy repeated the branch kernel alone on either hart and together behind a single-bank instruction provider. The campaign produced 48 solo baselines, 104 paired measurements and 5,664 accepted request latencies. The [complete table](verification/workloads.csv) reports solo and paired instruction counts, cycles, IPC, request and fetch counts, simultaneous arithmetic issues, p95 and p99 latencies, and relative performance. The [program bench](tb/cpu17_system_tb.sv) checks the expected architectural prefix, vector output and independent event counts. It starts the timer when the instruction provider opens after memory initialization, ends each measurement at that hart's WFI retirement and continues checking until outstanding requests drain.

| Policy | Mean weighted speedup | Mean batch speedup | Largest individual slowdown |
|---|---:|---:|---:|
| Reserved credits, occupancy-aware fetch | 1.9093 | 1.7144× | 1.8747× |
| Reserved credits, round-robin fetch | 1.9094 | 1.7150× | 1.8747× |
| Static credits, occupancy-aware fetch | 1.8886 | 1.6768× | 1.8747× |
| Static credits, round-robin fetch | 1.8889 | 1.6778× | 1.8747× |

These are unweighted means over the 25 ordered pairs per policy with pipelined instruction delivery. For each hart the reference is its own solo run with the same kernel, hardware budgets, scheduling policy and provider. Weighted speedup sums the two paired-to-solo IPC ratios. Maximum slowdown is the larger reciprocal ratio. Batch speedup divides the sum of the solo durations by the longer paired duration. A hart that finishes early stops competing. The batch metric answers how fast two finite jobs finish. All request percentiles use nearest rank from port acceptance through accepted reply, including instruction traffic and excluding time waiting to enter the port. A zero for an inactive hart means no samples.

| Hart 0 / hart 1 with reserved credits and occupancy-aware fetch | Finish cycles | Weighted speedup | Maximum slowdown | Batch speedup |
|---|---:|---:|---:|---:|
| Compute / branch | 447 / 304 | 1.997 | 1.003× | 1.678× |
| Compute / compute | 772 / 838 | 1.112 | 1.875× | 1.067× |
| Vector / vector | 499 / 500 | 1.966 | 1.018× | 1.964× |
| Pointer chase / independent loads | 652 / 563 | 1.654 | 1.530× | 1.564× |
| Independent loads / independent loads | 415 / 419 | 1.765 | 1.139× | 1.757× |

The compute kernel issues six multiplies through one shared iterative unit. Pairing it with branch work leaves that unit available. Two compute kernels contend for it. Static partitions helped one pairing in particular. With a pointer chase on hart 0, hart 1 finished its independent loads in 419 cycles under static admission and 563 with reservations. Both batches still finished at 652 cycles. Occupancy-aware fetch showed no meaningful average advantage in this sample.

**Where solo execution wins.** The separate single-bank model allows one outstanding instruction read. Each private program occupies a different row. Service takes two clocks plus 18 for a row change. A solo branch run changed rows once and finished in 329 cycles. Running two back to back took 658. Paired execution alternated rows 44 times and finished at cycles 915 and 936. Batch speedup fell to 0.703× under every policy. The same pair finished by cycle 304 with pipelined instruction reads. This is a sensitivity experiment with an explicit memory model.

The kernels retire 13 to 22 instructions per hart including setup and WFI. Data delays are controlled by the testbench. Across all 25 pipelined pairs the default policy recorded only one clock of simultaneous arithmetic issue. Much of the observed overlap comes from concurrent fetch, waiting and execution on separate resources. These short tests do not predict long-running application or Linux performance.

## V007 · 90 atomic and coherence combinations

The full-core sweep runs 32 cases. It varies the consumer hart, same or different line, overlapping or sequential AMO lifetimes, peer intervention and scalar or vector publication. The checker records the previous word at each acceptance, associates that snapshot with the entire transaction owner, and checks the architectural result at retirement. It requires the payload store before the release flag and the acquired flag before the payload read. SC outcomes use the observed write history. A fresh LR/SC must succeed and an immediate second SC must fail.

Two additional programs observe both harts during a peer write, producing four load checks. One changes memory before either delayed read returns and requires both load queues to replay. The other changes memory after both loads retire and requires new reads. The [bank test](tb/cpu17_pressure_tb.sv) adds 54 operations covering nine AMO functions, both harts, both word positions and doubleword width. It checks the old value, a single probe and the sibling's subsequent read.

To inspect a contested message, run `cores/cpu17/obj_dir/system/sim +MODE=1 +TRIAL=31 +SEED=17 +TRACE` from the repository root after building. The following events use the bench cycle count after initialization.

| Clock | Observation |
|---:|---|
| 52–53 | Two AMOADD requests to the same word receive tickets 10 and 11 before either reply. |
| 232–233 | Hart 1 issues LR. A peer write to the adjacent word cancels the 16-byte reservation. |
| 353, 393 | Hart 0 publishes 77 with a vector store and then sets the release flag with AMOSWAP. |
| 774 | Hart 1's SC fails. No write probe occurs. |
| 794, 812 | Hart 1 acquires the flag and reads the published payload. |
| 829, 845, 861 | A new LR, successful SC and failed second SC demonstrate single-use ownership. |

## V010 · 26 pressure combinations

Each of four peer target masks exercises demand, exploration instruction fetch and prefetch traffic on both harts. The live-owner checker requires all three classes to be present during high occupancy. In each run both harts held at least three of four transport credits for 328 common clocks. Each reached four live adapter slots, the combined transport reached eight, and the home response table reached six of eight. Each hart entered once, executed 12 pseudo-instructions and restored once. In the two-peer run each hart accepted three speculative fills and dropped one after the coherence version changed. The checker verifies updated architectural data after restoration.

Two independent saturation runs fill all eight home entries, drive eight peer writes while full, and stall both consumers. All eight reply snapshots must survive. The two runs delivered the oldest or youngest ticket first and held the full return banks for 26 and 17 clocks respectively. The component and integrated peaks are distinct. This evidence concerns the shared-memory path under finite service. It does not prove universal progress or simultaneous saturation of every private queue.

Three [additional mutations](verification/home-negatives.json) lost a probe at full occupancy, corrupted a reply snapshot and substituted OR for XOR. Each triggered the corresponding probe, reply or atomic-result checker first. The [replay script](verification/check_home.py) builds the unchanged baseline and each fault in separate temporary directories. Restoring the original RTL reproduces the positive test.

## Earlier program regression


The SV bench constructs an expected trace for each hart, including order, PC, instruction, next PC, privilege, faults, flags, destination register and value. The programs start at the same PC with different instructions and identical initial local IDs. Both read their hart ID, multiply, add single-precision values, set different vector lengths, load, add and store 32-bit elements through the same architectural vector register numbers, then read back VL. One hart takes a branch over illegal instructions. The checker compares every vector store mask and active word and checks the preserved tail. The provider independently checks ticket and local ID sequence, injects bad responses and varies request and commit readiness. The bench reduces the inner transport to 16 tags to force multiple rounds of reuse.

| Seed 17 run | Cycles | Retired h0 / h1 | Fetch grants / issue cycles / instructions retired by sibling during the stall | Rejected responses |
|---|---:|---:|---:|---:|
| Delay hart 0 for 480 cycles | 1,739 | 114 / 114 | 16 / 15 / 18 | 5 |
| Delay hart 1 for 480 cycles | 1,664 | 114 / 114 | 19 / 13 / 16 | 5 |
| Hart 0 only | 1,739 | 114 / 0 | No sibling | 5 |

The delayed cases corrupt the hart, epoch, global ticket, nested owner ID and payload ID individually. In each case the original valid response still has to complete. No arithmetic coissue occurred in these three runs.

A separate 20-iteration loop retired 179 instructions per hart on each of seven seeds. Coissue counts cycles where both harts start arithmetic on different physical ports. In seed order 1, 2, 3, 4, 5, 6 and 17 the counts were 1, 0, 1, 0, 0, 1 and 1. The Wave 1 total was five cycles across the same seeds. With the new arbitration policy it was four. Seed 5 remains in the campaign and no longer coissues. The directed coissue check now uses seed 17. The dedicated saturation test observed 824 such cycles in 1,600. It drives the issue interface directly. Neither experiment establishes a workload speedup. Frontend delivery and stall attribution need measurement before tuning the scheduling policy.

## Full-core control and reset

- **V002 · 144 event pairs.** The [control bench](tb/cpu17_control_tb.sv) runs four ordered trap/interrupt combinations across nine ordered M/S/U privilege pairs and four vector activity masks. Each hart configures PMP and machine CSRs, then uses MRET to enter its target mode. Commit backpressure aligns two independently pending events at different instruction ages. Hart 0 uses a machine timer interrupt and hart 1 an external interrupt. Exceptions come from ECALL or a vector load fault at element 2. Interrupts asserted during vector execution wait for completion. The checker compares both retirement prefixes, cause, fault address, PC, trap target, privilege, status, instruction count, VL and vstart. This sweep enables private speculation and targets M-mode handlers. Delegated supervisor traps are outside the sweep.
- **V008 · 32 policy outcomes.** The [switch sweep](tb/cpu17_switch.svh) crosses old and new SMT mode, a held external request and predictor index reuse in 16 trials. Each rejects mixed-domain SMT and stale epochs before accepting an allowed transition. The checker observes predictor training, old request drainage, predictor clearing, disabled-hart inactivity and execution of replacement code. **A successful switch restarts both contexts.** Software must save any state it wants to keep.
- **V009 · 24 reset combinations.** The [reset bench](tb/cpu17_reset.svh) resets the tile with zero, one or two accepted requests awaiting responses, with and without old responses and all four pending-interrupt masks. Stale fetches carry illegal instructions with matching local IDs and tickets. The fresh replies arrive in reverse order. Both harts must retire WFI at order zero. Individual hart reset is unsupported.

## Component checks

- **V001 · 24 identities.** The [pair bench](tb/cpu17_tb.sv) drives scalar, FP and vector configuration operations. The [UVM subscriber](verification/uvm/cpu17_uvm_top.sv) reconstructs PC and token equality, result class and simultaneous or separate backend return handshakes. It checks captured ownership and agreement with native coverage bins. Simultaneous return can follow staggered execution. The other scenarios use SystemVerilog benches and assertions.
- **V003 · 6 recovery cases.** The [pool bench](tb/cpu17_pool_tb.sv) connects the core's redirect selectors and completion buffers to the allocator. It drives a mispredicted branch result and injects value and load replay requests at the tracker and load queue interfaces for each hart. Branch recovery retains the root. Replay cancels it. The checker verifies sibling retirement, durable writeback, cancellation and immediate reuse of a freed slot on one edge, then rejects a repeated stale result. This test bypasses replay generation inside the predictor and load queue.
- **V004 · 72 admission cases.** An independent set of hart and token owners checks both requesting harts, six credit classes, below/at/above quota and enabled or disabled siblings. It checks conservation through exhaustion and reuse. Shared admission credits last until retirement or squash. Physical queues remain private.
- **V005 · 16 service cases.** Both harts contend at eight arbitration points under the conditions below. The full program runs independently check sibling progress in both stall directions.
- **V006 · 112 vector trials.** Two private vector contexts use one [shared execution cluster](rtl/cpu17_lanes.sv). The [element checker](tb/cpu17_vector_tb.sv) crosses the faulting hart, equal or different register numbers, lane contention, bank contention and fault index 1 through 7. It checks old and partial destinations, masks, signaling NaN flags, restart and stores while both harts have dirty state. Each hart completed 1,568 arithmetic beats. Return stalls occurred 28 and 140 times respectively.
- **V012 · 3 mutations.** Each [mutation](verification/mutations.py) runs in a disposable tree at seed 17. Changing the destination hart, leaking a return credit and forcing fetch priority triggered `CPU17_RESULT_IDENTITY`, `CPU17_CONSERVATION` and `CPU17_BOUNDED_SERVICE` respectively. The checker requires the expected first diagnostic and instance.

## Service assumptions and observed gaps

| Resource | Longest gap h0 / h1 in clocks | Test limit |
|---|---:|---:|
| ALU0 | 5 / 6 | 11 |
| ALU1 | 7 / 4 | 11 |
| MDU | 132 / 132 | 141 |
| FP | 5 / 5 | 11 |
| Memory | 16 / 9 | 34 |
| Fetch admission | 2 / 2 | 2 |
| Vector grant | 2 / 2 | 2 |
| Single returning ROB credit | 2 / 2 | 2 |

The [saturation bench](tb/cpu17_service_tb.sv) allows return acceptance every fourth clock. Its conservative arithmetic limits include two unit turns of at most three clocks for a simple unit or 68 for the iterative multiplier, plus five for deposit and consumer readiness. The memory bound budgets two turns of four clocks to send, nine to receive a reply including a possible collision, and four to drain. Both fetch requests are always eligible. The core-level opportunity bound and credit lifetime are specified in the [contract](contract.md).

The vector requests contend for compute for 800 clocks and for same-bank load deposits for another 800. A separate pool test makes one ROB credit available on each of 24 consecutive clocks. Each hart wins 12 times. These observations depend on finite release and downstream service. They do not prove deadlock freedom for arbitrary resource bundles. General RVWMO verification, a full ISA differential test of Linux and physical signoff remain outside these results.
