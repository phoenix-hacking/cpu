# CPU3 arithmetic and iterative-owner closure

This campaign binds the previously authored arithmetic interaction matrix to
freshly executed, durable canonical evidence and adds exhaustive finite
execution-phase cancellation coverage. It closes CPU03-V001, CPU03-V002 and
CPU03-V003 only. Other cache, fetch, formal and graduation obligations remain
open.

The arithmetic unit suite independently checks 1,456 responses: 30 reachable
multiply cells and 16 reachable divide/remainder cells. Signedness and excluded
cells are documented in `../arithmetic-matrix.md`. Its logs and the four
canonical whole-core schedules plus the two UVM arithmetic seeds are archived
here. The UVM logs must show the expected completed cases, independent
retirement comparisons, and zero UVM errors/fatals. All original build inputs
are hashed; archived provenance preserves the original tool and build identity.
Archive validation does not require binaries or the old build directory.

`m_lifetime_tb.sv` adds 8 operations × 40 phase observations × abort/reset ×
ready/blocked on the cancellation edge = **1,280 cells**. Ages 0–31 are every
iterative execution position; ages 32–39 observe the newly completed result and
seven additional held-response edges. Every cell presents a colliding request,
checks cancellation priority, observes three empty edges, then reuses the unit
with a different operation and operands. Every new result is independently
calculated with direct SV arithmetic, checked on the exact 32-cycle completion
boundary, held for either zero or seven additional edges, and consumed once.
The original unit is internally self-contained; it has no external FU response
channel that can deliver a canceled owner later. No invented late response is
injected. Reset cancels both sides of the local unit contract.

The ready/valid observations during an asserted reset do not represent an
accepted transaction. Abort blocks requests; the pipeline separately suppresses
retirement when an older fault aborts the M instruction. The bench requires no
output or ownership to survive the cancellation edge, including a previously
blocked completed result. A mutation that preserves `valid_q` on abort must
fail specifically at `M_LIFETIME_CANCEL`, and a mutation that preserves
`active_q` on abort must fail at that same ownership checker. Both are actual
isolated RTL mutations with the original independent bench unchanged.

## Reproduction

```sh
CXXFLAGS=-std=c++20 make regress CPU=3 JOBS=2
python3 cores/cpu03/verification/backlog/run.py run --verilator /path/to/verilator --jobs 2
python3 cores/cpu03/verification/backlog/run.py check
```

Set `VERILATOR_SOLVER='/path/to/z3 --in'` for the UVM regression if Z3 is not on
PATH. `run` first validates current canonical build/run provenance, runs the
new lifetime matrix and its two negative RTL variants, then archives all logs
and publishes only the three named rows. `check` verifies the exact source/run
inventory, raw log hashes, positive and negative diagnostics, every expected
cell and aggregate count. It never interprets a successful process exit as
sufficient proof of a passing campaign.
