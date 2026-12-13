# CPU22 — Hierarchical coherent NUMA

CPU22 implements a four-domain system with 64 SMT2 tiles and 128 harts. The [validation report](validation.md) covers all three waves, including a live page move at that size and two eight-hart boots to an instrumented Linux kernel. See the [hardware contract](contract.md) for resource limits, assumptions and the precise scope of the results.

Run `make report CPU=22` at the repository root to audit the archived results. Use the [wave plan](wave-plan.md) to build and exercise the RTL. The local top is `cpu22_system`. The processor, directory and DRAM sources are all inside this folder.

## Why locality becomes visible to software

CPU22 organizes a roughly sixty-four-physical-core target into coherence and memory domains. With SMT2 that target contains 128 harts; smaller configurations remain useful for exhaustive tests. A local memory access and a remote one now use different routes, queues, and controllers. NUMA describes that nonuniform cost. It does not give each domain a separate architectural address space or relax shared-memory correctness.

The [DASH directory architecture](https://doi.org/10.1145/325096.325132) provides historical context for distributed shared memory. The [Linux NUMA memory-policy documentation](https://www.kernel.org/doc/html/latest/admin-guide/mm/numa_memory_policy.html) explains the software distinction among allocation policies and placement. The curriculum implements a transparent coherent memory system with explicit topology so software can choose where work and pages live.

## Follow a remote dirty line

Distinguish three identities: the requester needs the line, the home serializes ownership for its address, and the owner holds the newest dirty data. They may reside in three different domains. Suppose domain A contains a dirty owner, domain B requests a read, and the global home is in domain C. The global directory identifies A as a participating domain, A's local directory locates its private owner, and data returns under the defined protocol. Each layer must know which acknowledgements it aggregates and when the next layer may proceed.

Now a writer in D arrives before B's read completes. C serializes the global transactions, A and B resolve local copies, and D gets permission only after all required invalidations and data transfers complete. A local acknowledgement can summarize several private-cache acknowledgements, but cannot be sent when only the first one has arrived. Global sharer bits identify domains; local bits identify agents. A conservative extra domain bit causes an unnecessary probe. A missing domain bit can permit conflicting ownership and corrupt memory.

Metadata replacement is therefore a protocol action. Evicting a local directory entry with outstanding global responsibility must preserve a tracking path or finish a recall. Releasing a transaction before its remote acknowledgement arrives invites identity reuse bugs. Carry domain, source, home, transaction, and generation information through adapters and meshes.

## Build the hierarchy and its software contract

Implement `numa_domain`, `local_dir`, `global_dir`, and `remote_home` incrementally. Start with two domains and three agents to exercise all identity relationships, then scale topology. Define a consistent address-to-home mapping and keep it separate from the identity of the DRAM controller that currently stores a page. Add `topology_rom` and `mem_affinity_counters` so firmware can describe physical cores, harts, cache sharing, memory ranges, and domain distances accurately through the selected device-tree or ACPI path.

Reserve request/response resources across each hierarchy boundary. A routing deadlock proof for the mesh does not prove that global and local directory queues cannot wait cyclically. Extend the dependency graph to include directory entries, acknowledgement aggregation, dirty writeback, and remote completion buffers. Remote AMOs and locks need a single defined serialization point; local fast paths must not create a second one.

Linux experiments use first-touch placement, CPU affinity, interleaving, and migration. Changing an allocation policy does not automatically move every existing page. A page-migration exercise must coordinate access exclusion or migration entries, retrieve the latest coherent bytes, update mappings, complete the required TLB invalidations, and retire old storage safely. Copying stale DRAM while another domain owns dirty data is incorrect. Device mappings and accelerator users need equivalent coordination once CPU23 and CPU24 are present.

## Work the migration decision

If a page will receive N future accesses, moving it is attractive only when the saved access cost exceeds migration, synchronization, and cache disruption costs. Estimate those terms from measured local/remote latency and copied bytes; do not migrate merely because one remote miss occurred. A producer and consumer on opposite domains may benefit more from moving a thread or changing ownership layout than from repeatedly moving their shared page.

Measure local versus remote accesses, cache-to-cache ownership transfers, interdomain bytes, directory occupancy, remote lock latency, p95/p99 application latency, and migration frequency. Sweep domain size, home placement, and page policy while reporting total cache and memory-controller resources. Include a phase-changing workload that makes eager migration oscillate and an interleaved bandwidth workload that benefits from distributing traffic.

## Exit gate

Require the same per-location data and permission invariants as CPU18 at both hierarchy levels, full RVWMO and atomics coverage, correct topology enumeration, and bounded progress under declared delivery assumptions. Demonstrate remote dirty-owner reads, concurrent writers, directory eviction, page migration, and reset during remote transactions. Unsupported hot removal is an explicit limitation, not a successful deletion of a domain with dirty lines. Promote only after the hierarchical protocol model and the Linux placement experiments agree on both correctness and observed locality.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
