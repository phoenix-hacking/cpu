# CPU20 measured results

Built on CPU19 commit `18e5cdc`, the first two waves cover the four-way bank and the 32-hart physical-memory profile. The [local contract](contract.md) defines the timing model, counters and excluded platform features. [Recorded results](verification/results.json) contain the simulator summaries, coverage counts, first mutation failures and hashes of the sources and replay scripts.

## G001 on the CPU19 mesh

**13 of 13 requirements checked.** The [graduation record](graduation/results.json) adds 2,636 cells to the prior 212 and 417. The [measurement guide](graduation/README.md) defines each workload and shows the fixed-capacity comparison, PMU accounting, remapping trace, retraining assumptions and commands. CPU20 matched the pinned CPU19 pressure tests, retraining results, controller proof and all 13 fixed-work traffic runs.

| Leader | Primary entry | Last secondary entry | Drain cycle | Retirement records | Grants | PTE reads | Packets |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | 82,844 | 172,393 | 702,694 | 176,992 | 91,493 | 41,158 | 290,527 |
| 31 | 71,568 | 100,936 | 232,821 | 100,769 | 41,574 | 9,912 | 136,874 |

Each run reached `start_kernel` on the leader and `smp_callin` on 31 secondaries. All 32 harts took their expected relocation faults, executed the vector probe and parked. The leader checked 128 output values per run. The guest stops before scheduling or user space. These were live simulations of CPU20 using the same pinned, instrumented Linux 6.12.60 image as CPU19.

[Full-bank UVM](graduation/tb/cpu20_full_uvm.sv) checked 5,120 accesses under each policy, including 256 stores with subsequent readback per policy. The 80 native policy and coverage combinations had 32 samples each. [Eight focused tests](graduation/tb/cpu20_claim_tb.sv) verify that a blocked home cannot consume a speculative slot on an unaccepted address. Two temporary RTL edits triggered the designated full-tag and premature-claim assertions. The checker also rejected 25 damaged graduation records.

## Wave 3 results

The [Wave 3 record](verification/wave3/results.json) covers 417 named cells in addition to the 212 earlier cells. All 12 stage scenarios have checks for the [defined profiles](contract.md). This earlier record covers a single SMT2 tile running Linux and the compact 4×4 mesh running machine-mode code. The later graduation record above supersedes the historical open status.

| Test | Observed result |
|---|---|
| [Shared Sv39 translation](verification/wave3/cpu20_vm_tb.sv) | Each seed accepted 540 queries. 506 completed and 34 were canceled. The monitor counted 914 PTE reads, 38 restarts on walker 0, 39 joins on walker 1 and a prefix-cache hit. Delays caused 2,138, 2,125 and 2,220 stalled cycles for seeds 20, 71 and 2026. |
| [Supervisor remapping](verification/wave3/cpu20_remap.sv) | Two harts used the same ASID and VA with distinct roots. Each replaced a 2 MiB leaf with a lower-level table, fenced and reloaded from a new 4 KiB page. All four operand forms passed at delays 0 and 7 in 552 and 837 cycles respectively. A stale value injected into each trace failed the load checker. |
| [Pointer and policy changes](verification/wave3/cpu20_pointer_tb.sv) | 60 pointer checks, including two-step exhaustion, revisits, wrong homes, stale versions, forbidden sources and revoked destinations. All 32 policy transitions canceled pending work while retaining a dirty resident and training state. |
| [Coordinated restart](tb/cpu20_system_tb.sv) | Both seeds and both policy profiles drained at WFI. Each of 32 harts reread its own pre-restart value in epoch 21 and stored and read a pointer. Enabled runs produced 32 valid suggestions each. Disabled runs produced zero. Suggestions are observed before queue arbitration. |
| [Inherited workloads](verification/wave3/cpu20_inherited_tb.sv) | Seven kernels at sizes 1, 8 and 19 on each hart, with seeds 1 and 42. The 42 pairs produced 84 checked hart runs and 2,628 retire records on separate memory endpoints. |
| [Two-hart differential programs](verification/wave3/kernel/differential.svh) | Seeds 1, 2, 17 and 42 at delays 0 and 7 passed the independent store, acquire, fence, LR/SC and atomic checks. The reference counts each hart’s LR separately from ordinary loads. |

### Early Linux kernel

The [kernel fixture](verification/wave3/kernel/cpu20_kernel_tb.sv) runs a pinned, instrumented Linux 6.12.60 image. The guest and [reference checker](verification/wave3/kernel/cpu17_reference.sv) keep the CPU17 symbol names and packet epoch for consistency with the existing trace format. Both DUT threads are part of CPU20. Swapping the elected hart produced the same role-specific measurements.

| Role | Kernel entry | Cycle | Translation hits | Walk starts | PTE reads | Large leaves installed |
|---|---|---:|---:|---:|---:|---:|
| Primary | `start_kernel` | 794,065 | 155 | 50 | 110 | 50 |
| Secondary | `smp_callin` | 795,628 | 68 | 35 | 76 | 34 |

Each run drained at cycle 797,402. The checker matched 136,448 requests to their responses, including 118,099 fetches, 353 ordinary reads and 17,996 writes. Both harts took the expected relocation fault, ran four vector instructions each and wrote the eight expected 32-bit results before stopping in supervisor mode. Neither run entered user space. Neither observed a walk merge or a prefix-cache hit. The directed translation environment exercises those paths. The guest stops before normal scheduling. These measurements do not establish general Linux compatibility.

### How to read the coverage record

- V005 uses 16 combinations of continuation, self-cycle, full queue and revocation. Further directed sequences exercise a return to an earlier node and a third suggestion.
- V008 covers three invalidation sources, six reachable leaf and interrupted-level pairs, and simultaneous versus later PTE return. The eight live remap cases test architectural fence operands. All operand forms deliberately invalidate the full local cluster.
- V009 crosses same ASID with a changed root versus changed ASID with the same root, global status, three page sizes and three cancellation choices. A separate pair of unrelated walks returns out of order.
- V010 covers all eight R/W/X patterns, U and S privilege, both leaf U values, load/store/execute and demand versus hint. The 18 walk cases use the three originating access types at three levels, with pre-issue denial or a returned access error. PTE reads themselves use fixed supervisor read permission. Hints during a walk cannot join it. A device mapping yields no speculative access.
- V011 includes four producers, a version change or flush, retained enable or disable, and immediate versus delayed service. Eight additional cluster trials cover request offer, accepted PTE, held result and merged waiter under warm cancellation. The mesh restart contract requires quiescence.
- V012 checks both mesh timing seeds against the same architectural program, message totals and demand traffic. The five earlier mutations and an RTL edit removing the walk generation comparison all failed their intended check. The latter released an old readable mapping and triggered `VM_REVOKED_READ`. Seven separate kernel and differential trace corruptions test the reference checker.

The replay validates the original simulation summaries and rebuilds the coverage cells. Seven archive tests reject missing bins, an incomplete kernel record, an omitted inherited run, a missing restart, an unrelated mutation failure, a missing checker control and an omitted source hash. These are finite checks. The UVM cross measures the cache ports. The new translation and workload checks use standalone SystemVerilog.

## What changed when prefetching was enabled?

Every row below replays the same 256 reads with one idle service cycle after each read. All profiles use four ways. The combined profile rotates among stream, stride and temporal offers. The experiment isolates prefetch selection by disabling partitioning and SHiP for these rows.

| Demand sequence | No prefetch hits | Stream hits | Stride hits | Temporal hits | Combined hits | Combined issued | Combined useful | Combined unused |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Cycling through 16 tags | 0 | 240 | 208 | 239 | 247 | 248 | 247 | 0 |
| Two hot tags interleaved with a scan | 175 | 181 | 175 | 175 | 181 | 124 | 7 | 116 |
| Sequential, then step by seven modulo 16 | 1 | 121 | 105 | 223 | 173 | 236 | 173 | 62 |

On the repeating scan, 247 of 248 combined offers that entered the queue were consumed. On the hot-set workload, 124 issues bought six additional hits. After a phase change, temporal prediction alone delivered 50 more hits than the combined policy. An issued line can remain resident when measurement stops. Displacement events are a proxy for pollution, so the paired hit counts give a better measure of net effect.

## Mesh experiment

The [program checker](tb/cpu20_system_tb.sv) follows each retirement, validates the full message against its accepted packet, checks the peer handoffs and requires each old AMOADD.D value from 0 through 31 exactly once. Each timing seed ran with unpartitioned SRRIP and with partitioning, signature insertion and the four producers enabled together. The first phase supplies no valid pointer values.

| Seed | Retired per run | Messages sent and delivered per run | Cycles per run | Baseline hits / accesses | Adaptive hits / accesses | Adaptive fills / useful / writebacks |
|---|---:|---:|---:|---:|---:|---:|
| 20 | 864 | 990 | 2,473 | 191 / 224 | 174 / 224 | 48 / 0 / 18 |
| 71 | 864 | 990 | 2,464 | 191 / 224 | 174 / 224 | 48 / 0 / 18 |

The combined policy lost 17 hits and added 18 dirty writebacks. This experiment varies three mechanisms together, so it cannot assign the regression to any one of them. Both configurations serve backing data in one cycle. Equal cycle counts here give no estimate of performance with external DRAM.

## Checks and coverage

The fast campaign used seeds 20, 71 and 2026. The independent [SystemVerilog monitor](tb/cpu20_monitor.sv) checked 458,166 bank operations including speculative fills, invalidations and masked writes. It maintained architectural bytes, an iterative replacement model, per-origin predictor counters, pending lines, issue times and a displacement history. At each clock it compared the observed age and metadata state, grant, old data and PMU. Duplicate, blocked and unsafe-offer PMU counts use the corresponding event outputs. Directed cases check those events separately.

| Scenario | Recorded scope |
|---|---|
| V001 | 655,360 policy combinations across every valid mask, owner mask, requester group, legal split and four-way RRPV vector. 48 resident crosses plus two cold cases. Hits and invalidations sample their target. Misses sample resident ages before aging. A tie requires a second valid line with the same age. An entirely empty set has no resident age or possible hit. |
| V002 | 32 combinations of prior confidence, reuse, collision with the preceding trained signature and domain. The scoreboard checks the full counter array even on invalidation and speculative replacement. |
| V003 | 16 live transitions combining both endpoint quotas, both requesting owners, both initial occupancy splits and clean or dirty residents. The suite explicitly invalidates survivors before checking total writebacks and rereading the original lines. |
| V004 | 12,672 address tests in 56 cells. Seven reachable signed-step classes cover zero, either direction on-page, either direction crossing a page, and wrap at either end. Each crosses all eight combinations of current version, read permission and normal memory. Integrated checks reject wrong homes, devices, stale helpers and denied lines. |
| V005 | Repeated successors, version changes, external helper rejection, duplicate suppression and budget saturation passed. Wave 3 adds the bounded helper described above. It only follows observed architectural reads. |
| V006 | 16 cases pair first demand before offer, before fill, after fill or after removal with repeated offers and an intervening conflicting scan. The demand-first case suppresses a resident duplicate. A separate test displaces a demand line and forces the corresponding pollution event. |
| V007 | 18 cases start with all four producers offering, vary pending occupancy from zero to two, gate speculative service both ways and check the three mandatory grants. An additional 600 consecutive mandatory requests drain before speculative fills. This checks bank-local arbitration. |
| V008–V010 | Shared translation, remapping, permissions and old-response cases are recorded above. |
| V011–V012 | Cold reset, live cancellation and revocation supplement the warm-restart and mutation tests above. |

The [UVM campaign](verification/uvm/cpu20_uvm_top.sv) checks 3,072 mandatory transfers. The native cross covers three ports, two owners and four operations with 128 samples per cell. UVM reported zero errors and zero fatals. Its two startup warnings concern the optional DPI interface and the resulting omission of component-name validation. The 24 UVM cells and 188 named SystemVerilog cells total 212. They measure the listed finite cases only.

The [negative suite](verification/mutations.py) builds separate copies with one change each. The expected first failures are RRIP aging (`A20_RRIP`), training the incoming signature (`A20_SHIP`), losing a late event (`A20_FEEDBACK`), blocking mandatory service when both speculative slots are full (`A20_RESERVATION`) and ignoring normal-memory revocation (`A20_FEEDBACK`). Build failures or unrelated failures do not count.

## Hardware checks

The integrated design passed Verilator lint with `SYNTHESIS` defined. From the root, `make hardware-check CPU=20` checks the bank, home and processor, then elaborates the whole system hierarchically. The compact profile contains 87 files and 515 statically bounded loops. The full platform passes the additional hardware check with 89 files and 523 bounded loops. This check does not measure timing or physical area.

## Reproduction

Use Verilator 5.054 and Accellera UVM 2020.3.2 from the repository bootstrap. The UVM compile uses one job to limit peak memory. Run `make wave1 CPU=20` or `make wave2 CPU=20` from the root. Fresh results go to the stage's ignored build directory. `make report CPU=20` checks the preserved record against current source hashes, reconstructs coverage, exercises archive rejection tests and audits the original requirements.

Run `make wave3 CPU=20 JOBS=2` for fresh directed workloads, live remapping, warm restarts and the generation mutation. It checks the preserved kernel evidence. To regenerate that part, use `make kernel-sweep CPU=20 LINUX_TAR=/absolute/path/linux-6.12.60.tar.xz` or point `GUEST_DIR` at a matching packed guest build. The [build script](verification/wave3/kernel/build.sh) checks the tarball hash and creates a disposable source tree. The reference build used riscv64-linux-gnu GCC 14.2.0, GNU ld 2.44 and DTC 1.7.2. The checker pins the image, configuration, DTB, packed memory and symbols. `make regress CPU=20` combines hardware checks, Wave 2, Wave 3 and the G001 tests with archived kernel evidence.

For live 32-hart kernel tests and full qualification see [the reproduction guide](graduation/README.md). The finite results do not certify arbitrary Linux images, unbounded protocol progress, physical timing, CDC/RDC or complete ISA behavior.
