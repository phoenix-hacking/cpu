# CPU22 hardware and software contract

## What the system contains

The reference configuration has four domains, 16 physical tiles per domain and two hardware threads per tile. Hart `h` belongs to tile `h / 2` and domain `h / (T / 2)` using integer division. The RTL accepts 4, 8, 16, 32 or 64 tiles. The measured configurations are 4, 8 and 64. All handshakes use one clock. The integration boundary supplies reset, time, commit readiness, interrupt levels, immutable instruction words and DRAM return beats.

| Resource | Implementation and limits |
|---|---|
| System | [cpu22_system](rtl/cpu22_system.sv) instantiates the local SMT2 processor, shared translation, four homes and four dual-channel CPU21 controllers. Each hart has four retirement trace slots. |
| Memory | 16 MiB architectural PA range from `0x80000000` through `0x80ffffff`. Four contiguous 4 MiB windows. Each controller reserves a 16 MiB backing array to permit any page to move to it. Total physical provision is 64 MiB. |
| Placement | Default controller and home use PA bits 23 and 22. With HASH enabled only the home XORs these with bits 5 and 4. The 16-entry associative page table overrides the controller and write permission for 4 KiB pages. The home stays fixed. |
| Directory | Four homes, each with four sets and four RRIP ways. Each of the 64 inclusive slots covers 16 bytes. The set index uses bits 7 and 6. Each slot has four participation bits and each local directory tracks one bit per tile in its domain. |
| Data | A home holds clean data and each local directory can hold the unique modified copy. Shared readers use the home copy. A tile token summarizes both siblings. There is no additional private clean-data hit path. |
| Fabric | Each tile has one admission slot and one held completion. A home serializes one request at a time. Remote requests add a routing stage. The four homes can work concurrently. Local probe state and aggregate returns have reserved capacity. |
| Firmware | [Topology ROM](rtl/cpu22_topology_rom.sv) and [device-tree generator](kernel/topology.py) encode core, hart, node, memory range and distances of 10 and 20. CPU affinity follows the physical hart ID. |
| Controller | [Controller adapter](rtl/cpu22_controllers.sv) arbitrates four home ports and a copy port. It checks the saved producer, destination, epoch and 24-bit serial on return. One outstanding transfer per producer prevents reuse before completion. The attached controller must issue exactly one response per admitted transfer. |

The [source map](verification/origins.json) identifies the CPU21 graduation inputs. Of 85 RTL files, 68 are byte-identical local copies, eight adapt tile identity, translation flush or memory ordering, and nine implement CPU22. The system replaces the CPU21 mesh with a direct domain fabric and uses RRIP without the optional adaptive prefetch path. CPU21 mesh retraining remains covered by its own archive. Standalone builds never read RTL from a different CPU folder.

## Authority and ordering

1. A tile submits a request including its hart, epoch, ticket and local ID. The fabric retains that identity through the response handshake. A home arbitrates pending requests round-robin. It records the source, home, controller and map generation.
2. A read of dirty data requests the current version from its owner. The local directory returns that version with its acknowledgement. The home waits for every required response. A writer first recalls all copies, including any held by its own domain.
3. A local probe processes one owed tile per service opportunity. An aggregate acknowledgement can fire only when its private debt is empty. The home retains the slot and its payload until global debt clears. A victim is recalled and any modified data written back before slot reuse.
4. The INSTALL event is the linearization point. Failed requests leave data and permissions unchanged. Successful writes invalidate matching line reservations. An LR records the address and size per hart. An SC consumes that reservation, including on failure. Trap and return notifications clear reservations.
5. Every committed write address is visible to each speculative load queue. Replacing a clean directory slot changes no data. Separating these events prevents repeated eviction-driven load replay at 128 harts. The instruction port assumes an immutable image. Data and page-table traffic use the coherent fabric.

The implementation serializes contending writers by queueing them. It combines dirty data and aggregate acknowledgement on one transfer. There is no independent data-first path, negative acknowledgement packet or independently evictable local tag. In this protocol the reachable reorderings are between domains, between private probe steps and across stalled completions. Retries occur at admission and through failed SC. These restrictions matter when interpreting V003 and V004.

## Page movement, recovery and progress

The processor wrapper latches an accepted management command. It blocks new dispatch and allows already issued work to drain. Once all tiles and transport are quiet, a registered submission closes fabric admission. The standalone fabric can accept management while data requests are outstanding and drains them first.

The manager recalls every occupied slot and completes dirty writebacks. For a change of controller it reads and writes 256 ordered lines using disjoint backing slots at the same PA. It then requests translation invalidation on every tile. Only matching-generation acknowledgements clear debt. After the last one, it publishes the new map and increments the generation. A read-only change uses the same barrier. A stale copy at the old controller is unreachable and is overwritten before that controller can serve the page again. The design does not compact backing storage. A full table rejects a new mapping and generation 65535 rejects further commands until cold initialization.

Warm restart is a coordinated fabric drain, directory cleanout, reservation clear and translation invalidation. It retains the page map and architectural state. Cold reset assumes initialized external memory and a stopped system. A live domain removal is rejected. There is no hot unplug, destructive reset with outstanding work, cross-clock transfer, I/O coherence or independent controller reset in this contract.

A pending request waits for a home. That home can wait on reserved probe service, a return or a controller transfer. None requires allocating a new request slot. Controller returns have a dedicated consumer. A completed request releases the home even if the requesting tile holds its response. An owed domain with intermittent readiness keeps the service turn until it can advance. This avoids phase-lock with a periodic stall. The copy engine begins only after normal demand drains.

Progress assumes clocks run, processors may commit, probes and replies eventually advance, and controllers and shootdowns complete. The finite stress schedule restores all response and probe opportunities at least every seventh cycle outside directed holds. The bench uses a 16,000-cycle request watchdog. The formal check covers local safety for 13 steps. Global unbounded liveness, complete RVWMO conformance, production PPA and physical signoff remain outside this evidence.
