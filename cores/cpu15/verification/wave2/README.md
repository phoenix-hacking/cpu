# CPU15 integration and runahead foundations

This milestone connects the existing value predictor and validation tracker to
an actual CPU14-derived RISC-V core, and implements four standalone runahead
components. Acceptance requires the current `evidence.json` and
`evidence-run.zip` to pass the independent validator. Source files, a local pilot,
or a completed build alone do not establish that result.

The original CPU15-V001–V012 and CPU15-G001 obligations remain open. The
[original stage contract](../../verification.md) and
[requirements register](../requirements.json) remain normative. This milestone
does not measure a percentage of total implementation effort or graduate CPU15.

## Implemented paths

The [integration contract](../../rtl/integrated/README.md) defines the supported
real-core path: one aligned cacheable integer head-load prediction, full 280-bit
ownership, speculative source delivery, actual memory-result and revocable LSQ
order validation, a physical store-request barrier, real retirement training,
inclusive replay, and failed-instance prediction suppression. The production
core supports widths four and six. Prediction is currently confined to a single
hart, fixed domain zero and centralized delivery; other supported configurations
use the ordinary path.

The [integrated execution plan](integrated-testplan.md) describes programs and
independent architectural, ownership and coherent-memory observations. A real
coherent peer supplies the ordering-violation case. A guess cannot stand in for
an actual load completion, accepted execution result or architectural store.

The [runahead contract](../runahead/contract.md) and
[component test plan](../runahead/testplan.md) cover the actual checkpoint and
restore controller, dependency poison map/datapath, byte-valid temporary stores,
and trigger/demand/exploration credit ledger. These modules are not yet connected
to CPU15's architectural execution, memory adapter and checkpoint reconstruction.
Their pseudo-retirement, temporary-byte and credit observations are component
events, not architectural instruction counts or memory-level parallelism results.

## Campaign and preservation

`sources.json` declares the exact compiled order, finite configurations, seeds,
positive observations, native functional-bin inventories, real RTL mutations and
strict production lint configurations. `coverage-inventory.json` binds every
expected ordinary, ignored and illegal bin identity, including expanded array
bins and crosses; a matching count with different identities is rejected.
Native tests use the pinned Verilator
toolchain with assertions and `--coverage-user`. Only actual SystemVerilog
functional covergroup counters earn coverage credit. This campaign does not
claim line/toggle coverage or a new complete UVM integration environment; the
previously qualified UVM foundation and the original full-stage requirements
remain intact.

`prepare_inherited.py` mechanically derives a prediction-disabled CPU15 top from
the original CPU14 qualification test. It preserves the original instruction
programs, independent models and acceptance conditions. Its only adaptations
rename the top and core, tie prediction off, expose an execution identity and
sample functional coverage after completed original cases. The runner checks
the original SHA and regenerates the expected text before accepting execution.
This is a defined inherited-path regression, not a claim to have rerun every
CPU01–CPU14 suite on CPU15.

The existing CPU14 and CPU15 wave-one files and evidence are immutable inputs.
The runner verifies the full CPU14 protected-input set and independently
revalidates the published CPU15 wave-one archive. New RTL lives below
`rtl/integrated/` and `rtl/runahead/` so the original component source inventory
remains unchanged.

## Reproduction

Run these commands from the repository root after installing the pinned tools:

```sh
sh tools/bootstrap-cpu14-wave3.sh
sh cores/cpu14/verification/formal/bootstrap.sh
python3 cores/cpu15/verification/wave2/run.py run --jobs 2
python3 cores/cpu15/verification/wave2/run.py validate
python3 cores/cpu15/verification/wave2/test_runner.py
python3 cores/cpu15/verification/wave2/test_archive.py
python3 cores/cpu15/verification/formal-wave2/test_archive.py
```

`test --only <build-name>` executes one native partition. `build --only
<build-name>` compiles it without assigning execution credit. These operations
reuse a binary only when its exact sources, parameters, mutation, tool identity,
commands and output bytes match the recorded build.

`validate` extracts the published archive to a fresh location, rederives every
receipt and coverage observation, verifies the embedded bounded-formal
contribution and rejects missing or additional declared executions. It does not
execute archived binaries. Same-binary seeds must have identical native counter
inventories; all declared ordinary bins must be hit and illegal bins must remain
zero. Negative runs must terminate at their exact independent checker without a
positive completion and receive no functional-coverage credit.

The envelope controls and actual-archive corruption controls are checks of the
qualification software. They are not RTL simulation, formal properties or
additional processor coverage. Recorded hashes provide reproducibility and
consistency checks, not an external cryptographic attestation of execution.

## Remaining stage work

Full runahead integration, complete original consumer/validation and ordering
products, all coincident recovery events, full reset/epoch lifetime and domain
control, actual cache/MSHR progress, the four architectural ablations, cumulative
inherited regressions and original proof/graduation obligations remain. The
separate bounded-formal contribution states its exact reduced configurations,
assumptions and finite bounds. Neither component progress nor passing a finite
program suite proves whole-processor correctness.
