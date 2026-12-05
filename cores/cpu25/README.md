# CPU25 — Chiplet and tiered-memory system

**Status: curriculum defined; RTL and stage verification are planned, not implemented or passed.** Build on CPU24 and retain its architectural and platform contracts. The DUT, verification components, and independent behavioral models are written in SystemVerilog.

## Why a package boundary changes the failure model

CPU25 partitions compute and I/O functions across modeled chiplets and introduces memory tiers with different latency, bandwidth, or capacity. The coherent RISC-V machine and CPU23's protection rules remain intact. A package link now needs framing, integrity checks, replay, initialization, and explicit failure behavior. The [UCIe consortium specifications](https://www.uciexpress.org/specifications) provide an industry reference for layered die-to-die interconnect; this lesson implements an abstract digital transport and does not claim UCIe, PCIe, or CXL electrical/protocol compliance.

Keep three events distinct: a transport packet is accepted by a link peer, a coherence transaction completes, and an instruction retires. A link acknowledgement alone proves neither ownership transfer nor architectural completion. CPU18's coherent transaction identities must survive the transport wrapper unchanged.

## Trace a lost acknowledgement

A packet carrying an atomic operation reaches the destination, which accepts it and sends a link acknowledgement. The acknowledgement is corrupted or lost, so the sender retries its saved packet with the same transport sequence number. If the destination executes the operation again, an increment happens twice. Duplicate suppression must identify a previously accepted transport unit and regenerate the required acknowledgement without redelivering its side effect.

The sender retains data in `replay_buf` until the protocol permits release. `seq_ctrl` defines the send window, acknowledgement semantics, wrap rules, and duplicate history lifetime. Sequence numbers cannot be reused while a delayed old packet could be mistaken for a new one. A reset/retrain generation separates link lifetimes, and both ends agree on which outstanding messages are completed, replayable, or failed. An asymmetric reset is especially dangerous: one side may forget duplicate history while the other still retries.

A CRC detects specified classes of corruption according to its polynomial and protected fields; it does not correct a bad packet or prove all possible errors impossible. Reject a corrupt header before using its routing or length fields to mutate state. Bounded retry eventually either delivers or reports a declared link error. Never turn an exhausted retry budget into an apparent successful memory write.

## Incremental SystemVerilog construction

Build `link_crc`, `seq_ctrl`, and `replay_buf` with a single packet stream first. Then add `d2d_link` and `chiplet_bridge`, preserving higher-level source, destination, context and transaction identity. Separate transport retry from coherence-level retry: a coherence retry may request new protocol work; transport replay repeats the same protected delivery attempt.

Implement `sideband_mgr` for reset, training-state abstraction, health and recovery coordination. Define which control path remains available when the data path is blocked. Model clock-domain crossings with explicit asynchronous queues or documented synchronizers; require separate CDC/RDC checks beyond simulation. The digital model may vary delay, drop, corruption and availability. It does not model analog training, bump placement, signal integrity, thermal coupling, or package yield.

Failure handling belongs to the end-to-end protocol. If a link disappears while a remote chiplet owns dirty data, the system cannot silently substitute an older DRAM copy. Preserve or poison the affected state and report the failure under the declared containment policy, developed further in CPU26. Coherence response traffic and replay-buffer occupancy must not create a circular wait.

## Give memory tiers an explicit policy

Implement `tier_mgr` to describe memory ranges, locality and measured performance characteristics. Start with two abstract tiers and fixed placement, then compare hot-page placement and migration. The CPU22 migration contract still applies: mapping changes, latest coherent bytes, access exclusion, invalidation and safe reuse must remain coordinated. A slow tier is not permission to weaken consistency or drop protection checks.

Software sees the chosen topology and tier information through the pinned firmware/kernel interface. Record link health and useful payload bandwidth separately from raw transmitted bits; headers, retries and idle time consume capacity. A page may be in a capacity tier while its hot cache lines remain local, so classify actual traffic before moving whole pages.

## Experiment and exit gate

Sweep link latency, width, retry window, corruption rate, and memory-tier placement. Compare bandwidth-heavy vector work, fine-grained synchronization, random pointer chasing, and mixed guests. Report useful bandwidth, replay overhead, p95/p99 completion latency, queue occupancy, remote ownership cost, migration traffic, and recovery time. Keep physical estimates labeled and parameterized.

Exit requires packet integrity and framing closure, exactly-once delivery across retries, safe sequence wrap and asymmetric reset, bounded failure outcomes, and the full coherent/virtualized regression through the bridge. Deliberately lose the last acknowledgement of a side-effecting request, then confirm one architectural effect. Demonstrate that a permanent failure produces an explicit error or containment outcome and never a fabricated success.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
