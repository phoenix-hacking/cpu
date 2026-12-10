# CPU15 additive requirement evidence

This campaign executes new or changed CPU15 paths while reusing the accepted
wave-one through wave-three archives. It does not repeat their completed
simulations. The original requirement register and normative lesson remain
byte-for-byte frozen; this directory does not claim full-stage graduation.

The [requirement audit](../../../../docs/cpu15-requirement-audit.md) distinguishes
actual prior evidence, new finite tests, structural exclusions and outstanding
original obligations. The manifest's `prior_qualification` hashes identify the
accepted wave-three certificate and raw archive. Its archive validator checks
the preceding evidence chain without running archived executables.

## Reproduction

From the repository root:

```sh
sh tools/bootstrap-cpu14-wave3.sh
python3 cores/cpu15/verification/closure/run.py inventory
python3 cores/cpu15/verification/closure/run.py test --only consumers-6 --jobs 2
python3 cores/cpu15/verification/closure/run.py test --jobs 2
python3 cores/cpu15/verification/closure/run.py lint
python3 cores/cpu15/verification/closure/run.py publish
python3 cores/cpu15/verification/closure/run.py validate
```

`test --only` accepts a build or run identity and can be repeated on the command
line. `build` compiles without execution credit. `test` executes only the
manifest's new partitions, and reuses a binary only when all compiled source and
include bytes, source order, parameters, pinned tool identities, command recipe,
compiler logs and the binary itself still match its receipt. `run` is shorthand
for all new tests, strict production lint and publication; it cannot publish a
partial selection.

## What is recorded

`sources.json` specifies each new top, source order or explicit adaptation of a
prior source order, parameter profile, deterministic seed, runtime case, exact
result fields, nonvacuity bounds and intended independent checker. The supported
profile is the one actually specified there, not every possible RTL parameter.

Build receipts retain Verilator and host-compiler identities, hashes of every
compiled source and recursively resolved literal include, exact commands,
timestamps, exit results and actual binary bytes. Run receipts bind the binary,
seed/case, raw log, checker software, exit result and independently parsed
observations. A late source change rejects the affected execution. A timeout,
unexpected diagnostic, duplicate/missing completion, wrong seed or unrelated
failure earns no passing credit.

Functional coverage is included only for tests exposing native user coverage.
The complete ordinary/ignored/illegal bin names are retained in
`coverage-inventory.json` before publication. Validation checks identities and
raw counter reconstruction, the identical full counter inventory for repeated
runs of a binary, the union of all required ordinary bins, and zero illegal
hits. A per-case test need not individually hit the other cases' bins. Counters
from a negative test never contribute positive coverage.

Tests without native covergroups retain their actual independent assertion and
event counts; those counts are not mislabeled as functional-bin coverage.
Likewise, a plain passed test does not establish unbounded formal correctness.

## Negative results have distinct meanings

An `rtl_mutation` run compiles a separately retained production-source copy with
exactly one declared, nontrivial expression replacement. The intended
independent checker must be the actual first and only native assertion failure.
No positive completion is permitted.

A `checker_control` run uses an explicitly recorded testbench argument that
corrupts an independent reference or observation. It checks that the monitor
rejects that corruption. It is recorded separately and is not described as an
RTL fault or granted hardware coverage.

## Archive validation and scope

The generated `evidence.json` and `evidence-run.zip` retain source snapshots,
exact actual binaries, build/run/lint receipts, raw logs, mutants and optional
compressed native coverage. Validation extracts only canonical regular files,
checks exact member inventories and SHA256/length bindings, compares source
snapshots to the current checkout, and reconstructs every outcome from raw
artifacts. It never executes an archived binary.

The preceding accepted archive is linked by immutable digest and independently
validated in place, rather than copied or rerun. Its evidence belongs to its
original sources and scope. New control integration needs new tests on the
changed path; unchanged components retain their prior evidence.

These records support reproduction and detection of altered inputs/results.
They are not an external cryptographic attestation that execution occurred.
An accepted additive archive reports `stage_graduation: open`; a full original
CPU15 graduation claim needs a separate complete requirement mapping and the
remaining architectural, inherited-platform and evaluation obligations.
