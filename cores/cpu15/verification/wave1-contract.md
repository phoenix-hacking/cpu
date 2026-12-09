# CPU15 wave-one component qualification contract

## Boundary

The production DUTs are **cpu15_value_predictor** and **cpu15_value_tracker**.
They are standalone components intended for the later CPU15 core. The first
wave has no architectural CPU15 retirement stream, memory hierarchy, rename
checkpoint or runahead engine. UVM transactions exercise the actual RTL
interfaces; they are not counted as retired RISC-V instructions.

The [predictor contract](value-predictor-contract.md) defines exact tag hashing,
confidence, training, reset and flush behavior. The [tracker contract](value-tracker-contract.md)
defines full-owner lifetime, age admission, validation, training, replay and the
extra store barrier. Its store permission is only a speculation barrier
contribution: the eventual core must also enforce actual ROB-head authorization,
translation/protection and memory ordering.

## Fixed executable domain

The source manifest specifies these profiles:

| Profile | Predictor entries | Confidence threshold | Tracked predictions | Age bits |
| --- | ---: | ---: | ---: | ---: |
| small | 4 | 1 | 2 | 3 |
| standard | 4 | 2 | 4 | 4 |
| larger | 16 | 3 | 4 | 4 |

Confidence is two bits. Production value/PC widths are 64 bits, the predictor
domain is 16 bits, and tracker owner identity is 128 bits. Seeds 1 and 42 execute
the same required directed boundaries plus deterministic seeded event streams
in every profile. All accepted events must match independent SystemVerilog
models. The scoreboard uses a tagged value history and an ordered transaction
queue, without reading DUT storage or using DUT ready bits as a model of
eligibility.

The pinned UVM library runs with `UVM_NO_DPI`. Its two startup framework notices,
`NO_DPI_USED` and `NO_VISIT_CHECK`, are retained verbatim and must match their
exact upstream source locations and text. Every other UVM warning, every
unexpected error/fatal, and every native timeout or assertion failure is rejected.
This mode omits UVM's DPI component-name constraint check; it does not disable
the RTL assertions, scoreboard, transaction checks or native covergroups.

Required observations include reset, every confidence boundary, saturation,
mismatch, table replacement, full PC/domain tag checks, matching-domain and full
flushes, disable and every blocked-training qualifier. Tracker observations
include real-value/order arrival permutations, equal value with illegal order,
late order revocation, minimum/full capacities, age exhaustion with live owners,
each full-owner region, stale and duplicate completions, accepted allocation
and failure coincident with store/commit requests, oldest restart, held replay,
flush/reset of occupied states, and the commit-only predictor training link.
The [test plan](wave1-testplan.md) gives the exact covergroup and event inventory.

The complete positive native databases, including every zero counter, are
retained losslessly. Each profile's two-seed union must hit every declared
ordinary functional bin. Positive illegal hits must be zero; ignored bins are
reported separately. Line/toggle counters are preserved but do not count as
functional requirement closure.

## Negative and formal controls

Three separately compiled real RTL mutations must fail their exact independent
UVM checker: accept squashed training, remove ordering validation from commit,
and compare only eight bits of a complete response owner. Their source edits
must match a unique production expression; the altered source, compiler commands,
build logs, binary identity and execution log are retained. A negative result
earns no positive coverage.

The reduced formal campaign uses the same production modules with small declared
parameters, a bounded horizon, independent public-interface ghost state and
nonvacuous covers. Its certificate lists primary safety cases, reached goals and
an expected bad-RTL counterexample separately. It does not prove an integrated
CPU15 core, arbitrary capacities, or unbounded liveness.
The declared horizons are sixteen predictor states, twelve tracker states and
four states for the bad-training control. All twelve positive reachability goals
must be reached within their corresponding case's horizon.

## Evidence gate

Qualification requires all six positive runs, all three checker negatives,
strict production lint, the fixed per-profile native coverage inventory and the
accepted formal archive. The gate binds current source bytes, exact parameters,
seeds, commands, tool/UVM identities, native binary hashes, actual compiler and
simulation logs, and raw coverage. Changed or missing members, altered commands,
unexpected checkers, failed commands, incomplete bins and exhausted jobs are
rejected. Archive-only validation recomputes the acceptance fields from the
preserved bytes.
All six native executables are also retained so their hashes are checked against
actual archived ELF bytes. The 131 pinned compiler/runtime/solver files and the
186 UVM sources are checked independently of the build receipts. The host C++
compiler path, version and bytes are recorded and used by the exact build recipe.

The CPU14 baseline file pins the completed CPU14 certificates. The first-wave
gate checks every source, artifact and metadata binding from those certificates.
The stage baseline preserves the original CPU15 requirement wording, interaction
products, lesson and normative verification plan. All thirteen full-stage
requirement rows must remain open.

The passed wave certificate explicitly retains stage_graduation=open and
verification_closure=not_claimed. The course's full-CPU15 implementation entry
remains planned until an actual integrated CPU15 core exists. This component
milestone has a CPU15-local command entry point and its own CI workflow.

## Reproduction

From the repository root:

    make -C cores/cpu15 bootstrap
    make -C cores/cpu15 wave1 JOBS=2
    make -C cores/cpu15 validate

The last command checks published evidence without running the simulations or
primary proofs again. The complete original CPU15 stage is described in the
[wave plan](../wave-plan.md) and [verification plan](../verification.md).

On the `cpu15-wave1` work branch, the CI job can commit only the four generated
certificate/archive outputs after fresh validation. Publication checks that the
remote branch still names the qualified source revision and uses a normal
fast-forward push. It refuses to overwrite later work. This publication does not
close any full-stage requirement or change the qualified CPU14 files.
