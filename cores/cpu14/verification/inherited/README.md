# CPU14 inherited qualification

This campaign retains the original 751 CPU13 outcomes and their acceptance
contracts. The 556 outcomes whose source paths contain the complete core or
backend are executed through the actual CPU14 qualified core/backend under each
of four delivery profiles: centralized, banked, clustered, and steered. The
remaining 195 isolated component outcomes run once. This yields 2,419 canonical
executions: 2,290 positives and 129 intentional checker failures. Each original
program, exact/minimum gate, feature mode, seed, and negative identifier remains
in `sources.json` as an explicit `origin_contract` and is checked by the unchanged
`tools/cpu13.py` validator.

The adapters retain CPU13 module and class names to keep the original programs
and test selection unchanged. Their files are under this directory, and every
changed processor path instantiates `cpu14_qualified_core` or
`cpu14_qualified_backend`. Actual full-core observation arrays expose all six
allocation and retirement lanes; the original reduced backend scenarios retain
their original declared widths. The original CPU1–13 source files are untouched.

The original standalone backend fixture defines producer acceptance as one
durable broadcast. Its adapter admits each exact producer token once into the
CPU14 completion pipeline, then acknowledges the fixture at the real durable
write or owned cancellation. These compatibility runs select one durable port
and disable predictive early issue so the original fixture's durable-readiness
and single-broadcast invariants remain meaningful. All four bank/cluster/steering
profiles still execute the actual qualified backend. The complete-core runs use
two durable ports and predictive delivery; their passive monitor separately
checks accepted producer values and exact durable values before retirement.

The passive operand checker independently decodes and authorizes the internal
LUI/ADDI dependency. It checks exact predecessor identity, source version,
instruction bytes, PC adjacency, privilege, faults, and integer source shape.
This authorization applies only to a DUT-marked internal fused operand. Ordinary
external operands keep the original dynamic version and value checks. Eight
separate negative controls corrupt external operand data or the internal
predecessor under each delivery profile. These are supplemental adapter controls;
they do not replace any original CPU13 outcome.

The SMP and coherent-SoC passive monitors keep the original accepted-producer
owner and value checks, then compare each of the two actual durable completion
ports with that stored producer result. Retirement additionally requires the
same owner to have completed durably. Coherence campaign completion milestones
follow these durable observations. Twenty-four supplemental controls corrupt a
copied durable value, corrupt its owner, or attempt to retire an accepted but
not yet durable owner: three mutations in each of the four profiles and both
tiers. They must stop at their exact value, owner, or early-retirement fatal
identifier. Together with the eight operand controls, the inherited campaign
contains 2,451 required outcomes: 2,290 positive and 161 intentional failures.

The isolated LSQ return-race fixture synchronizes the two actual accepted
provider jobs before releasing them on the same edge. It preserves the original
scenario and oracle while removing a fixed translation-pipeline timing guess.

## Execution and evidence

After the pinned CPU14 wave-three bootstrap, run:

```sh
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
python3 tools/test-cpu14-inherited.py
python3 tools/cpu14-inherited-frontend-matrix.py regress --jobs 1 --resume
python3 tools/cpu14-inherited-optimized.py --width regress --jobs 1 --resume
python3 tools/cpu14-inherited-publish.py
python3 tools/cpu14-inherited.py validate-archive
python3 tools/cpu14-inherited-width.py validate-archive
python3 tools/cpu14-inherited-width.py validate-union
python3 tools/cpu14-inherited-build-archive.py validate
```

The root Makefile supplies the same solver setting. Direct Python invocations
must retain it because native UVM constrained randomization invokes the pinned
solver. Use `cpu14-inherited-optimized.py` to build the UVM tier once, then execute
its four profiles independently with
`run --tier uvm --profile N --adapter-controls --resume`. Each run has a
unique log, receipt and counter vector. Collect those products, the shared
template, and the verified binary/build receipt before the aggregate publication.
Build and run the separate width supplement through
`tools/cpu14-inherited-optimized.py --width`; its source and evidence remain
separate from the canonical campaign. Generic `regress` includes the supplemental
controls; manual `run` commands for the canonical UVM, SMP, and SoC tiers must
include `--adapter-controls`. Keep the worker count fixed when resuming a partly
compiled target: changing the generator command can regenerate otherwise
identical C++ and invalidate completed object timestamps.

The source-bound `uvm-hot-o1-slow-o0-v1` and `core-hot-o1-slow-o0-v1` host recipes
compile generated hot C++ with `-O1` and generated slow C++ with `-O0` for the
actual complete-core tiers. They preserve every assertion, coverage counter,
instruction, seed and oracle gate. The companion entrypoint
rechecks source and binary identity before and after every outcome. Results from
a previous host recipe must be re-executed against the new binary and cannot be
relabeled.

The complete campaign entrypoint additionally applies the separately declared
`frontend-matrix-hot-o1-slow-o0-v1` recipe to the unchanged isolated frontend
matrix. It preserves all 64 original outcomes, including their original native
deadlines and cell requirements. Its companion validates a generated-object
source/recipe stamp before reuse. Other isolated component and standalone
backend configurations keep their original host options.

The adapter generator and manifest command are preparation operations. Do not
regenerate or edit compiled canonical inputs while collecting evidence. A build
receipt binds the exact configuration, transitive source hashes, compiler, UVM
source tree, binary hash, and native build commands. Each outcome records its
exact command, native exit status, log, observations, original contract identity,
build identity, and checker hashes. An existing binary or result is reused only
after those identities are checked.

When deliberately regenerating the manifests before a new campaign, run
`python3 tools/cpu14-inherited-optimized.py prepare-all-core` after canonical and
width manifest preparation so the declared host recipes and source assets are
restored before compilation. Follow it with
`python3 tools/cpu14-inherited-frontend-matrix.py prepare` for the isolated
frontend matrix, then `python3 tools/cpu14-inherited-smp-controls.py prepare`
for the explicit SMP/SoC control inventory. Generated objects from another complete-core host recipe must
be removed or moved aside before the new build.

## Full native coverage archive

`cpu14-inherited-coverage.py` preserves the complete native Verilator database.
It separates every decimal counter into a compressed unsigned 64-bit vector and
retains an otherwise byte-identical raw skeleton. It preserves all source types,
metadata, counter ordering, line endings, and zero-valued counters. Reconstruction
must reproduce the original raw byte count and SHA256. This is a lossless
encoding, not a filtered coverage summary.

Functional bins are a separate derived view. The fast reader is compared against
the unchanged CPU13 native parser for every distinct skeleton during reporting.
The archive validator reconstructs and verifies every full native database and
recomputes every positive functional counter. Intentional failures never enter
positive coverage. All defined ordinary, ignore, and illegal bins are retained;
unhit bins remain explicit. Canonical coverage and any separate width campaign
must be reported separately before computing a documented union.

Archive-only validation reads committed logs, receipts, build input hashes and
encoded raw databases. It does not require generated binaries or the build
folder. These receipts are reproducibility bookkeeping, not cryptographic
attestations or a claim of universal processor correctness.

The complete publication entrypoint first validates every current canonical and
width outcome, the exact required inventories, and the current raw compiler
logs. It replaces both owned evidence directories together, restores both old
directories if any archive or validation step fails, and validates the explicit
coverage union. Fresh directories prevent stale counter vectors or orphaned
templates from surviving an earlier campaign.

Publication calls `cpu14-inherited-build-archive.py prepare` before the build
directories are removed. This separate helper preserves each raw generation and link log
under the campaign's `evidence/build-logs/` directory without changing an
executor or an existing build receipt. Its default `validate` action checks the
exact recorded commands, source bytes, pinned UVM archive contents and raw log
hashes with the generated binaries and installed tools absent. Relocation changes
only the recorded checkout prefix; flags and input filenames remain exact.
