# CPU11 and CPU12 qualification method

This document explains how the repository decides whether these two implemented
stages have completed their finite graduation contracts. Current results belong
in each stage's validation record and source-bound evidence. The existence of this
method, a testbench, or a passing unit run does not establish graduation.

## What must pass

The original scenario IDs and complete interaction descriptions remain in the
[CPU11 plan](../cores/cpu11/verification.md) and
[CPU12 plan](../cores/cpu12/verification.md). Qualification preserves every
original canonical run and its acceptance requirements. The baseline snapshots
record the published starting campaign: CPU11's 137 runs and CPU12's 146 runs.
Additional tests extend those campaigns. A removed run, changed command, weakened
minimum, or changed exact acceptance value blocks qualification.

Each applicable scenario declares a finite legal product in `matrix-domains.json`.
Every group includes its axes, allowed values, legal cells, causal exclusions,
canonical positive runs, and the SystemVerilog source that produces witnesses.
The validator independently rebuilds the Cartesian product and subtracts only
the explicitly explained exclusions. Each configured positive run must observe
its entire group. Two incomplete seeds cannot be combined to imply a complete run.
An emitted cell counts only after its checker observes the intended behavior;
stimulus selection or a coverage label alone is insufficient.

The optional CPU11 banking/filter experiment remains the sole inapplicable
scenario. Its underlying byte-order and ownership behavior is checked without
requiring an optional implementation. No other scenario can be made inapplicable
to satisfy the release gate.

## Independent observations and finite products

CPU11's tests compare actual LSQ, cache, backend, privilege service and coherent
fabric behavior against independently maintained byte, dynamic-owner, register,
architectural and transport records. Products include legal width/offset/overlap
geometry, unresolved stores, replay boundaries, translation permissions, store-set
lifetimes, every killed waiter subset, dirty-owner contention, head-authorized
serial effects, and cold versus quiesced reset obligations.

CPU12's tests observe actual FTQ allocation and release, accepted prediction and
memory tokens, instruction bytes and lengths, decode/dispatch prefixes,
retirement, recovery, prefetch usefulness and translation context. The predictor
uses an independent integer-table/history/stack oracle. Architectural checks run
on the actual four-wide core and coherent two-hart platform.

Some local transition products prepare explicitly described legal table,
controller, checkpoint or arbitration-input state. This permits a finite unit
product to isolate a difficult internal transition. Such preparation is not a
claim that a workload naturally reached every combination. The sources assert
the required preconditions and then observe real clocked transitions. Accepted
transport and owner events are obtained from execution. The retained natural
training, frontend, coherent and full-core campaigns supply separate integration
evidence. Every group's description states this distinction and its scope.

All processor, predictor, memory and ISA reference execution remains in
SystemVerilog. Python tools perform build orchestration, hash validation, log
parsing, domain bookkeeping and comparison of already observed results.

## CPU11 bounded formal gate

The [formal runner](../cores/cpu11/verification/formal/README.md) elaborates the
actual LSQ, backend and cache RTL with reduced SystemVerilog harnesses. Its pinned
Yosys/Slang/SMTBMC and native Yices toolchain checks eight bounded safety cases and
requires four concrete cover witnesses for each case. The runner checks
assumption consistency at every safety step and rejects failed, unreachable,
unknown, contradictory or timed-out cases.

The complete qualification target allows up to 3,600 wall-clock seconds per
formal tool command. This execution limit does not alter any proof bound,
assumption, assertion or required cover.

The formal frontend lowers the reviewed nonoverlapping assertion spelling into
equivalent clocked past-value checks under the documented single-clock, two-state
reset model. One backend runtime repeat becomes a bounded loop, with its required
bound asserted in the proof rather than assumed. The original RTL, exact
transformations, generated model, tool identities, solver logs and VCD witnesses
are bound into the result.
Functional RTL is not replaced with a simplified software state machine.

These are finite configuration proofs of forwarding, retained-reader replay,
replay before retirement, and cache consumer/transport ownership. They compose
through explicit interface contracts. They are not an unbounded whole-core
theorem, proof of all coherence traffic, or universal RVWMO certification.

## Exact checker negatives

Every declared negative has an explicitly named unmodified positive control
using the same compiled binary. The negative must reject at exactly the intended
checker, with no unrelated error and no success marker. Rejected runs contribute
no functional coverage. A compiler error, watchdog failure, unexpected assertion
or different fatal identifier cannot count as a detected negative.

These experiments demonstrate checker sensitivity to controlled observation
errors. They are described as checker negatives, not unexecuted RTL mutation
experiments.

## CPU12 matched measurements

The full-core experiment holds each program, seed and external response delay
constant across FTQ depths 2/8, instruction prefetch disabled/enabled and
prediction disabled/enabled. It observes the actual instruction retirement,
cycles, requests, occupancy and frontend counters. For every matched program it
compares complete integer and floating-point state, exposed architectural CSR
state, terminal PC, retirement count and the exact architectural byte map. Only
the cycle counter is normalized; every retirement is also checked against the
independent ISA model.

Eight immutable predictor traces separately measure static fallthrough, fast
prediction and backing prediction accuracy. These accuracy denominators do not
serve as estimates of full-core IPC. Misses and regressions remain in the report;
no speedup is inferred from the presence of an FTQ or a prefetcher. All timings
are bounded RTL simulation measurements, not silicon frequency, area or power.

## Reproduction and current-source validation

Install the pinned simulator tools with `make bootstrap`, then run:

```sh
make qualification CPU=11 JOBS=1
make qualification CPU=12 JOBS=1
```

The target executes the full declared campaign, merges positive-only functional
coverage, records the normal campaign summary, executes CPU11's formal gate,
recomputes all scenario and graduation certificates, and binds requirement
statuses only after the entire stage passes. CPU12's inherited and measurement
gates are recomputed from its own canonical executions.

To revalidate already generated evidence without rerunning simulation or proofs:

```sh
make graduation CPU=11
make graduation CPU=12
```

Graduation rereads the canonical commands, binaries, build/run provenance, raw
logs, raw positive coverage databases, per-cell witnesses, checker controls and
stage-specific evidence. It does not trust an edited `checked` status or a stored
`pass` string. Missing transient products require reproduction; committed JSON
summaries are not substitutes for those products. GitHub Actions retains run
products as artifacts and executes the same graduation check.

The compiler profile separates Verilator generation from C++ compilation so that
both models need not occupy memory together. Assertions, timing and UVM coverage
remain enabled. Builds and runs are bound to exact source, runner, dependency,
tool and binary hashes. This is reproducibility bookkeeping, not a cryptographic
attestation of a trusted execution service.

## Limits of a completed stage

A completed stage satisfies the explicit finite products, original executable
contract, checker controls and named graduation gates recorded here. It does not
claim exhaustive correctness of unspecified products, RISC-V certification,
arbitrary program or multiprocessor behavior, a Linux userspace/SMP boot, physical
timing closure, or competitive power/performance/area. Those claims require
their own evidence and remain distinct from these educational milestones.
