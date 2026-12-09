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

The isolated LSQ return-race fixture synchronizes the two actual accepted
provider jobs before releasing them on the same edge. It preserves the original
scenario and oracle while removing a fixed translation-pipeline timing guess.

## Execution and evidence

After the pinned CPU14 wave-three bootstrap, run:

```sh
python3 tools/test-cpu14-inherited.py
python3 tools/cpu14-inherited.py regress --jobs 1 --resume
python3 tools/cpu14-inherited.py archive
python3 tools/cpu14-inherited.py validate-archive
```

The adapter generator and manifest command are preparation operations. Do not
regenerate or edit compiled canonical inputs while collecting evidence. A build
receipt binds the exact configuration, transitive source hashes, compiler, UVM
source tree, binary hash, and native build commands. Each outcome records its
exact command, native exit status, log, observations, original contract identity,
build identity, and checker hashes. An existing binary or result is reused only
after those identities are checked.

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
