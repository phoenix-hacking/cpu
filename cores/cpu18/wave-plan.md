# CPU18 wave plan

| Wave | Requirements | Exit evidence |
|---|---|---|
| 1 · Topology and ownership | V001, V003, V010 | Eight real SMT2 tiles execute one program across all 16 hart IDs. Independent SystemVerilog agents check bytes, permissions, both transfer paths and both home maps. UVM checks transaction identity and a native four-way cross. |
| 2 · Concurrent protocol traffic | V002, V004, V005, V006, V007, V011, V012 | Both scales exercise independent data and acknowledgement arrivals, eviction races, saturated endpoints, obsolete responses, finite ID exhaustion, LLC data removal and metadata recall. Fault builds must trip their designated checkers. |
| 3 · Architectural and platform qualification | V008, V009, G001 | Open. Each remaining row requires new executable evidence and an updated contract. |

## Remaining work in dependency order

1. Extend the tile bridge and home serialization path for AMOs, LR/SC, reservations and interference from sibling harts. Check RVWMO outcomes, acquire/release, fences and replay using an independent allowed-outcome oracle.
2. Define a reset protocol that accounts for all accepted operations, dirty bytes, stalled responses and late packets. Inject reset at every transient phase. Keep unsupported hot removal explicit.
3. Expand the platform for cumulative scalar, floating-point, vector, supervisor and SMP workloads. Verify the eight-core, sixteen-hart topology through Linux kernel entry. Compare private, read-shared, migrating, false-sharing and lock traffic with controlled directory capacity, mapping and concurrency sweeps. Complete the inherited verification, measurement and proof obligations before graduation.

The [scenario table](verification.md) remains the full target. The [results](validation.md) cover the first two waves. A successful early kernel boot on CPU17 does not qualify CPU18.
