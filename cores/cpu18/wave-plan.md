# CPU18 wave plan

| Wave | Requirements | Exit evidence |
|---|---|---|
| 1 · Topology and ownership | V001, V003, V010 | Eight real SMT2 tiles execute one program across all 16 hart IDs. Independent SystemVerilog agents check bytes, permissions, both transfer paths and both home maps. UVM checks transaction identity and a native four-way cross. |
| 2 · Concurrent protocol traffic | V002, V004, V005, V006, V007, V011, V012 | Both scales exercise independent data and acknowledgement arrivals, eviction races, saturated endpoints, obsolete responses, finite ID exhaustion, LLC data removal and metadata recall. Fault builds must trip their designated checkers. |
| 3 · Architectural and platform qualification | V008, V009, G001 | Both mappings pass ordered RMW, LR/SC interference, interrupt, load replay and restart tests. The 16-hart kernel probe, inherited programs, stress measurements, bounded endpoint proof and fault builds pass. |

## Reproduce a wave

Run `make wave1 CPU=18`, `make wave2 CPU=18` or `make wave3 CPU=18` from the repository root for cumulative simulation and, in the third wave, endpoint SAT. The separate kernel sweep requires a Linux source archive. [Qualification](validation.md#reproduction-and-limits) rebuilds and compares both records, then runs the inherited archive checks.

For the exact limits, see the [scenario table](verification.md), [reset and memory contract](contract.md) and [measured results](validation.md). The final gate covers early kernel entry only.
