# CPU15 scoped architectural runahead integration

This additive campaign qualifies the new core and exploration engine declared in
`sources.json`. Acceptance requires the exact current `evidence.json` and
`evidence-run.zip` to pass independent validation. Source files, generated C++, a
successful build or an unqualified pilot log do not establish execution credit.

The original CPU15-V001–V012 and CPU15-G001 obligations remain open. The
[original stage contract](../../verification.md) and
[requirements register](../requirements.json) remain normative. This scoped
milestone does not assign a completion percentage or graduate CPU15.

## Execution and independent observations

The [integrated test plan](integrated-testplan.md) defines the finite program
campaign, independent architectural/checkpoint/poison/temporary-byte models and
explicit source-to-consumer boundaries. Four mechanism ablations use identical
architectural programs. Only actual accepted program execution and observed
transport events earn credit; pseudo-retirement is never an architectural
instruction count. Exploratory memory operations are reads, and temporary stores
must not affect architectural memory.

The native manifest fixes compiled source order, supported parameters, seeds,
required result metrics, exact independent negative checkers, real compiled RTL
mutation expressions and strict production lint. Each positive build runs seeds
1 and 42. The pinned Verilator toolchain enables assertions and native
`--coverage-user`. The few testbench-only warning exclusions are recorded in the
exact recipe; production lint has no warning exclusions.

`coverage-inventory.json` binds every full expected ordinary, ignored and illegal
functional-bin identity. Counts alone do not identify a covergroup inventory.
All ordinary bins must be hit, illegal bins must remain zero, and the two runs of
the same binary must have identical complete native counter inventories. The
campaign makes no line/toggle or new complete UVM-stage claim.

The additional `inherited-disabled` partition mechanically derives its testbench
from the qualified wave-two inherited test. Only the top/core names, execution
envelope and explicit disabled/unused runahead ports change. Every original
program, independent model and acceptance condition is preserved. The runner
reconstructs that transformation before accepting evidence. Its two seeds check
the original 36 cases on the new core, including the changed transport/reset
path. This is a defined inherited-path regression, not the complete cumulative
CPU01–CPU14 suite.

Two further inherited-prediction partitions run the unchanged ten-case wave-two
programs and checks on the new four- and six-wide cores with runahead disabled.
The exact mechanical adaptation changes only the top/core names, added disabled
ports and execution envelope. These executions re-establish the earlier actual
predicted ALU/branch/address consumers, mismatch replay, equal-value coherent
order revocation and canceled-response behavior on the changed backend, operand,
cache and transport paths. Retaining the previous archive alone would not
establish that compatibility.

The [focused guard campaign](guard-testplan.md) separately checks actual
concurrent transport ownership, same-edge responses, finite tag exhaustion and
warm-reset drainage at two and six slots. Its provider is a finite synthetic
component fixture; it earns no architectural memory or program-performance
credit.

The `runahead-reset` partition runs a complete core through one warm reset with
a genuine exploratory response and the original trigger still outstanding.
It checks cancellation, draining, absence of early reset and forbidden stores
or retirement, actual integer/FP register and instruction-counter reset, a new
epoch, preserved coherent memory, and a fresh architectural restart against the
independent ISA model. It includes nonzero floating-point state before reset.
Both seeds run the same finite scenario. This does not close every original
controller-state/reset interaction.

## Preservation and evidence boundaries

All wave-one and wave-two execution inputs remain byte-identical. New production
RTL lives in `rtl/runahead_integrated/`. Before accepting this campaign, the
runner independently validates the previous wave-two archive, which in turn
validates the earlier CPU15 contribution and the protected CPU14 input set. The
new source map binds the previous 128 execution inputs and all four published
wave-two native/formal outputs. The previous outputs are included as unchanged
artifacts in this archive, and must match the current repository bytes.

Those earlier bounded component proofs remain evidence for their exact declared
components, reduced parameters, assumptions and bounds. They are not new formal
proofs of the architectural runahead integration.

The archive retains actual native binaries, build and execution receipts,
commands, tool identities, logs, functional counters, strict-lint results and
mutated production sources. Independent validation extracts it to a fresh
location and reconstructs every declared observation without executing archived
binaries. Missing/extra runs, altered inputs, mismatched receipts, substituted
mutations and changed coverage identities are rejected. Consistent hashes are
reproducibility checks, not external cryptographic execution attestation.

The envelope and actual-archive corruption controls validate the qualification
software. They earn no RTL coverage or processor proof credit. Exact checker
negatives must fail at their declared independent checker with a nonzero exit,
no positive completion and no functional-coverage credit.

The integrated poison-edge negative removes propagation from the first source
operand. The first exploratory ADD consumes the unavailable trigger through
that operand, so the independent ancestor model must reject the pseudo result
at `CPU15_W3_POISON`. This finite program does not qualify removal of a
second-source-only poison edge; the separate preserved component campaign has
its own declared operand-interaction coverage.

## Reproduction

Run from the repository root:

```sh
sh tools/bootstrap-cpu14-wave3.sh
python3 cores/cpu15/verification/wave3/run.py run --jobs 2
python3 cores/cpu15/verification/wave3/run.py validate
python3 cores/cpu15/verification/wave3/test_runner.py
python3 cores/cpu15/verification/wave3/test_archive.py
```

`build --only <build-name>` compiles a partition without execution credit.
`test --only <build-name>` builds and executes only its declared runs. A binary
is reused only when source order and bytes, parameters, mutations, tool identity,
commands and recorded output bytes match. At most two native compiler workers
are admitted per build. `lint` runs the complete strict production inventory.
`publish` collects the complete campaign and independently validates it.

The separate GitHub workflow runs native partitions against one exact source
commit, aggregates only artifacts from that workflow run and source revision,
and publishes only the two generated evidence files while the work branch still
points to the tested commit. The generated evidence commit must have exactly
that source commit as its sole parent. An explicit expected-source ref lease
makes the branch check atomic at update, followed by exact remote readback.
Publication does not modify source or requirements.
