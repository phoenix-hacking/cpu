# CPU24 — Heterogeneous CPU + matrix system

CPU24 runs in parallel from CPU22 commit `6f9f5e0`. The cluster has SMT2 tiles, two physical vector lanes on large tiles and one on compact tiles, with 8 versus 2 decoded-operation cache entries. Both retain VLEN=256. The first half of tiles use the large profile. See [verification](verification.md) for remaining checks. CPU23 integration is deferred to the cross-branch sync.

## Why different work deserves different resources

CPU24 combines the existing large cores with compact out-of-order cores and a matrix accelerator. The [single-ISA heterogeneous multicore study by Kumar et al.](https://research.google/pubs/single-isa-heterogeneous-multi-core-architectures-the-potential-for-processor-power-reduction/) motivates matching work to execution resources. The [TPU study](https://arxiv.org/abs/1704.04760) illustrates the separate value of local storage and specialized matrix dataflow. Neither paper supplies a promised performance or power figure for this RISC-V design.

The machine retains coherence, Linux, virtualization, IOMMU protection, and the vector architecture. Heterogeneity must not silently change an application's numerical or architectural meaning. A compact core can have fewer issue ports, smaller queues, or narrower physical vector lanes while exposing the same required architectural state.

## Work a migration and a matrix tile

Before migrating a task, compare its required ISA, privilege facilities, floating-point modes, vector extensions, VLEN, ELEN, and other exposed state against the destination. “Both are RV64” is not a sufficient compatibility check. In particular, live vector state cannot generally migrate transparently between harts with incompatible VLEN/ELEN. Choose a compatible migration pool or enforce explicit affinity. Save and restore full scalar, FP, vector, control and relevant privileged context; drain or recover speculative state under the normal scheduler transition.

For the accelerator, begin with a 2×2 output tile. For each k, read a two-element column from A and a two-element row from B, then perform their outer product into four local accumulators. Across K steps each A/B value is reused within the tile, and the four results leave local storage only when complete. This explains arithmetic intensity: local reuse can reduce bytes moved per useful multiply-accumulate.

Choose a concrete numerical contract before optimizing. A first engine may multiply signed INT8 values into signed INT32 accumulators with explicitly specified overflow behavior. A later BF16/FP32 mode needs its own rounding, NaN, subnormal, exception, and accumulation-order rules. It is not automatically equivalent to scalar FMA or an RVV reduction. The SystemVerilog reference model computes the declared arithmetic independently and includes adversarial boundary values.

## Incremental SystemVerilog construction

Implement `big_core_tile`, `little_core_tile`, and `core_cap_rom`. Describe physical cores, SMT harts, capabilities, and shared caches accurately to software. Implement `pwr_domain_if` as a protocol: stop new work, drain or checkpoint accepted transactions, preserve required state, isolate outputs, then acknowledge power-down. Resume in the reverse safe order. RTL models power states and clock-enable intent; they do not demonstrate analog DVFS operation or replace CDC/RDC analysis.

Build `matrix_accel`, `tensor_sram`, `matrix_dma`, and `accel_queue`. Command descriptors carry source/destination addresses, dimensions, strides, datatype, and context ID. Validate bounds and arithmetic overflow in address calculation before DMA. CPU23's IOMMU enforces device/process permissions. Define alignment, overlapping-buffer behavior, partial tiles, faults, completion ordering, and cancellation. A completion notification means the specified output writes are visible under the driver's synchronization contract, not merely that arithmetic finished.

Choose an explicit matrix preemption contract: either finish an accepted tile before yielding, or save all accumulator, scratchpad, and progress state needed to resume exactly. Reset and fault paths must identify which outputs may have changed. Per-context scratchpad ownership and cleanup prevent one guest from reading another's leftovers. A queue cannot acknowledge a descriptor and then lose it during power gating.

## Measure end-to-end placement and offload

The accelerator wins only when computation and reuse repay descriptor setup, input packing, DMA, synchronization, and result handling. Include tiny matrices, odd dimensions, low-reuse shapes, and page-crossing buffers alongside large regular tiles. Measure complete operation latency, p95/p99, utilization, bytes per operation, queue wait, and numerical agreement. Report energy estimates with their model; simulated toggles are not measured joules from fabricated silicon.

Compare homogeneous and heterogeneous core pools at stated resource budgets. Sweep migration thresholds and phase changes; show when frequent migration and cache warming erase savings. Ablate matrix local storage size, tile size, DMA concurrency, and power policy independently. Keep workload binaries and numerical tolerances fixed unless the experiment explicitly studies a changed contract.

The exit gate combines architectural migration equivalence, protected DMA and completion ordering, arithmetic closure, quiescence assertions, and explicit CDC/RDC evidence. Demonstrate an incompatible-vector migration rejected by policy, a matrix page fault with correct partial-progress reporting, and a power-down request during outstanding coherence traffic. Then run the inherited host/guest and SMP workloads across both core types.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
