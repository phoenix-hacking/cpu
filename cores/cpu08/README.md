# CPU8 — Scoreboard dynamic scheduler

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU7](../cpu07/README.md). Next: [CPU9](../cpu09/README.md).

## Let independent work pass a long operation

CPU7 can issue two instructions together but stops when its oldest instruction waits. CPU8 introduces dynamic scheduling: an independent younger operation may execute while an older multiply, divide, or load is unfinished. It keeps architectural register names and uses a scoreboard to track outstanding producers and execution resources.

This stage deliberately preserves precise exceptions, privilege, and the inherited SMP platform. A classical scoreboard can expose imprecise state if it writes results directly into architectural registers out of order. Our version places results in an ordered completion queue and updates architectural registers only at retirement. The queue is already a form of retirement structure; CPU9 adds Tomasulo-style tagged operand handling and implicit renaming, rather than claiming ordered retirement first appears there.

## State and dataflow

For every pending instruction, retain age, PC, decoded operation, source identities/readiness, captured operands, destination, execution-unit assignment, completion state, result, and exception. The scoreboard records which architectural destinations have an outstanding writer. Functional-unit state records occupancy and accepted operation identity.

Dispatch checks structural hazards and WAW hazards. Initially allow at most one outstanding writer per architectural register. Operand read waits for the correct older producer; when operands are captured, they remain with the operation. Execution can complete in any order, but a result enters its own completion entry. Retirement consumes a contiguous oldest-ready prefix, applying register and FP-flag updates and authorizing stores.

Separating operand capture from execution clarifies WAR hazards. Once an older instruction has captured `x5`, a younger writer cannot alter that captured value. If an older instruction has not yet read its source, the scoreboard must prevent a younger write from changing what it will read. Ordered architectural writes help, but a naive “read whatever is currently in the register file” scheme can still miss the intended pending producer. Specify the resolution rule, not just busy bits.

## Worked precise-completion example

```asm
div  x5, x6, x7
add  x8, x9, x10
ld   x11, 0(x12)
addi x13, x0, 1
```

The divide begins and remains busy. The independent add executes and puts its value in the second completion entry. If the load page-faults, its exception is recorded in the third entry. The final `addi` may also finish. No younger result becomes architectural ahead of the divide.

After the divide completes, retire it, then the add. The fault reaches the head and traps at the load's PC. Discard the `addi` result and any younger speculative work. The handler sees the completed divide/add results and the old `x13`. This is a precise state that corresponds to a sequential instruction boundary despite out-of-order execution.

Now let the add depend on `x5`. Its readiness must reflect the divide's result, and its operand must obtain that exact completed value. It cannot read the older committed `x5` merely because an execution port is free. Start with conservative wait-until-retirement for such consumers, then add completion-buffer forwarding with age-qualified producer selection.

## Failure, backpressure, and recovery

A unit that finishes while the result path is blocked retains its result and identity until acceptance. Completion must occur exactly once. A flush clears younger entries, producer reservations, operand state, and unit ownership without corrupting surviving older work. Tag each accepted unit request with a reusable-entry generation or equivalent identity so a late divide response cannot write into a recycled completion slot.

Keep memory scheduling conservative: loads wait for relevant older stores, stores become externally visible only after retirement permission, and MMIO remains ordered. This isolates the scheduling lesson from memory speculation, which arrives at CPU11. Variable-latency loads still matter because they stress completion holes, output arbitration, interrupts, and scoreboard cleanup.

## Incremental build and historical connection

Implement a standalone `scoreboard`, `operand_capture`, `completion_queue`, `fu_arbiter`, and ordered retire unit. Test reduced two- and four-entry configurations before increasing capacities. Add one variable-latency unit at a time. Treat register dependency, execution-resource availability, and result-delivery availability as separate conditions; combining them into one “ready” bit hides why an instruction waits.

[Thornton's CDC 6600 description](https://people.eecs.berkeley.edu/~kubitron/courses/cs252-S07/handouts/papers/cdc6600-crop.pdf) provides the historical scoreboard analogy. The retirement requirement follows the precise-interrupt problem described by [Smith and Pleszkun](https://american.cs.ucdavis.edu/academic/readings/papers/smithpleszkun.pdf). CPU8 combines these lessons under RISC-V semantics and is not a CDC replica.

## Measure the remaining limitation

Compare CPU7 against CPU8 on independent arithmetic behind divides, dependent divide chains, and repeated writers to a small register set. Count RAW waits, WAW stalls, unit conflicts, result-port conflicts, completion-head stalls, and issue-queue occupancy. Keep unit latency and program binaries identical. A scoreboard can expose useful overlap while leaving false register-name dependencies untouched; that is the motivation for CPU9.

For an ablation, disable out-of-order selection while keeping the same completion queue, then disable completion forwarding separately. This distinguishes the benefit of instruction choice from the benefit of faster producer-to-consumer delivery.

## Graduation

Complete the [verification plan](verification.md) and [assessment gates](../../docs/assessment.md). Draw the architectural state visible at the fault above. Explain why “unit finished,” “value available,” and “instruction retired” are different events; when a WAR constraint disappears after operand capture; and why a scoreboard alone does not guarantee precise exceptions. Tie historical claims to [source provenance](../../docs/sources.md).
