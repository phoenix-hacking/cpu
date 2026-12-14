# CPU5 required checker failures

CPU05-G003 requires the original stage plan's word sign-extension, stale TLB
permission and FP rounding-bit controls. The first two are revalidated from
their unchanged second-batch RTL mutants, commands, binary identities and raw
logs. They are not represented as newly executed simulations.

The new control compiles a retained copy of `cpu05_fp_execute.sv` with one
change: for an inexact FP result it flips the least significant result bit.
The unchanged independent checker reads the pinned Berkeley TestFloat/SoftFloat
corpus and must reject the wrong rounded result at `FP mismatch`. A separately
built production configuration must pass all 17,856 corpus vectors and the
existing hand-derived semantic cases. The mutation never alters production RTL.

The three recorded cells count required checker outcomes. No negative run
contributes functional or architectural coverage. Exact fatal, exit status,
source substitution, complete compiler command and raw output are validated;
an unrelated crash is not accepted as successful fault detection.

```sh
python3 tools/cpu05-backlog3-controls.py run --verilator /path/to/verilator --jobs 1
python3 tools/cpu05-backlog3-controls.py check
python3 tools/cpu05-backlog3-controls.py self-test
```
