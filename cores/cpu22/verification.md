# CPU22 verification plan

The [finite campaign](validation.md) covers the twelve original scenarios below and the inherited G001 gate. The [implementation contract](contract.md) identifies which combinations exist in this implementation. The [measured transcripts](verification/results.json) include native UVM bins, workload counters, failed mutations, formal outcomes and kernel observations. Run `make report CPU=22` from the repository root to verify the records.

## Environment and observation

The UVM sequence coordinates all eight request ports, a monitor publishes handshakes over an analysis port, and a subscriber checks identity and atomic serialization. The directed SystemVerilog driver independently controls probe service, aggregate returns, completion readiness, permissions and placement. The CPU runs observe instruction retirement and memory events. Separate tests cover migration and kernel allocation policies.

The line and byte model tracks the requester, home, owner, hart, epoch and transaction across all outstanding work. Separate ledgers track private probes and aggregate acknowledgements. The controller monitor reconstructs DRAM timing and contents from commands. The topology tests check the ROM and the device tree against the same four-node contract.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU22-V001 | Create readers in several domains, then request exclusive ownership from another. | Global/domain and local/agent sharer models preserve all live copies and grant write permission only after complete invalidation. | One/many local sharers × one/many domains × requester/home relation. |
| CPU22-V002 | Read a line whose requester, home, and dirty owner are all different domains. | Latest-version data model rejects stale DRAM or wrong-owner data; exactly one coherent response completes the request. | All identity permutations × direct/forwarded data route × dirty-byte patterns. |
| CPU22-V003 | Issue simultaneous remote writers while a local read transition is active. | Global serialization oracle checks a unique per-line ownership order and no conflicting permissions. | Writer domains × local transient phase × ack/data reordering × retry path. |
| CPU22-V004 | Replace local and global directory entries with live copies or transactions. | Tracking-conservation property requires completed recall or retained metadata; no false-negative sharer transition. | Hierarchy level × clean/dirty × active/inactive entry × recall backpressure. |
| CPU22-V005 | Sweep home and memory-controller mappings across domain boundaries. | Independent address/topology model checks unique authority, correct destination, and preserved full transaction identity. | All home/controller pairs × boundary addresses × remapped page × hash collision. |
| CPU22-V006 | Migrate pages while readers, dirty writers, and TLB misses are active. | Page/version oracle verifies coherent copy, access exclusion, mapping update, shootdown completion, and safe old-page reuse. | Dirty-owner domain × migration phase × late walk/response × permission change. |
| CPU22-V007 | Run remote lock, AMO, LR/SC and cross-address RVWMO litmus tests. | Architectural memory-order oracle checks allowed outcomes and one AMO linearization despite hierarchical forwarding. | Domain distance × acquire/release/fence × false sharing × sibling-hart contender. |
| CPU22-V008 | Boot with the declared core/hart/cache/domain topology and vary allocation policy. | Topology scoreboard compares enumerated resources and address ranges; placement observations match selected policy semantics. | Local/interleave/bind policy × first touch × existing/new page × every domain. |
| CPU22-V009 | Fill local/global transaction and network queues simultaneously. | Combined dependency obligations and bounded-service watchdog check that probes, data and aggregate acknowledgements can progress. | Every hierarchy queue full × each return-message class × remote writeback. |
| CPU22-V010 | Reset the system or perform an explicitly supported quiesced domain reset. | Dirty-data/reset ledger resolves every accepted transaction; unsupported live removal must be rejected. | Reset scope × remote dirty owner × partial ack aggregation × late epoch response. |
| CPU22-V011 | Measure fixed placement and migration on stable and phase-changing workloads. | Passive counters independently compute locality, remote bytes, migration count, and latency; completion data remains identical. | Locality ratio × domain size × migration threshold × oscillating/stable phase. |
| CPU22-V012 | Mutate a global sharer bit, early aggregate ack, home-map field, and migration shootdown check. | Permission, acknowledgement, routing, and stale-mapping checkers each detect their corresponding mutation. | Every mutation caught at reduced and reference topology sizes with preserved trace. |

## Closure and evidence

Close both directory levels, all requester/home/owner identity relationships, aggregation races, and migration/invalidation ordering. Record topology and Linux NUMA evidence. State progress assumptions and unsupported reset/hot-remove combinations rather than excluding them silently.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
