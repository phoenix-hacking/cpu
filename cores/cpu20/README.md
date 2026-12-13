# CPU20 — Adaptive cache/prefetch/translation hierarchy

**All 12 scenarios and G001 passed the finite stage contract.** See the [full mesh results](graduation/README.md) and [source-bound record](graduation/results.json). Each of the 16 SMT2 tiles shares a [translation cluster](rtl/vm/cpu20_ptw_cluster.sv) across its two contexts. Each mesh home has a four-way write-back bank and a [bounded pointer helper](rtl/vm/cpu20_pointer.sv). Start with the [bank RTL](rtl/cpu20_core.sv), follow a coherent request through the [home](rtl/cpu20_home.sv), then compare the [controlled experiments](validation.md) with the [32-hart program](tb/cpu20_system_tb.sv).

The [contract](contract.md) specifies what can be inferred from these tests. The [wave plan](wave-plan.md) keeps the compact mesh and two-hart tests alongside the [32-hart CPU19-compatible platform](graduation/rtl/cpu20_platform.sv). All SystemVerilog inputs are local to this folder except Accellera UVM. From the repository root run the following commands.

```sh
make report CPU=20
make bootstrap
make wave1 CPU=20
make wave2 CPU=20
make wave3 CPU=20
make g001 CPU=20
make kernel-sweep CPU=20 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
make mesh-kernel CPU=20 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
```

Wave 2 includes Wave 1. A detached copy checks all three waves plus G001 with `make -f graduation/tests.mk check`. For the bank only, use `make check` or `make wave2 VERILATOR=/path/to/verilator UVM_HOME=/path/to/uvm`. Use `make test SEED=71` for a bank-only run. Run the detached third wave with `make -f verification/wave3/tests.mk wave3 VERILATOR=/path/to/verilator`. This uses the recorded Linux evidence and runs the remapping programs on live RTL. The separate kernel sweep rebuilds and reruns the guest. A matching packed guest directory can be supplied as `GUEST_DIR`.

For a short exercise, follow the two requests in [the remap program](verification/wave3/cpu20_remap.sv). Both harts read the same virtual address under ASID 15. Each uses a different root. Each changes a 2 MiB leaf into a pointer to a page of 4 KiB leaves, fences and reads again. Predict the four physical addresses, then find the checks that reject a stale value or a request to the sibling’s page table.

## Why capacity alone is insufficient

CPU20 keeps CPU19's coherent mesh and changes how memory-system capacity is used. A streaming thread can evict another thread's useful lines; a prefetcher can consume queues while arriving too late; many walkers can repeat the same page-table accesses. Teach these as coupled decisions with different purposes: admission decides whether to allocate, insertion chooses a new line's initial replacement priority, replacement selects a victim, and partitioning constrains who can consume capacity.

[RRIP](https://jaleels.org/ajaleel/publications/isca2010-rrip.pdf) is the starting replacement study. The project cache and prefetch reports provide the broader history of scan resistance, signature-based prediction, and feedback. These mechanisms predict future usefulness; none may change returned data, permissions, atomicity, or the architectural faults of real instructions.

## Work a cache-set example

Use a four-way set and two-bit re-reference prediction values. In one specified SRRIP policy, a hit sets RRPV to 0 and a new line enters at 2. To replace, choose a line at 3; if none exists, increment values with saturation until a candidate exists. Track a frequently reused A/B pair followed by a long scan C/D/E/F. Compare this sequence with LRU and explain which lines survive, including ties and victim selection. The particular insertion and hit rules belong to the selected policy, not to every RRIP-family design.

A SHiP-like extension associates an insertion decision with a signature and learns whether the inserted line was reused. Store the originating signature and reuse outcome with the line so training updates the correct event. Define whether speculative accesses train, how domains share predictor entries, and what an invalidation means for training. A cache hit counter alone cannot reconstruct this history.

Then introduce a +64-byte stream prefetcher at degree four. It may improve lead time when bandwidth is idle, yet crowd out demand MSHRs near saturation. Measure useful-before-demand, late, unused, and pollution events separately. Accuracy means useful prefetched lines divided by issued or installed prefetches under a declared denominator; coverage requires comparison with demand misses that would otherwise occur. Do not call every demand hit on a prefetched line a net speedup.

## Translation is part of the same queueing system

Add an L2 TLB, page-walk cache, and multiple walkers. A walk uses ordinary memory-system resources and can compete with the data access it enables. Cache page-table information with its translation stage, address-space identity, permissions, and generation. The [RISC-V privileged specification](https://docs.riscv.org/reference/isa/v20260120/priv/supervisor.html) defines translation and fence behavior; the replacement mechanism does not weaken it.

Consider a walk started before software revokes a mapping. After the appropriate invalidation completes, its late response must not install the obsolete permission. Carry an invalidation generation or otherwise cancel/revalidate outstanding walks. Huge pages increase reach, but introduce matching, alignment, and split/coalescing cases. Prefetches and helper accesses must respect translation and memory attributes; suppress unsafe MMIO exploration and avoid inventing architectural faults for discarded speculative hints.

## Incremental SystemVerilog construction

Implement `rrip_policy`, `ship_policy`, and `cache_partition` behind a common victim/admission interface. Keep independent counters for ownership, replacement metadata, and prediction training. Build `prefetch_mgr` to arbitrate `stride_pf`, stream, temporal, and bounded irregular candidates, then add useful/late/pollution feedback. Share a documented speculative-request budget with CPU15's runahead and value-dependent helpers. Reserve resources for demands and coherence responses.

Build `l2_tlb`, `pwc`, and `ptw_cluster` with explicit duplicate-walk merging and cancellation. A merged request retains all dependent identities and permissions; one fault must reach each live requester correctly. Expose PMU counters and optional QoS IDs, then use Linux huge-page and mixed-process workloads to exercise the hierarchy.

## Experiment and exit gate

First compare each policy alone; then combine replacement, prefetch, partitioning, and translation changes. Use hot-set-plus-scan, pointer chasing, regular streams, random access, and multi-hart interference. Sweep fixed storage budgets and report MPKI, useful traffic, wasted traffic, walk latency, demand tail latency, throughput, and per-hart slowdown. Include a phase change that makes yesterday's accurate predictor harmful.

The exit gate is architectural equivalence with all prediction disabled or enabled, exact replacement/training tests, stale-walk rejection after invalidation, bounded demand progress, and counter agreement with independent monitors. Deliberately disable throttling or generation checks and show their respective resource-progress or permission checker catches the defect. Performance policies need negative results and ablations as much as they need a favorable average.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
