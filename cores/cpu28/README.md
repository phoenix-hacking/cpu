# CPU28 — Workload-specialized research manycore

**Status: curriculum defined; RTL and stage verification are planned, not implemented or passed.** Build on CPU27 and retain its architectural and platform contracts. The DUT, verification components, and independent behavioral models are written in SystemVerilog.

## Begin with a workload hypothesis

CPU28 is a research capstone for compile, link, test, search, indexing, and related codebase workflows. The project report **A CPU Architecture Optimized Exclusively for Agentic Codebase Workloads** proposes persistent code metadata, helper execution, immutable-data handling, content engines, profiling, and snapshot support. Its x86-first recommendation and package/performance estimates are proposals, not this curriculum's ISA or measured results. This stage stays RISC-V, keeps CPU01–27's architectural contracts, and implements mechanisms only after a reproducible workload establishes the cost they target.

For historical context, [instruction prefetching research](https://arxiv.org/abs/2605.15645) explores recurring code access, while the earlier runahead and domain-specific accelerator readings explain two other possible routes. Persistent state can save repeated work, but also makes invalidation, ownership, lifecycle and information-flow errors survive longer. Specialization earns its place through an end-to-end result, not through an isolated fast inner loop.

## Follow one persistent code object

A `code_meta_cache` retains frontend or predecode information across executions. Key it by code-object identity, version, security domain, relevant ISA/decode configuration, and offsets under a specified aliasing policy. A raw virtual PC is insufficient when an address is reused; a content hash alone does not grant permission to share prediction history between domains. Keep structural code metadata separate from private behavioral history where the policy requires it.

Suppose version 7 of an object is unmapped and version 8 appears at the same virtual address. Old metadata, outstanding fills and helper work must fail the version check. CPU instruction-cache synchronization and page-table invalidation still apply; persistent metadata cannot bypass them. DMA and writable aliases count as possible modifiers, not just ordinary CPU stores. `domain_version_table` defines allocation, wrap, revocation and destruction of identities so a delayed version-7 response cannot populate version 8.

## Follow an immutable-region lifecycle

Treat immutability as a privileged contract with states, not a performance hint that magically overrides writes. A seal request validates the range and all writers, revokes writable CPU/device aliases as required, drains relevant in-flight effects, and establishes a versioned immutable state. Only then can an optimization rely on the promise. A read-only mapping at one virtual address is not proof that every alias is read-only.

Revocation stops new optimized accesses, invalidates or recalls every copy whose simplified tracking depended on immutability, waits for required acknowledgements, and only then permits mutation under a new version. If untracked sharing was allowed, revocation needs a complete broadcast/registry mechanism that reaches those copies. Lifetime-aware dirty discard requires an explicit disposability/ownership contract; data is not disposable merely because it resembles a temporary file.

## Construct bounded helpers and engines

Implement `slice_engine` as a permission-checked, budgeted prefetch helper first. It may follow a dependence slice to discover addresses, but does not retire architectural instructions or publish speculative stores. Carry domain, translation and code-version identities through every request. Bound traversal depth, outstanding requests and cycles so a cyclic graph or bad predictor cannot monopolize the memory system.

Build `content_engine` for selected hash/copy/compression operations with a precisely defined format, bounds, overlap and completion contract. Reuse CPU23's IOMMU and CPU24's command/DMA lifecycle. `near_mem_engine` supports only an explicitly bounded traversal with defined faults and visibility. Choose a small useful subset before adding more interfaces.

`profile_reduce` combines events with declared sampling, overflow and loss semantics. Its summaries must reconcile with independent event counts; approximate telemetry cannot quietly become an exact program result. `snapshot_tracker` records dirty state across versioned epochs. During an epoch swap, a concurrent write belongs to the old snapshot, the next one, or both according to a provable protocol—never neither. Crash/restart and reset invalidate or restore persistent metadata under an explicit recovery policy.

## Evaluate complete workflows

Record pinned source trees, compiler/kernel/toolchain versions, inputs, seeds, resource limits and cold/warm state. Compare against a feature-disabled inherited machine, including a CPU20-style memory-policy baseline where useful. Run compile/link/test/search phases end to end, including offload setup, packing, synchronization, invalidation, context switching and cleanup. Preserve semantic outputs such as build artifacts, test results, search matches, and checked content hashes.

Measure total wall time or modeled execution time with the scope named, p95/p99 task latency, energy estimate, traffic, metadata hit rate, helper usefulness, offload overhead and utilization. Use held-out workloads and phase changes. Ablate every mechanism separately and in combinations; two successful prefetch engines may compete for the same scarce bandwidth and lose together.

Exit requires domain/version reuse, code replacement, alias/DMA modification, sealing/revocation, descriptor faults, snapshot races, and crash/restart closure plus all inherited suites. Demonstrate that an unauthorized hint cannot grant access and stale metadata cannot alter architectural results. A negative performance result with a complete explanation is a successful research outcome; no frontier or workload-speedup claim precedes working RTL and reproducible measurements.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
