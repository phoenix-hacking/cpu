# CPU10 — Explicit physical-register OoO

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU9](../cpu09/README.md). Next: [CPU11](../cpu11/README.md).

## Separate value storage from retirement order

CPU9 carries speculative values in its ROB and copies them to architectural registers at commit. CPU10 moves integer and FP values into physical register files. A speculative rename map chooses the newest version; a committed map identifies the precise architectural state. The ROB records destination ownership, old mappings, completion, exceptions, and retirement order without storing every result value.

This reduces retirement data movement and gives the execution engine a persistent value namespace. It also introduces a difficult lifecycle problem: a register that is no longer the newest mapping can still be required by an older consumer, a checkpoint, a pending store-data operation, or recovery. A free-list bit is a claim that none of the protected uses need the storage.

## Worked lifetime example

Initially committed `x1` maps to `p5`. Instruction A writes `x1`, allocating `p40` and recording stale destination `p5`. B reads `x1` and captures `p40`. C writes `x1`, allocating `p41` and recording stale destination `p40`. The speculative map now points to `p41`; B still reads `p40`.

When A commits, the committed map becomes `p40` and `p5` can be returned under the conservative retirement policy. When C commits, the committed map becomes `p41` and `p40` can be returned: all instructions older than C, including B, have retired. C's execution completion alone is not sufficient to free `p40`.

If C is squashed before retirement, recovery restores the surviving map and reclaims its new `p41`; it does not reclaim B's `p40`. If the core contains a delayed response carrying `p41`, physical-index reuse must not let that response overwrite an unrelated future owner. Generation tags distinguish identities, but they cannot reconstruct old value bits after premature physical reuse. Identity protection and data lifetime are separate obligations.

The [BOOM rename-stage description](https://docs.boom-core.org/en/latest/sections/rename-stage.html) explains explicit renaming, busy tables, stale destinations, and allocation tracking. It is a reference for mechanisms; the implementation here remains SV.

## Rename transaction and recovery

Rename must reserve a ROB entry, issue capacity, physical destination, and relevant memory-queue resources together. A partially accepted bundle cannot silently consume one free register twice or change the map for an instruction that did not dispatch. Within a bundle, each source sees the youngest older writer; each successive destination records the mapping that existed immediately before it.

Use a busy bit per current physical owner. Allocation marks a nonconstant destination busy; accepted writeback records data and makes it available. `x0` has a permanent zero mapping and never consumes an allocatable destination. FP registers need their own namespace or an explicitly typed shared namespace so equal integer/FP indices cannot wake each other accidentally.

For branch recovery, a map checkpoint is only half the problem. Naively restoring an old free-list snapshot can leak registers: a register allocated before the checkpoint may be freed by an older commit, allocated again after the checkpoint, and then lost when recovery restores the original snapshot. Track allocations made since the branch, or unwind precisely with a proved reclamation scheme. Handle simultaneous older commit, younger allocation, and redirect as one well-defined state transition.

A committed map supports full recovery after exceptions. Branch recovery may preserve older speculative writers, so blindly restoring the committed map and then retaining their consumers is inconsistent. Either flush and restart at the committed boundary, re-executing discarded instructions, or restore the exact surviving speculative mappings.

## Values must reach their consumers

The PRF supplies stored operands; bypass paths supply just-produced values sooner. Scheduler readiness must imply the value will actually be available at the consumer's read/execute stage. A deterministic ALU may advertise a guaranteed future bypass; a variable-latency divide or load normally wakes dependents after completion. Lost writeback arbitration requires result retention and delayed readiness, not a dropped value.

Begin with straightforward ports and conservative wakeup. Optional move elimination can map two architectural names to one physical value, but then stale-destination freeing must account for aliases. Reference counting and its checkpoint rollback are an additional project; copying CPU10's ordinary free-at-overwriter-commit rule unchanged is incorrect. Early release and late allocation belong to later research extensions, not the baseline.

## Build, history, and experiment

Implement `integer_prf`, `fp_prf`, `spec_map`, `commit_map`, `free_list`, `busy_table`, `rename_bundle`, and `branch_allocation_log`. Reuse CPU9 retirement and independent result checkers while replacing its data-in-ROB path. Keep a debug snapshot that reconstructs architectural state through the committed map.

The MIPS R10000 is a historical analogue for explicit physical-register renaming; its [processor manual](https://techpubs.jurassic.nl/library/manuals/2000/007-2490-001/sgi_html/t5.Ver.2.0.book_6.html) helps connect maps, register storage, and scheduling. Modern names and capacities differ; no commercial replica is implied.

Sweep physical-register count independently of ROB and issue capacity. Measure free-list starvation, live-value lifetime, PRF reads/writes, bypass hits, recovery cycles, and retirement bandwidth. Explain a plateau: once the issue queue or cache miss capacity limits progress, extra registers alone may do nothing. Compare data moved at CPU9 retirement with CPU10 map updates, including the new PRF port cost.

## Graduation

Complete [verification](verification.md), [assessment](../../docs/assessment.md), and [source attribution](../../docs/sources.md). Prove a conservation statement over free and owned registers, with explicit reserved/alias categories. Demonstrate nested branch recovery with wraparound and delayed writeback. Explain why a newer map entry does not make an old value dead, why a generation number cannot rescue overwritten data, and why recovery must repair both naming and allocation.
