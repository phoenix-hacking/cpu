# CPU19 wave map

| Wave | Scenarios | Evidence |
|---|---|---|
| 1 | V001, V002, V008 | Ordered pairs and message types, native UVM cross, framing and endpoint errors |
| 2 | V003, V004, V005, V006, V010, V012 | Credit conservation, arbitration, tail handoff, blocking, wrapped IDs and four deliberate RTL faults |
| 3 | V007, V009, V011, G001 | Saturation with real homes, live retraining, 32-hart applications, controller proof and two early kernel boots |

## Trace an obligation

* **V007** uses the [pressure bench](verification/wave3/cpu19_pressure_tb.sv). For each message kind the checker requires a launch during simultaneous request saturation, an outstanding home job and a blocked grant. The scoreboard independently models memory at home acceptance.
* **V009** uses the [retrain bench](verification/wave3/cpu19_restart_tb.sv) and [controller properties](verification/wave3/retrain_formal.sv). It checks six phases, both asymmetric training orders, every directed edge and VC, then repeats the low ID after rotation.
* **V011** combines the [synthetic source](tb/cpu19_tb.sv) with the [32-hart program](tb/cpu19_system_tb.sv). Replay the hotspot with `obj_dir/system/sim +SEED=19 +PATTERN=2 +GAP=1` after building the system. Use `+PATTERN=1 +SEED=73 +GAP=1 +TURN=120` for the live application retrain.
* **G001** includes [local inherited workloads](verification/wave3/cpu19_inherited_tb.sv), ordered atomics, the live application retrain, the bounded controller proof and the [kernel monitor](verification/kernel/cpu19_kernel_tb.sv). Reproduction instructions are in the [lesson](README.md).

The [requirements](verification/requirements.json) retain all mandatory crosses. The [first two waves](verification/results.json) and [third wave](verification/graduation.json) have separate source and measurement checks. A stage pass applies to the [declared configuration](contract.md).
