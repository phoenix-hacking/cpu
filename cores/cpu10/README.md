# CPU10 — Explicit physical-register OoO

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Current closure status:** 19 of 21 original requirements are checked. The
[incremental publication](../../verification/cpu10-completion/README.md) retains
the complete simulation archive with all 57 ordinary native UVM bins and the
[complete two-hart OpenSBI/Linux qualification](verification/backlog7/boot/README.md).
G008 (reduced actual-source formal qualification) and G007 (final graduation)
remain open while their new proof campaign completes.
Each finished implementation and evidence milestone is saved separately.

**Status:** SystemVerilog RTL, independent backend verification and the complete declared regression campaign are implemented. The [validation report](validation.md) records 56 passing declared runs, including four expected checker rejections; the [manifest](verification/sources.json) defines the reproducible campaign. The [verification plan](verification.md) retains open graduation obligations. Prerequisite: [CPU9](../cpu09/README.md). Next: [CPU11](../cpu11/README.md).

CPU10 contains its own [backend](rtl/cpu10_backend.sv), [core](rtl/cpu10_core.sv) and [two-hart wrapper](rtl/cpu10_smp.sv). It reuses the shared [frontend, execution and serial-service contract](../cpu08/verification/frontend-contract.md) so this stage can focus on the transition from data-in-ROB renaming to explicit physical registers. The default core has an eight-entry ROB, 48 integer and 48 FP physical registers, two ALU issue ports, one iterative MDU, one FP port and one oldest-only serial port. One fair result bus accepts a response per cycle; dispatch and retirement each accept up to two instructions in order.

Read the [backend contract](verification/backend-contract.md) for exact event priorities, source-token semantics and ownership rules, and [backend tests](verification/backend-tests.md) for the independent model, 12 baseline requirement groups, tiny-PRF configurations and checker-negative experiments. These are simulation-backed implementation claims. Formal closure, external ISA certification and commercial timing or performance are not claimed.

## Separate value storage from retirement order

CPU9 carries speculative values in its ROB and copies them to architectural registers at commit. CPU10 moves integer and FP values into physical register files. A speculative rename map chooses the newest version; a committed map identifies the precise architectural state. The ROB records destination ownership, old mappings, completion, exceptions, memory metadata and retirement order. Its result-value field is forced to zero.

This reduces retirement data movement and gives the execution engine a persistent value namespace. It also introduces a difficult lifecycle problem: a register that is no longer the newest mapping can still be required by an older consumer, a pending store-data operation or recovery. A free-list bit is a claim that none of the protected uses need the storage.

## Worked lifetime example

Consider these instructions, with commitment temporarily held so all four can be renamed:

```asm
addi x1, x0, 7       # A: first version of x1
add  x2, x1, x0      # B: captures A's version
addi x1, x0, 99      # C: replaces the speculative name x1
add  x3, x1, x2      # D: consumes C and B
```

After reset, committed `x1` maps to `p1`. With the default lowest-free allocator, A receives `p32`, B receives `p33`, C receives `p34`, and D receives `p35`. A records stale destination `p1`; C records stale destination `p32`. B reads `p32` even after C changes the speculative `x1` map to `p34`. D captures `p34` for `x1` and `p33` for `x2`, eventually producing 106.

| Point | Speculative `x1` | Committed `x1` | Why `p32` remains protected |
|---|---|---|---|
| After A renames | `p32` | `p1` | A owns an unretired destination |
| After C renames | `p34` | `p1` | A still owns it; B captured it |
| After A commits | `p34` | `p32` | It now holds committed architectural state |
| After C commits | `p34` | `p34` | B must already have retired; `p32` can be freed |

When A commits, `p1` can be returned under the conservative retirement policy. C's execution completion alone is not sufficient to free `p32`. This is the distinction between a value no longer being the newest speculative name and a value no longer being needed.

If recovery kills C and D before retirement, the surviving map points back to `p32` and their new destinations are reclaimed. B's `p32` stays intact. A delayed response for the old owner of `p34` must not overwrite an unrelated instruction that later reuses `p34`. CPU10 gives every accepted instruction a unique nonzero 64-bit token, then accepts writeback only for a surviving issued owner. Generation identities reject old responses; they cannot reconstruct value bits lost through premature release. The lifetime checks therefore protect both identities and stored data.

The [BOOM rename-stage description](https://docs.boom-core.org/en/latest/sections/rename-stage.html) explains explicit renaming, busy tables, stale destinations and allocation tracking. It is a reference for mechanisms; the implementation here remains SV.

## Rename transaction and recovery

Each accepted instruction reserves its ROB/scheduling entry and any required physical destination atomically. A partially accepted bundle cannot consume one free register twice or change the map for an instruction that did not dispatch. Within the two-lane bundle, every source sees the youngest older writer; each successive destination records the mapping that existed immediately before it. Lane 1 observes lane 0's changes.

CPU10 maintains a busy bit per current physical owner. Allocation marks a nonconstant destination busy; accepted writeback records data and makes it available. Integer `x0` has a permanent zero mapping and never consumes an allocatable destination. FP registers have their own namespace so equal integer/FP indices cannot wake each other accidentally. FP `f0` is writable and follows ordinary allocation and lifetime rules.

For branch recovery, a map checkpoint is only half the problem. Naively restoring an old free-list snapshot can leak registers: a register owned before the checkpoint may be freed by an older commit, allocated again after the checkpoint, and then lost when recovery restores the original snapshot.

CPU10 instead rebuilds speculative maps from the updated committed maps and the surviving ROB prefix. Its free set is the complement of current committed mappings plus all surviving unretired destinations. A branch's early misprediction response preserves that branch and every older instruction, discards younger ownership, and blocks dispatch on the recovery edge. Older commitment can still progress. This makes the current ownership set authoritative instead of restoring a historical free-list picture that predates an older commit. The unit suite executes the exact leak lineage in both integer and FP namespaces, including physical-index reuse and delayed responses.

A committed map supports full recovery after exceptions. Branch recovery also preserves older speculative writers, so CPU10 replays their mappings over committed state. Nested branches may resolve out of order; each recovery uses the currently surviving prefix. ROB slot reuse is distinct from instruction identity. No checkpoint-stack depth or checkpoint-slot wrap is claimed for this replay-based implementation.

## Values must reach their consumers

The PRF supplies stored operands. CPU10 uses conservative wakeup: readiness becomes true only when an accepted result durably writes the PRF. A newly written value may be captured into a registered issue request on that same edge. A request blocked by its FU retains its value and owner identity. Each FU also holds its result until the shared round-robin arbiter accepts it. A result losing arbitration cannot prematurely clear busy or disappear.

Move elimination is disabled. Mapping two architectural names to one physical value would require alias-aware lifetime accounting and rollback; ordinary free-at-overwriter-commit is insufficient. Early release, late allocation, predicted wakeup, banked PRFs and operand collectors remain research extensions. The baseline exposes the simple ownership rules before adding those optimizations.

Memory, atomics, CSR, fence and privileged operations use the oldest-only serial service. A younger store cannot issue past an older unresolved fault or branch. Younger arithmetic can still execute while an oldest load waits. CPU10 has no speculative load/store queue or memory dependence predictor; these are later curriculum changes.

## Build, history and experiment

The backend implements integer/FP PRF arrays, speculative and committed maps, free/busy/owner state, atomic two-lane rename, registered FU requests, a fair result arbiter and ordered retirement. Recovery uses combinational map replay and exact live-set reconstruction instead of a branch allocation log. Debug architectural values are reconstructed through committed mappings. Learners can compare CPU9's retirement data copies with CPU10's map updates directly in the SV.

The supplied *Register Renaming and Physical Register Lifetime — Topic Three* report motivates stale destinations, protected old versions and the free-list snapshot leak. *Physical Register Files, Operand Delivery, and Bypass — The Seventh Topic* motivates the distinction between data storage and operand delivery. *ROB, Retirement, and Recovery* motivates precise commitment, early branch repair and side-effect ordering. Their attribution and curriculum mapping are recorded in [sources](../../docs/sources.md).

The MIPS R10000 is a historical analogue for explicit physical-register renaming; its [processor manual](https://techpubs.jurassic.nl/library/manuals/2000/007-2490-001/sgi_html/t5.Ver.2.0.book_6.html) helps connect maps, register storage and scheduling. Modern names and capacities differ; no commercial replica is implied.

Run `make unit-test CPU=10 JOBS=1` for both backend PRF configurations and execution-unit checks, and `make regress CPU=10 JOBS=1` for the complete canonical matrix, including full-core ISA tests, inherited system demonstrations and UVM. The [backend test guide](verification/backend-tests.md) also provides direct standalone build commands and expected checker-negative IDs. Run the repository's pinned-tool bootstrap first if the tools are not installed.

The existing unit configurations sweep physical-register capacity from 36 to 33 per namespace while keeping the ROB at eight entries. Both require actual integer and FP exhaustion, exact recovery lineages and preserved old sources. For further experiments, measure starvation, protected lifetime, result-bus contention and retirement bandwidth as capacities vary. Do not infer a performance benefit from extra registers alone: the window, serial memory service or result bus may become the limiting resource. The combinational reconstruction used here is intentionally transparent at this scale; larger PRFs and windows introduce map-replay, port and selection costs that need separate design work.

## Graduation

Complete [verification](verification.md), [assessment](../../docs/assessment.md) and [source attribution](../../docs/sources.md). Executable assertions and independent unit checks cover the free/owned partition, nested recovery, circular ROB reuse, delayed writeback and both namespaces' snapshot-leak lineage. Reduced formal proofs remain an open obligation, and passing backend units alone does not satisfy the inherited processor and UVM gates. Explain why a newer map entry does not make an old value dead, why a generation number cannot rescue overwritten data, and why recovery must repair both naming and allocation.
