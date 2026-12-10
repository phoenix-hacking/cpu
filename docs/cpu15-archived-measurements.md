# CPU15 archived mechanism comparison

These are measurements from the previously accepted wave-three archive. The report checks the exact current source hashes, certificate, archive, and raw log bytes; it performs **zero new simulations**.

Each ablation uses the same 61 retired architectural records and 11 coherent stores. The synthetic provider holds the trigger for approximately 2,000 cycles. This finite stress program is a correctness workload, not a representative application benchmark. Lower cycle counts are better.

| Width | Seed | Mechanisms | Cycles | Change from baseline | Physical reads | Pseudo-instructions |
| ---: | ---: | --- | ---: | ---: | ---: | ---: |
| 4 | 1 | baseline | 3,935 | +0.00% | 51 | 0 |
| 4 | 1 | value | 4,029 | +2.39% | 54 | 0 |
| 4 | 1 | runahead | 4,004 | +1.75% | 83 | 24 |
| 4 | 1 | both | 4,113 | +4.52% | 87 | 24 |
| 4 | 42 | baseline | 3,870 | +0.00% | 50 | 0 |
| 4 | 42 | value | 4,011 | +3.64% | 54 | 0 |
| 4 | 42 | runahead | 3,964 | +2.43% | 83 | 24 |
| 4 | 42 | both | 4,090 | +5.68% | 87 | 24 |
| 6 | 1 | baseline | 3,935 | +0.00% | 51 | 0 |
| 6 | 1 | value | 4,029 | +2.39% | 54 | 0 |
| 6 | 1 | runahead | 4,004 | +1.75% | 83 | 24 |
| 6 | 1 | both | 4,113 | +4.52% | 87 | 24 |
| 6 | 42 | baseline | 3,870 | +0.00% | 50 | 0 |
| 6 | 42 | value | 4,011 | +3.64% | 54 | 0 |
| 6 | 42 | runahead | 3,964 | +2.43% | 83 | 24 |
| 6 | 42 | both | 4,090 | +5.68% | 87 | 24 |

The tested mechanisms increase execution time on this program. In particular, a deliberately wrong value prediction must replay, and runahead executes extra instructions and memory requests. These archived measurements must not be presented as a speedup.

The old test compares each enabled architectural trace with the disabled trace and a separate RV64 interpreter. Counts for accepted cache fills are available in the archive, but it did not measure useful/late/useless classification, cache pollution, toggle activity, energy, area, or clock frequency. Those quantities remain unmeasured; an accepted fill is not automatically a useful fill.

New policy-core tests have separate evidence. Reusing this archive preserves the measurement for its exact old RTL; it does not silently relabel it as a performance measurement of a changed core.

Reproduce this report without rerunning RTL:

```sh
python3 tools/cpu15-archived-summary.py
```

Source: `cores/cpu15/verification/wave3/evidence.json` and `evidence-run.zip`.
