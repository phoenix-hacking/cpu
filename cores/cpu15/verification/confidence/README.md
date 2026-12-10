# Integrated confidence, capacity, and threshold qualification

This campaign executes `cpu15_policy_core` with real RISC-V instructions and
independent architectural, coherent-store, and committed predictor-history
models. The nine hardware configurations are predictor capacities 1, 4, and
16 crossed with two-bit confidence thresholds 1, 2, and 3. Each configuration
runs seeds 1 and 42 on the six-wide core. Changing a parameter changes the
instantiated production table and eligibility comparison.

Each execution has 52 architectural loads: insertion and training through all
four confidence levels; saturation; a real 7-to-9 value mismatch and replay;
a distinct-PC hash collision and replacement in both directions; two software
domain transitions; four disabled loads with no training; re-enable; and a
read-only CSR invalidation. An independent full-tag table predicts every
lookup, confidence, eligibility and training event. A sequential SV ISA model
checks every retired record. Physical stores require independent architectural
authorization and cannot escape an unresolved predicted value. Actual operand
capture verifies the full prediction owner and value.

The negative build changes the production saturating increment into a wrapping
increment. It must fail specifically at `CPU15_CONF_CONFIDENCE` in the
independent history checker. Production assertions or generic failure do not
count as this negative.

```sh
python3 cores/cpu15/verification/confidence/run.py run --jobs 1
python3 cores/cpu15/verification/confidence/run.py validate
```

The certificate binds source bytes, manifest, pinned tool identity, compile
commands, binary, each seed, logs, semantic outcomes, and the exact mutant.
Validation re-extracts the bounded artifact archive and independently reparses
all outcomes. It is archive revalidation rather than a new execution.
Compilation uses a workspace-specific temporary directory under `/tmp`, then
copies the executed ELF into the recorded build tree. The exact generation and
link commands are bound by the receipt. Only regenerable compiler intermediates
are removed. Optimized generated simulation code uses `-O1`; this changes host
simulation speed, not the elaborated RTL configuration.

The selected parameter product is finite; it does not qualify every legal
power-of-two capacity or every prior CPU15 configuration. Runahead is disabled
here so confidence behavior is not hidden by admission interactions. Other
campaigns qualify its integration. Complete curriculum graduation remains
subject to the original requirements and cumulative software/physical gates.
