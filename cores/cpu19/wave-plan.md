# CPU19 wave plan

| Wave | Scenarios | Evidence |
|---|---|---|
| 1 | V001, V002, V008 | All ordered pairs and classes, native UVM cross, exact framing and rejection under backpressure |
| 2 | V003, V004, V005, V006, V010, V012 | Credit conservation, arbitration and handoff, blocking comparison, wrapped IDs and four isolated fault builds |
| 3 | V007, V009, V011, G001 | Open. The 32-hart executable and synthetic load sweep provide starting points. |

## Remaining qualification

1. **V007** needs directed simultaneous request saturation, outstanding dirty probes and stalled responses. Exercise evictions, independent acknowledgement and writeback traffic, interrupts and page-table walks. Bound service in the combined protocol and network graph.
2. **V009** needs a coordinated retrain interface, live packet and credit ownership checks at each phase, and late traffic rejection when readiness is asymmetric. Today only cold startup is supported.
3. **V011** needs a sustained coherent application load sweep alongside the synthetic patterns. Record per-link and per-source utilization, fairness, tail latency, occupancy, queue growth and drain across the saturation region. Add fixed-budget architectural comparisons.
4. **G001** requires the remaining CPU18 architectural operations and platform, inherited tests, proof obligations and 32-hart early Linux kernel qualification. The present machine-mode workload uses a 4 KiB data page and immutable instruction ROM.

The [ledger](verification/requirements.json) retains every original mandatory cross. Graduation stays open even when all cells in [the two-wave archive](verification/results.json) pass.
