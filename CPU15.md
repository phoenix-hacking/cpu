# CPU15 — value prediction and architectural runahead

> The [standalone core](cores/cpu15/standalone.md) and its [current validation](cores/cpu15/standalone-validation.md) supersede the build instructions below. The following historical results remain specific to their original revisions.

CPU15 has executable SystemVerilog value prediction, real dependent consumers,
precise validation/replay, and architectural runahead. The current additive core
is `cpu15_closure_core` in [`cores/cpu15/rtl/closure`](cores/cpu15/rtl/closure).
This update adds machine software controls, domain ownership and counters, and
extends the missing consumer and repeated-reset interactions.

**The original full curriculum graduation remains open.** The
[requirement audit](docs/cpu15-requirement-audit.md) identifies the remaining
obligations individually. The older README and requirement register are kept
unchanged because they are inputs bound to accepted historical evidence; this
page is the current implementation entry point. A passing finite campaign is
not a claim of complete functional coverage, unrestricted hardware, or physical
signoff.

## What the implementation does

A trained PC/domain-tagged predictor supplies a guessed value to a real scalar
load's dependents. The actual load still executes. True retirement requires
both correct data and legal memory ordering, and physical store formation is
blocked while the prediction remains unresolved. Failed predictions recover
conservatively by canceling the load and younger work and retrying the failed
instance without prediction. This implementation does not preserve unrelated
younger work through selective dependent replay.

Runahead captures all 32 committed integer and 32 floating-point registers,
executes a separate bounded RV64 explorer, propagates invalid-value ancestry,
communicates through temporary byte-valid stores, reserves demand memory
capacity, drains outstanding exploratory responses, restores architectural
state and retries normal execution. Exploratory writes never enter
architectural memory, and pseudo-retirement never increments `minstret`.
The existing bare-machine, single-hart and instruction-subset restrictions
remain documented in the [runahead contract](cores/cpu15/rtl/runahead_integrated/README.md).

The new [machine policy interface](cores/cpu15/rtl/closure/policy-contract.md)
provides commit-only `mvaluectl` and `mvaluedomain` CSRs and twelve read-only
counters. Machine software can disable either mechanism and sanitize predictor
history on a domain transition. S/U accesses are rejected. External enable
inputs remain upper bounds. Cache timing effects are not erased by a predictor
flush.

## Verification without rerunning finished work

The accepted wave-one, wave-two and wave-three archives are reused. Their
original sources remain byte-identical. The new runner validates archive and
source identities before using those results; it does not rerun them.

The new [campaign](cores/cpu15/verification/closure) covers only missing or
changed behavior:

- Privileged policy, committed-domain training, read/write semantics, denied
  accesses, same-value sanitation, PMU mapping, and parameter boundaries.
- Twelve additional value/outcome/consumer-timing cells. Four already completed
  early-consumer cells are explicitly excluded and retain their archived
  evidence. The new tests include direct store-data consumption and cancellation
  when wrong-value validation precedes delayed consumption.
- Repeated full-core warm resets across reachable controller states and
  transport occupancies, with an independently maintained memory provider and
  architectural restart checks.

The final `evidence.json` and `evidence-run.zip` identify the exact accepted
source, toolchain, build, executions, logs, coverage and mutation outcomes.
Successful compilation by itself supplies no execution credit.

```sh
# Validate saved old and new evidence, without simulation.
make -C cores/cpu15/verification/closure validate

# Inspect the new partitions or explicitly execute one new partition.
python3 cores/cpu15/verification/closure/run.py inventory
make -C cores/cpu15/verification/closure test ONLY=consumers-6 JOBS=2

# Recreate the existing performance summary, without simulation.
make -C cores/cpu15/verification/closure report
```

## Measurements and limits

The [archived four-way comparison](docs/cpu15-archived-measurements.md) retains
baseline, value-only, runahead-only and combined measurements for both widths
and both recorded seeds. The mechanisms slow this finite stress workload down;
no speedup is claimed. Counts of accepted cache fills do not measure useful
prefetches, pollution, energy, or physical timing.

The [original verification contract](cores/cpu15/verification.md) and
[requirement audit](docs/cpu15-requirement-audit.md) remain the full acceptance
standard. In particular, source preservation and finite new checks are not
substitutes for all cumulative inherited integration, unrestricted recovery and
rollover products, measured utility/physical studies, or selective replay.
