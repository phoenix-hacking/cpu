# CPU17 — SMT2 vector OoO

**All twelve named CPU17 scenarios pass in the bounded simulation profile.** Wave 3 connects both harts to a coherent 1 KiB data window and exercises simultaneous runahead. The [solo and paired results](verification/workloads.csv) include a workload where shared instruction delivery slows both harts. The [G001 regression](verification/graduation.json) boots both harts into Linux 6.12.60 using a unified 16 MiB RAM option. Each hart runs a supervisor vector probe and stops before scheduling or user space.

Read the [implementation contract](contract.md), [results and replay commands](validation.md) and [wave plan](wave-plan.md). Follow [a request](rtl/cpu17_memory.sv) from [the core](rtl/cpu17_core.sv) to [the shared bank](rtl/cpu17_home.sv), then compare [the program checker](tb/cpu17_system_tb.sv) with [the saturation test](tb/cpu17_pressure_tb.sv).

## Why this machine exists

CPU16 has considerable execution capacity, yet one thread may leave it idle while waiting for a cache miss or a serial dependency. CPU17 provides two independent architectural harts within one physical core. Instructions from both may execute in the same cycle. This is different from alternating whole-core time slices, and two harts do not constitute two physical cores. The coherent multicore platform now reports both quantities explicitly; an eight-core system built later from this tile normally exposes sixteen harts when SMT2 is enabled.

The foundational reading is [Tullsen, Eggers, and Levy, ISCA 1995](https://cseweb.ucsd.edu/~tullsen/isca95.pdf). Revisit the project **SMT and Heterogeneous-Core Resource Allocation** report and Agner Fog §§8.15, 9.15, and 22.19 for contrasting resource-sharing observations. They motivate an experiment in complementary work and interference, not a universal claim that SMT doubles performance.

## State ownership is the first design decision

Replicate PC, architectural register mappings, committed state, privilege/CSR state, interrupts, FP/vector context, and recovery state per hart. Decide explicitly whether ROB capacity is divided into per-hart queues or shared entries with separate ordering chains. Share execution units and selected queues only after every entry carries enough identity to distinguish hart, epoch, instruction age, and transaction.

An age comparison has meaning within a hart's architectural stream. A shared issue arbiter may prefer globally older requests as a policy, but that policy must not manufacture an architectural ordering between the two harts. Each hart independently retires a precise instruction prefix. Memory communication remains governed by RVWMO, coherence, fences, atomics, and the existing platform interfaces.

Resource allocation has three useful policies: fixed partitioning provides predictable minimum capacity; unrestricted sharing uses idle resources efficiently; sharing with minimum reservations combines both at extra control cost. Apply the choice separately to ROB, PRF, IQ, LSQ, MSHRs, frontend bandwidth, and vector queues. One global percentage is inadequate because a stalled load can consume queue entries without using ALUs.

## Work a cross-hart recovery

Hart 0 fills many load entries behind a DRAM miss. Hart 1 executes an independent integer chain and an interrupt arrives. A dynamic allocator initially grants free entries to hart 0 but preserves hart 1's minimum allocation. Hart 1 can continue, reach a precise interrupt boundary, and redirect without waiting for hart 0 to retire.

Now hart 0 mispredicts a branch. Its younger instructions are canceled by `(hart=0, epoch=e, age>branch_age)`. Hart 1's identical physical queue indices and instruction PCs are irrelevant to this cancellation. A late vector result from hart 0's old epoch must not hit an entry newly allocated to hart 1. Use full identity checks at every result, wakeup, completion, cache response, and scoreboard boundary; a one-bit hart tag alone does not protect against reuse within the same hart.

This example also exposes liveness. If hart 0 holds every MSHR and its response requires a coherence buffer monopolized by hart 1, fair issue alone does not guarantee progress. Derive reservation and priority rules from the entire dependency path. State the assumptions under which bounded service is claimed, including fair memory responses and nonpermanent software backpressure.

## Build in controlled increments

Add `hart_state[2]`, `smt_frontend`, and `smt_commit` first with static partitions and round-robin fetch. Then thread-tag the shared queues and completion paths. A `resource_allocator` tracks ownership counts and checks conservation on allocation, release, squash, and simultaneous events. Introduce occupancy-aware fetch only after the fixed policy passes; the intent is to avoid fetching more blocked work into scarce resources, not to penalize every memory-intensive thread indefinitely.

Vector state is architectural per hart even when lanes and the VRF storage macro are shared. Interleave beats only if instruction/element identity, old-destination preservation, faults, and `vstart` remain precise. Provide an SMT-disable mode and explicit predictor/domain policy. Correct register isolation does not establish freedom from timing channels through shared caches or ports; CPU26 will strengthen the stated security model.

Expose hart/core topology, per-hart performance counters, and interrupt targeting to Linux. Keep counter attribution explicit for shared events: a cache miss may be attributable to one requester while a queue-full cycle has several causes. The report's OS placement ideas motivate telemetry and policy experiments; they do not require implementing a host scheduler in another hardware language.

## Experiment and exit gate

Measure each workload alone before pairing compute, branch, vector, latency-bound, and bandwidth-bound cases. Report weighted speedup as the sum of each hart's shared IPC divided by its solo IPC, maximum slowdown, per-hart progress, and p95/p99 request latency. Compare round-robin, occupancy-aware fetch, static partitions, and reserved sharing under identical resource budgets. Include same-resource antagonistic pairs.

Graduate after simultaneous exceptions, isolated squashes, resource exhaustion, and vector context tests preserve both architectural traces. Demonstrate that a finite-latency requesting hart cannot starve under the declared service assumptions, then explain a pairing where SMT lowers total useful throughput and why the disable mode helps.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
