# CPU22 validation results

**All 12 stage scenarios and G001 passed for the [finite CPU22 contract](contract.md).** The [archive](verification/results.json) contains 877 distinct measured cells and the observations used to reconstruct them. The [auditor](verification/report.py) also rejects 17 incomplete campaign samples. These are functional checks, without a claim of general verification closure.

## Processor execution

| Configuration | Cycles | Retired | Fabric grants | Local | Remote | DRAM columns |
|---|---:|---:|---:|---:|---:|---:|
| 128 harts, fixed placement | 3,007 | 1,408 | 384 | 96 | 288 | 736 |
| 128 harts, live page relocation | 9,500 | 1,408 | 384 | 96 | 288 | 1,796 |
| 8 harts, Linux leader 0 | 268,737 | 26,628 | 3,940 | 1,852 | 2,088 | 2,568 |
| 8 harts, Linux leader 7 | 269,391 | 26,616 | 3,943 | 1,149 | 2,794 | 2,550 |

The [scale program](tb/scale.S) reads each hart ID, takes a unique ticket with AMOADD.D.AQRL, stores its own value, executes a full fence, verifies the reload through the retirement checker and parks. Both runs require the entire 0–127 permutation. The [system test](tb/cpu22_system_tb.sv) requested relocation during execution. It observed 256 grants before switching page zero from controller 0 to controller 3 and 128 afterward, with the expected generation and controller on each grant. The increased run time includes the global drain and sweep, copy, shootdown and restart.

The separate [ordering program](tb/litmus.S) ran on eight harts in 1,481 cycles. It retired 446 instructions with 45 AMOs and 29 SC retries. Word and doubleword increments each yielded a complete ticket permutation. Every hart eventually succeeded at LR/SC, then failed an SC without another LR. No fenced pair observed two zeros. All eight acquire operations observed the matching release and payload. The [checker](tb/cpu22_litmus_tb.sv) accepts all three legal fenced store-buffering outcomes for each pair. This one measured schedule samples those outcomes.

## Linux scope

The instrumented Linux 6.12.60 image enabled SMP, NUMA, Sv39 and vectors. The loader zeroed BSS and supplied a 16-instruction machine-mode entry stub. The two leaders reached `start_kernel` at cycles 39,825 and 40,366. All seven secondaries reached `smp_callin` in each run. The primary and secondary entry hooks run the [kernel probe](kernel/cpu22_probe.c) before normal scheduling. A controlled retirement schedule selects the leader and allows all workers to reach the arrival barrier.

The primary walks the actual flattened device tree, checks all eight hart and four memory-node assignments and validates all 16 distances. Each hart touches a local page, a page bound to the next node and an interleaved page, then checks the original local value again. All 24 store and readback pairs per boot reached the expected controller. The tests observed 1,493 and 1,499 page-walk grants. Each hart executed vector arithmetic, joined an atomic barrier and reached its WFI marker. Locality totals in the table include all monitored data traffic, including walks and synchronization.

These are early-kernel tests using explicitly chosen scratch pages. The ordinary Linux page allocator, NUMA balancing, scheduler, migration daemon, user space and a 128-hart Linux boot were outside this campaign. Live relocation was exercised by the processor and fabric tests independently.

## Fabric measurements

Five self-checking runs completed **51,598 requests**. All used seed 22 and the same independent byte, permission, acknowledgement, command-timing and response scoreboards.

| Tiles and route | Requests | Probes | Logical link bytes | Peak occupied slots | Remote lock p95 / p99 | Longest request |
|---|---:|---:|---:|---:|---:|---:|
| 8 direct | 8,886 | 8,369 | 471,368 | 32 | 84 / 90 | 141 |
| 8 broadcast | 8,886 | 31,784 | 755,080 | 32 | 82 / 90 | 108 |
| 8 hashed | 8,886 | 8,369 | 453,752 | 64 | 85 / 90 | 141 |
| 64 direct | 12,470 | 11,177 | 682,680 | 32 | 454 / 608 | 644 |
| 64 hashed | 12,470 | 11,177 | 687,608 | 64 | 452 / 606 | 633 |

Latency units are simulated cycles from admission to response acceptance. The remote lock sample counts are 96 and 768 for the two sizes. The byte model counts 16-byte request and response headers, an optional 8-byte write, a 16-byte line grant, 8-byte probe and acknowledgement messages and a 16-byte dirty supply across domains. It excludes the DRAM bus and ordering wires. Targeted probing reduced probe count by 73.7% against broadcast at eight tiles. The request tail did not improve in that comparison.

### Placement experiments at 64 tiles with hashed homes

Each row performs 128 checked reads of one line over four phases. The stable client stays in domain 1. The changing client alternates domains 1 and 2. Eager placement follows each phase. The conservative policy waits for a repeated client. Elapsed cycles include management work while percentiles cover individual reads.

| Pattern | Policy | Local reads | Moves | Read p95 / p99 | Elapsed cycles |
|---|---|---:|---:|---:|---:|
| Stable | Fixed | 0 | 0 | 7 / 7 | 1,035 |
| Stable | Eager | 128 | 1 | 7 / 7 | 6,438 |
| Stable | Conservative | 96 | 1 | 7 / 17 | 6,330 |
| Changing | Fixed | 0 | 0 | 7 / 7 | 1,030 |
| Changing | Eager | 128 | 4 | 7 / 17 | 22,553 |
| Changing | Conservative | 0 | 0 | 7 / 7 | 1,030 |

A controller-local page can still have a remote serialization home. Repeated reads also hit in the directory. In these short phases the copy cost outweighed the locality gain. In a separate 128-operation bandwidth test, striping over four domains reduced the elapsed time from 2,980 to 975 cycles. These results apply to the program and resources measured here.

## Coverage and fault sensitivity

| Requirement | Executed check and interpretation |
|---|---|
| V001 | Eight reader-density, domain-count and writer/home combinations. The byte oracle requires zero outstanding sharers at a write grant. |
| V002 | All 64 home, requester and dirty-owner triples with three byte masks. The unique owner supplies modified bytes through the home. |
| V003 | Four writer rotations and three launch offsets during a held read recall. The checker tracks the single serialized order under backpressure. |
| V004 | Eight clean or dirty, shared or single, replacement or coordinated sweep cases. Local and global slots are inclusive and active slots are locked. |
| V005 | Both 64-byte boundary regions for every physical node with four hashes, all 16 home and controller combinations, adjacent-page reads and replacement collisions. |
| V006 | Sixteen source and destination pairs with a pending write, ordinary read, walker-tagged read, all 4,096 copied bytes, permission revocation, stale and withheld shootdown acknowledgements. The processor test additionally drains a live 128-hart workload. |
| V007 | Four domains and four reservation outcomes, sibling false sharing, locks, nine AMO functions at both word offsets and full width with two operand patterns, mismatched SC, fenced and release/acquire programs. |
| V008 | ROM enumeration for 16 and 128 harts plus two eight-hart Linux boots with measured assignments, distances and placements. |
| V009 | All injection slots occupied with all four homes busy, stalled responses, delayed private and aggregate service, dirty supply and writeback. Independent timing monitors cover all eight DRAM channels. |
| V010 | Four coordinated restart timings during dirty transactions, partial aggregation and stale generation responses. Unsupported live removal is explicitly rejected. |
| V011 | Two domain sizes, direct and hashed homes, fixed and moving pages, six policy phases, targeted versus broadcast comparison and two bandwidth layouts. |
| V012 | Eight expected failures across 8 and 64 tiles. Lost sharer, premature aggregate return, incorrect home and skipped shootdown reached their designated monitors. The archive retains the first failure and simulation time for each. |
| G001 | CPU21 graduation and 76 file origins, 84 inherited hart workloads, 290 translation cases at each of three seeds, full-system execution, reduced proofs, UVM, and both kernel boot orders. |

The [native UVM test](verification/uvm/cpu22_uvm_top.sv) completed 1,024 transactions. Every source × home × thread × operation bin had 16 samples in both the subscriber and Verilator covergroup data. The two NO_DPI warnings concern DPI support and skipped component naming checks. There were zero errors and zero fatals.

The [local SAT check](verification/formal/local.sv) allows arbitrary stalls and four arbitrary one-hot reader installs in one selected slot at widths 4 and 16. It checks no duplicate or unowned private invalidation and no early aggregate acknowledgement through step 13. Both widths reached a four-reader return at step 11 and rejected the premature-return mutant. This is a bounded local proof. The integrated 64-tile synthesis view elaborated with 542 statically bounded loops. No placed or routed implementation is claimed.

See the [reproduction commands](wave-plan.md) and [contract](contract.md) for inputs, limitations and progress assumptions.
