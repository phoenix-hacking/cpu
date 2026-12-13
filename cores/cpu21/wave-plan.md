# CPU21 wave plan

| Wave | Work | Exit evidence |
|---|---|---|
| 1 | Address map, timing guard, refresh and split transfers | Exhaustive inverse mapping of the aperture for three maps, command probes on 16 rank/bank positions, and masked write/read pairs at every address-field boundary |
| 2 | Concurrent channels, queue ownership, policy and processor execution | Matched traffic sweeps, pressure, live drain, UVM command cross, four rejected RTL mutants and four 32-tile program runs |
| 3 | Coherent hierarchy and graduation | The [64-hart program](validation.md) and [G001](graduation/README.md) passed. CPU20-derived homes, shared translation, live retraining and two 32-hart early kernel runs use the timed controller |

All 12 stage scenarios and G001 passed for the declared profiles. See the [contract](contract.md) and [validation record](validation.md) for the exact operating envelope.
