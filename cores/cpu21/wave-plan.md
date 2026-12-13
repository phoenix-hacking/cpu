# CPU21 wave plan

| Wave | Work | Exit evidence |
|---|---|---|
| 1 | Address map, timing guard, refresh and split transfers | Exhaustive inverse mapping of the aperture for three maps, command probes on 16 rank/bank positions, and masked write/read pairs at every address-field boundary |
| 2 | Concurrent channels, queue ownership, policy and processor execution | Matched traffic sweeps, pressure, live drain, UVM command cross, four rejected RTL mutants and four 32-tile program runs |
| 3 | Coherent hierarchy and graduation | Integrate the published CPU19/20 contracts, requalify inherited behavior, close the remaining [requirements](verification/requirements.json), add bank-state proofs and run a kernel-only workload |

The first two waves are finite implementation milestones. They leave the broader stage assessment open. See the [contract](contract.md) and [validation record](validation.md) for the exact operating envelope.
