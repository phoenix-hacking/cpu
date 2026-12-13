# CPU21 wave plan

| Wave | Work | Exit evidence |
|---|---|---|
| 1 | Address map, timing guard, refresh and split transfers | Exhaustive inverse mapping of the aperture for three maps, command probes on 16 rank/bank positions, and masked write/read pairs at every address-field boundary |
| 2 | Concurrent channels, queue ownership, policy and processor execution | Matched traffic sweeps, pressure, live drain, UVM command cross, four rejected RTL mutants and four 32-tile program runs |
| 3 | Coherent hierarchy and graduation | The coherent program, live traffic, bank checks and separate early kernel entry passed. The inherited qualification and broader platform obligations in [G001](verification/requirements.json) are open |

The first two waves are finite implementation milestones. They leave the broader stage assessment open. See the [contract](contract.md) and [validation record](validation.md) for the exact operating envelope.
