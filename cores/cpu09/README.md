# CPU9 — Tomasulo + ROB

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU8](../cpu08/README.md). Next: [CPU10](../cpu10/README.md).

## Replace ambiguous names with producer identities

CPU8 stalls repeated writers to one architectural register. CPU9 permits multiple in-flight versions by assigning each producer a unique ROB identity. Reservation stations retain either an operand value or the tag of the producer they are waiting for. Results are stored in the ROB and broadcast with that tag; retirement copies the oldest completed result to architectural state.

This is an implicit-renaming, data-in-ROB teaching design. The register map points to the newest outstanding producer for each architectural destination. It is distinct from CPU10's separate physical register file: a ROB entry here owns speculative result data as well as retirement metadata.

## Worked dependency graph

```asm
mul  x5, x1, x2      # producer A
add  x6, x5, x3      # consumer B
addi x5, x0, 99      # producer C
sub  x7, x5, x4      # consumer D
```

At rename, A becomes the producer of `x5`. B captures A's tag as its first source. C then becomes the newest `x5` producer. D captures C's tag. If C finishes first, it wakes D but not B. B still waits for A, even though the architectural register name is identical. This removes the WAW constraint between A/C and the WAR constraint between B/C while preserving the true RAW dependencies A→B and C→D.

When A retires, update architectural `x5` with A's value. Clear the map's `x5` entry only if it still names A; in this example it names C, so clearing it would lose the newer version. When C later retires, its value becomes architectural. No consumer must change identity because an older producer happened to retire.

ROB tags must distinguish reused entries. A bare circular slot index can match a late broadcast from a squashed instruction after the slot is allocated again. Add a generation/epoch or prove that reuse cannot occur until every old producer response is drained.

## Reservation stations and result delivery

Each reservation-station entry contains validity, age, operation, destination tag, two source tags/values/readiness bits, and recovery metadata. A result broadcast compares against waiting source tags and captures matching values. The selector grants only operations whose operands and required unit/port are available. Keep selection fair among continuously ready eligible instructions.

Start with one common result bus. If an add and multiply finish together, an arbiter chooses one; the other unit holds its result until accepted. A bus match cannot mark a source ready without capturing the corresponding value. Make simultaneous dispatch and broadcast explicit: a newly dispatched consumer must either receive the current broadcast or observe a durable completed value in the ROB.

The [original Tomasulo paper](https://ieeexplore.ieee.org/abstract/document/5392028) motivates tags, reservation stations, and broadcasting. [BOOM's ROB documentation](https://docs.boom-core.org/en/latest/sections/reorder-buffer.html) provides a modern comparison for precise retirement, although BOOM's normal value storage is a PRF. The historical Model 91 was not this precise RISC-V/Linux design.

## Commit, branches, and memory

The ROB allocates in program order and retires a ready oldest prefix. Faults are recorded where discovered and taken only at the head. Store entries carry address/data/fault status, but a separate ordered store path controls their visibility. FP result and accrued-flag updates follow the same precision rule as integer destinations.

Begin conservatively by waiting for the branch to reach retirement after all older instructions commit, then discard younger work and fetch its resolved successor. To recover earlier, implement branch checkpoints or an ordered map reconstruction that preserves older surviving instructions. The reconstruction must select the newest surviving writer for each destination. If flushing all speculative work instead, restart at the committed boundary and re-execute discarded older instructions; jumping straight to the branch target would skip their effects. Flush younger reservation stations, ROB entries, memory requests, and predictor metadata together; reused branch-mask identities must not match old work.

Memory remains conservative. A load does not bypass an unresolved older store, and matching older stores must provide their committed/validated data before the load can retire. This machine can execute register operations out of order without having a speculative LSQ. Keep MMIO at a safe non-speculative boundary. CPU11 changes this memory policy under explicit violation detection.

## SystemVerilog lab sequence

1. Implement `rob_data`, `producer_map`, and generation-qualified tags; verify allocation, wraparound, and retirement independently.
2. Implement a small `reservation_station` and a one-bus `result_arbiter`; use randomized unit completion delays.
3. Add dual dispatch with youngest-older intra-bundle dependencies and atomic resource reservation.
4. Connect exception and branch recovery, then inherit the complete CPU8 privilege, FP, translation, and SMP suites.

Keep an SV reference model that executes architectural instructions in order and an independent tag-lifetime scoreboard that sees internal events. The architectural model finds wrong results; the lifetime checker often explains them much earlier.

## Measurement and graduation

Compare a repeated-register kernel against the same dependency graph written with more architectural registers. CPU8 may show different WAW stalls; correct renaming should reduce that difference. Measure bus utilization, waiting operands, ROB-full stalls, ready-but-not-selected instructions, and head-of-ROB blocking. Add a second result bus only as an ablation, including its extra comparisons and wiring cost.

Complete [verification](verification.md) and [assessment](../../docs/assessment.md). Explain why C's broadcast cannot satisfy B in the example, why a map entry cannot be cleared unconditionally at retirement, and why two result buses may improve throughput without shortening a serial dependency chain. See [sources](../../docs/sources.md) for provenance.
