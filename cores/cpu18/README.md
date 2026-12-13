# CPU18 — Eight-core directory-coherent system

**All three waves passed the finite stage contract.** The [system](rtl/cpu18_system.sv) runs 16 RISC-V harts on eight independent SMT2 tiles. The [directory subsystem](rtl/cpu18_core.sv) also connects directly to verification agents for controlled overlap and fault injection. Each CPU18 build reads only local SystemVerilog inputs plus the external Accellera UVM package.

Start with the [implementation contract](contract.md), [measured results](validation.md) and [wave plan](wave-plan.md). Follow a load through [replay](verification/wave3/cpu18_arch_tb.sv), inspect the [40 measurements](verification/measurements.csv) or trace the two [early Linux runs](verification/kernel/cpu18_kernel_tb.sv). Each run stops in the kernel after all harts complete a vector calculation and an atomic barrier.

Run `make report CPU=18` from a checkout to validate the archived evidence with Python and Make. A detached CPU18 directory supports `make check` for its own records. The repository report also checks the inherited records.

For fresh execution, use `make bootstrap` and the [dependencies listed in validation](validation.md#reproduction-and-limits).

```sh
make system CPU=18 SEED=73
make wave1 CPU=18 JOBS=4
make wave2 CPU=18 JOBS=4
make wave3 CPU=18 JOBS=4
make qualification CPU=18 JOBS=4 LINUX_TAR=/path/linux-6.12.60.tar.xz
```

The waves are cumulative. Qualification runs all three, rebuilds the guest, checks both boot orders and compares the generated records to the committed results. Routine runs only write to the local `obj_dir`.

## Why ownership needs an address

CPU18 connects eight physical copies of the advanced core. Retaining CPU17's SMT2 gives sixteen architectural harts; directory sharer bits normally identify coherent private-cache agents, not every hart. Each tile has a private L2, while distributed LLC slices and home agents track where copies may exist. The target remains a coherent RISC-V Linux SMP machine, with the same scalar, floating-point, vector, privilege, and ordering contracts.

The historical transition is from making every cache observe every transaction to sending messages to agents recorded by an address's home. The [DASH directory study](https://doi.org/10.1145/325096.325132) is a primary architectural reference; [BlackParrot](https://github.com/black-parrot/black-parrot) provides a SystemVerilog implementation to study. Directory coherence reduces unnecessary observation but introduces explicit metadata, message races, and temporary states. This course specifies its own abstract protocol rather than claiming binary or wire compatibility with either source.

## Follow a dirty line across three tiles

Tile A owns line X in a modified state; memory contains an older value. Tile B sends `GetS(X)` to X's home. The home records a transaction, asks A for the current data, and waits for the responses required by the chosen protocol before publishing its new stable state. The data may travel directly from A to B or through the home, but the home remains the serialization authority for ownership.

Now tile C requests `GetM(X)` while B's read is in flight. A stable-state table alone cannot answer it safely. A directory transaction buffer records the pending requester, expected data source, acknowledgement set, and deferred requests. Either queue C behind B or implement a fully specified overlapping transition. C receives write permission only after every conflicting copy has been invalidated and the latest data is available. An early data packet is not permission to write. An acknowledgement from an old transaction is not evidence that a current sharer invalidated.

A simultaneous eviction makes the example more demanding. If A sends a dirty `PutM` while receiving a probe, one path must still preserve the latest bytes. Write the event/state table before RTL, including which messages can be delayed, retried, merged, or rejected. Exact identities include line address, requester, home transaction ID, and reuse generation. Do not assume network arrival order equals coherence order.

## Incremental SystemVerilog construction

Create `tile`, `l2_private`, and `llc_slice`, then separate `home_map` from `directory`: the mapping selects a home; the directory records permissions and locations. Define `GetS/GetM/PutS/PutM/Probe/Ack/Data` messages in a shared package with explicit acceptance/backpressure rules. Implement `dir_mshr` and `coh_endpoint` for transient transactions and response routing. Start with one outstanding transaction per line, then permit independent lines concurrently.

Use exact sharer vectors initially. Keep the distinction between data inclusion and directory inclusion explicit: an LLC data eviction need not mean no private copy exists. If directory metadata is evicted, the protocol must first recall/invalidate tracked copies or preserve their tracking elsewhere. A false negative in the sharer set can create two writers. Conservative extra sharers cost traffic but can remain correct if acknowledgements are defined for absent copies.

Establish four invariants: at most one writable owner, no writable owner concurrent with incompatible readers, every successful read gets a value permitted by coherence order, and the newest dirty data always has a responsible holder or in-flight transfer. Coherence is per-location coordination; it does not by itself establish every cross-address RVWMO ordering rule. Retain the LSQ, fences, atomics, and litmus tests.

## Observation, experiment, and exit gate

Expose home traffic, cache-to-cache transfers, invalidation counts, transaction occupancy, retry counts, and latency to the PMU. Describe eight physical cores and their harts accurately to Linux. Reserve protocol progress paths: demand traffic must not consume the last resource needed to return a probe or dirty eviction.

Compare private, read-shared, write-migrating, false-sharing, and contended-lock workloads. Sweep LLC slice mapping, directory capacity, and outstanding transactions while holding total cache capacity constant where possible. Report messages and bytes per miss, tail latency, blocked cycles, metadata bits, and useful application throughput. An exact N-agent vector consumes N sharer bits per tracked line before owner and state fields; use that cost to motivate CPU22 rather than silently compressing it here.

Exit only when the independent coherent-memory scoreboard handles adversarial message delays, simultaneous eviction/probe/write requests, transaction reuse, LR/SC and AMO contention, and full-buffer progress. Demonstrate that removing one invalidation acknowledgement check produces a detected failure. Then complete the inherited SMP Linux and vector workloads; booting all harts alone does not close coherence verification.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
