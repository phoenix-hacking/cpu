# CPU24 validation record

**All 12 CPU24 scenario rows have finite evidence on the CPU22 base.** The archive binds 1,415 observation lines to 142 inputs. The checker reconstructs 226 coverage cells and rejects 29 single-marker omissions. The independent repository audit reports 12 checked rows and one open gate. CPU24-G001 remains open for the planned CPU23 integration.

The [test map](verification/tests.md) links the executable checks to the [requirements](verification/requirements.json). The [raw markers](verification/observations.txt) are the source for [counts, metrics and SHA-256 hashes](verification/results.json). Use `make -C cores/cpu24 report` to audit them. This record combines successful component runs. Large simulations reused compiled Verilator processor blocks. The archive check and repository evidence audit were run separately. A fresh cold build of the entire suite in one invocation was not used for these measurements.

## Architectural state and coherent memory

| Exercise | Observed outcome |
|---|---|
| Capability and scheduler | 128 harts enumerated. A 13,085-bit image was accepted in 128 live-state and interrupt combinations. Another 2,176 combinations were rejected. |
| Register exchange | Eight tasks changed core type. All 1,576 words matched the destination checker, with 5,032 retired instructions over 154,571 cycles. |
| Continuation plus offload | All eight continuations resumed with VSTART 1. Hart 0 checked 19, 22, 43 and 50. Normal run took 9,191 cycles. Sleep during DMA took 9,346 cycles, including a wake marker at cycle 733. |
| Power | 16 busy masks × seven interrupt offsets. Real atomic traffic and matrix DMA both drained through a requested sleep. |
| SMP scaling | 64 tiles, 128 harts. Both runs retired 1,408 instructions with 384 memory grants, 96 local and 288 remote. Fixed placement took 3,007 cycles. Live relocation took 9,500 cycles, with 256 grants before and 128 after generation change. |
| Translation | Seeds 22, 71 and 2026 each covered 290 cases. Each issued 540 queries with 506 completions and 34 kills. The checker reconciled page walks, permission outcomes, joins, fences and warm restarts. |

The register program uses coherent task frames with 32 integer words, 32 FP words, 128 words for 32 vector registers and five control values per task. A monitor checks the physical writer, task ID, index, data and exactly-once coverage at the directory. A second workload restores a live continuation PC and uses a partially restarted vector add. These are cooperating machine-mode tasks. The scheduler mailbox has its own independent retained-copy and interrupt checks.

### Recovery on the complete system

Each row ran the eight-hart continuation program with the [integrated bench](tb/cpu24_recovery_tb.sv). Every device beat was matched by ticket, destination and response. The processor checked the final matrix after recovery. Counts of successful writes include any visible prefix before retry.

| Mode | Intervention during an outstanding beat | Coherent beats | Writes | Completions | Cycles |
|---|---|---:|---:|---:|---:|
| 0 | Reassign on first read, reject stale queued work, rebind and retry | 13 | 4 | 3 | 9,103 |
| 1 | Reassign on first write, report one visible word, rebind and retry | 21 | 5 | 3 | 9,661 |
| 2 | Logical reset of active and queued work, then retry | 21 | 5 | 3 | 9,661 |
| 3 | Abort active work, reject a stale successor, then retry | 21 | 5 | 3 | 9,661 |
| 4 | Move the output page to controller 3 after the first write starts | 12 | 4 | 1 | 14,384 |
| 5 | Move and write-protect the page, observe a denied write, unlock and retry | 22 | 5 | 2 | 14,804 |

In mode 5 the first store is admitted before the barrier. The next store reaches the new controller with placement generation 1. The fabric denies it at virtual address 4,100. The terminal reports BUS_ERROR and one visible word. Clearing read-only advances placement to generation 2 while the device lease remains 1. Retrying the full overwrite is safe here because the input buffers are unchanged. The test distinguishes fabric authorization from accelerator remapping.

## Kernel boundary

The [instrumented Linux 6.12.60 build](kernel/build.sh) reuses CPU22's pinned boot ABI and hashes. Each run uses four mixed SMT2 tiles with accelerator traffic disabled. The leader reaches `start_kernel`, seven secondaries reach `smp_callin`, and linked supervisor probes exercise the topology, Sv39, vector operations and NUMA placement before parking. The loader zero-fills BSS. This evidence ends in the kernel before scheduling userspace.

| Leader | Profile | Leader entry cycle | Final cycle | Retired | Walks | Placements |
|---|---|---:|---:|---:|---:|---:|
| Hart 0 | Large | 39,825 | 268,684 | 26,676 | 1,481 | 24 |
| Hart 7 | Compact | 40,660 | 273,134 | 26,664 | 1,507 | 24 |

## Matrix measurements

Each of the four campaigns contains 52 measured products plus malformed descriptors, page faults, revocation, bus errors, pause, cancellation and reset sweeps. Together they produced 2,854 terminal results and 28,796 independently checked output words. The signed integer model compares exact results. The UVM campaign is counted separately.

| Tile | Seed | Commands | Words checked | p95 cycles | p99 cycles | Tiny cycles | 16³ cycles |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1 × 1 | 24 | 793 | 7,760 | 73,436 | 74,201 | 31 | 73,164 |
| 1 × 1 | 702 | 793 | 7,411 | 73,748 | 73,815 | 34 | 73,815 |
| 2 × 2 | 24 | 634 | 6,987 | 36,783 | 36,939 | 41 | 36,874 |
| 2 × 2 | 702 | 634 | 6,638 | 36,736 | 37,041 | 39 | 37,041 |

Percentiles use nearest rank over the 52 successful measurements per run. The 99th percentile is the maximum in a sample of 52. Tiny and 16³ columns use the random-data pattern with padding 0 and 3 respectively. Cycles span submission, serialized DMA, arithmetic, polling, IRQ enable and consumption on the test memory model. Each timed command starts from idle. Queue saturation is exercised separately in UVM. No host allocation or OS scheduling cost is included.

For tile width T the logical DMA payload is 4MN + K(M ceil(N/T) + N ceil(M/T)) bytes. It excludes headers and physical bus padding. Optional input packing touches MK + KN payload bytes. At an illustrative eight payload bytes per cycle with no overlap, add ceil((MK + KN)/8) cycles. These packing costs are modeled. The raw packing byte counts are recorded for every timed product.

| Seed 24, random operands | DMA bytes 1 × 1 / 2 × 2 | Packing bytes | Observed cycles 1 × 1 / 2 × 2 | With modeled packing |
|---|---:|---:|---:|---:|
| 1 × 1 × 1 | 6 / 6 | 2 | 31 / 41 | 32 / 42 |
| 3 × 5 × 7 | 270 / 193 | 56 | 1,910 / 1,334 | 1,917 / 1,341 |
| 16 × 16 × 16 | 9,216 / 5,120 | 512 | 73,164 / 36,874 | 73,228 / 36,938 |

The larger tile nearly halves the 16³ latency but loses on a single output. At 16³ its 4,096 useful MACs occupy only 2.78% of the theoretical four-MAC-per-cycle capacity when end-to-end time is included. The single outstanding DMA limits utilization. This comparison varies tile width within one engine, with fixed storage and transfer concurrency. It establishes no speedup over optimized CPU code or energy advantage.

## Placement sensitivity

At four tiles and eight harts, each pool uses the same binaries and memory model. Compact tiles get a fetch opportunity every second cycle by default. Physical lane and cache budgets differ. Atomic retry and polling counts depend on interleaving.

| Large / compact tiles | Atomic cycles | SC retries | Handoff plus DMA cycles |
|---|---:|---:|---:|
| 0 / 4 | 1,356 | 28 | 9,142 |
| 2 / 2 | 1,518 | 29 | 9,191 |
| 4 / 0 | 1,481 | 29 | 9,183 |

Mixed-pool atomic runs with compact fetch divisors 1 and 4 took 1,481 and 1,501 cycles. Under divisor 2 with a sleep request they took 1,480 cycles. The shorter completion times track different retry histories. These numbers cannot establish a general throughput ordering.

The separate inherited workload runs use continuous fetch on each profile. Each profile and seed executes 21 SMT pairs covering seven kernels at lengths 1, 8 and 19 on both sibling positions. Across both profiles and seeds this gives 84 paired runs and 168 checked hart streams. Summed pair cycles on large versus compact were 28,042 versus 28,187 for seed 1 and 28,365 versus 28,455 for seed 42.

The [report script](verification/report.py) treats the ordered seed-1 pairs as 21 independent cold phases. Starting compact, an oracle switches only when the observed cycle saving for the next phase exceeds the threshold. The model adds a fixed cost per switch. Actual cache warming and scheduler cost are unknown.

| Threshold | Switches | Free switches | 32 cycles per switch | 256 cycles per switch |
|---:|---:|---:|---:|---:|
| 0 | 3 | 28,032 | 28,128 | 28,800 |
| 16 | 1 | 28,042 | 28,074 | 28,298 |
| 64 | 0 | 28,187 | 28,187 | 28,187 |

Even with oracle knowledge, choosing the faster tile on every phase loses to staying compact once the cost reaches 256 cycles per switch. The table is a sensitivity experiment using measured phase times. It is separate from the real firmware handoff workload.

## Fault coverage and verification limits

- On the deterministic 3 × 3 × 2 command the 1 × 1 engine saw 45 bus-fault positions and 217 cycle offsets per pause, abort and reset sweep. The corresponding 2 × 2 counts were 33 and 168. This caught an abort pulse lost on the same edge as dequeue. The repaired controller latches cancellation on that edge.
- The independent device-port test exercised 65 allowed accesses, 197 denials, 32 physical reassignments and generation saturation. The native UVM test drove 128 additional commands, reached three outstanding descriptors and hit all 64 exported cross bins twice. It ended with zero errors and fatals. The two warnings concern the no-DPI build and omitted UVM component-name checking.
- Five targeted RTL mutants produced the expected capability, quiescence, numeric, terminal and visibility failures. The SAT harness also caught a queue with its head read from the tail pointer. The proof covers 14 time steps with a 10-step reachable witness and an eight-bit abstraction of opaque FIFO data. It makes no unbounded liveness claim.
- The endpoint test preserved 66 transfers across 24 enable, reset-order and occupancy combinations. The elaborated single-clock design had 338 clock pins and 474 clocked processes at four tiles, and 4,598 pins and 6,714 processes at 64. New CPU24 processes use synchronous reset. Inherited asynchronous reset sensitivities numbered 56 and 896 respectively, in the CPU15 policy adapter, runahead controller, credits, engine, operand map, temporary store and value tracker. [The audit](verification/islands.py) checks the named modules and counts. Physical reset release, timing, CDC/RDC signoff and power intent still depend on implementation.
- The original CPU22 archive passed its 877-cell, 17-omission check. Of 95 RTL sources here, 82 are identical to CPU22, three are adapted and ten are new. Historical suites were reused where unchanged. The CPU24-specific reruns and [origin hashes](verification/origins.json) identify this baseline.

## Synchronization gate

Keep CPU24-G001 open until the CPU23 branch is the base. Carry forward the profile, fetch-enable, drain and DMA changes into its processor and fabric. Bind guest identity, device translation, invalidation completion and interrupt delivery to CPU23. Repeat the inherited host and guest runs with both profiles, mid-DMA revocation, mixed placement and recovery. Update the shared curriculum dispatcher and indexes during that synchronization. The current results apply only to the CPU22-based branch.
