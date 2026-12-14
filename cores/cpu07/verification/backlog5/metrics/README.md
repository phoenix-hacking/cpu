# Separate CPU7 mechanism measurements

The actual predictor-unit workload is replayed with its original independently checked predictor model. A mechanically derived copy adds only cumulative observation counters and a final report. It preserves every original stimulus and assertion; the checker requires exactly the existing observed interaction cells. Branch-direction misses use all matching conditional-branch resolutions as the denominator. Target misses use matching resolutions where both prediction and actual outcome are taken, matching the production target-miss counter definition. Both numerators must be nonzero. These rates describe the finite predictor-unit workload and are not claimed as application rates.

IPC and lane utilization are derived separately from the validated architectural-width experiment. The reported 140 events comprise 139 hart-zero instructions and one parked hart-one instruction; the per-hart IPC uses the exact 139 event records in hart zero's trace and that hart's cycle count. The number of retirement groups is instructions minus dual-retirement pairs. We report each retirement lane's events per cycle and the fraction of retirement groups occupying lane one. This is retirement occupancy, not front-end fetch bandwidth. Independent and RAW-dependent programs retain the same normalized architectural traces at one and two lanes.

```
python tools/cpu07-backlog5-metrics.py run
python tools/cpu07-backlog5-metrics.py check
python tools/cpu07-backlog5-metrics.py self-test
```

The portable checks require only Python and retained source/command-bound logs; execution requires the pinned Verilator toolchain. No old bench, trace, validator or result is edited.
