# CPU2 — Five-stage pipeline

**Status: curriculum defined; RTL not implemented.** The modules and experiments below are implementation assignments. **Prerequisite:** [CPU1](../cpu01/README.md). **Next:** [CPU3](../cpu03/README.md). Keep the [source provenance](../../docs/sources.md) and [common assessment gates](../../docs/assessment.md) alongside this lesson.

## The previous bottleneck

CPU1 leaves hardware idle while one instruction moves through its steps. CPU2 overlaps instruction fetch, decode, execution, memory access and writeback. The architectural program remains sequential; the implementation now contains several partially completed instructions.

Ideal steady-state throughput can approach one instruction per cycle without making an individual instruction finish in one cycle. Real throughput depends on whether hazards, memory delays and redirects prevent useful overlap. Treat “five stages” as a concrete starting design, not a universal property of RISC processors.

## State and dataflow

Each pipeline register carries a valid bit, instruction PC, original encoding, operands or operand identifiers, destination, control information and fault metadata. A bubble is an invalid entry. A stall preserves a valid entry. A kill invalidates work that must not become architectural state. These are three different operations.

For `addi x1,x0,7; add x2,x1,x1; sub x3,x2,x1`, decode may read an old architectural register value because the producer has not reached writeback. Forward the youngest older matching result that is actually available. Compare both destination identity and validity; an invalid instruction or a write to `x0` must not become a forwarding source.

Replace the first instruction with `lw x1,0(x4)`. Its result appears after the memory response, not after address generation. If the following `add` needs it in EX before that response, insert a load-use interlock. Forwarding moves an existing value; it cannot create a value before memory supplies it.

Write a cycle table for both programs. Mark the source of each operand and every valid/ready transfer. Then delay the load response and show how backpressure propagates upstream without overwriting a stalled instruction. The [RISC-V ISA](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html) remains unchanged; the added behavior is entirely microarchitectural.

## Redirects, exceptions and stores

A resolved branch determines which younger entries are invalid. Killing a fetch request does not necessarily cancel a request already accepted by memory. Keep a request identity or a discarded-response state so a late wrong-path response cannot masquerade as the redirected instruction.

Define simultaneous-event priority. An older fault must dominate a younger branch redirect. A stall must not prevent killing an invalidated instruction. Once a store is externally visible, flushing cannot undo it: authorize stores only when older work cannot still invalidate their architectural position. In the initial pipeline this may be a conservative ordered gate.

For `lw x1,bad_address; sw x2,0(x3)`, inject a late load error. The store must never modify memory. Carry the load's PC to the trap record even if the fetch PC is far ahead. [Smith and Pleszkun's precise-interrupt work](https://american.cs.ucdavis.edu/academic/readings/papers/smithpleszkun.pdf) is the historical bridge from overlapped execution to an exact sequential architectural boundary.

## Historical connection

Classic RISC pipelines made short, regular stages and compiler-visible performance effects central to processor design. Study the [Berkeley RISC I report](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1982/5449.html) for that design context. CPU2 keeps RISC-V's architectural semantics: it does not introduce historical branch delay slots or require software to insert correctness NOPs.

## Incremental SystemVerilog work

1. Define packed stage bundles and a single documented transfer rule for each boundary. Preserve CPU1's retirement interface.
2. Implement an initially conservative interlocked pipeline that stalls on all unavailable operands. Verify it before optimizing bypasses.
3. Add EX and writeback forwarding, newest-producer priority, store-data forwarding and load-use handling one path at a time.
4. Add branch redirects and late-response rejection. Separate branch target generation from instruction-memory response ownership.
5. Preserve fault provenance and the store authorization rule; add counters for useful stage occupancy, hazard stalls and redirects.

Keep the sequential SV checker independent of these stage decisions. Matching pipeline registers between DUT and checker would defeat the abstraction.

## Verification obligations

Construct a dependency matrix covering each source position and destination distance, including two older instructions writing the same register. Check `x0`, branch operands, store addresses and store data separately. Assert that a killed instruction never retires or writes memory, stalled payload remains stable, and accepted instructions are neither lost nor duplicated.

Adversarial cases include branch-plus-load stall, older access fault plus younger branch, redirect during fetch backpressure, reset during outstanding fetch, a late response after redirect, and consecutive dependent stores. Randomize request acceptance and response latency independently within the documented bus contract. Compare all architectural retirements against CPU1's specification model.

## Measurement, ablation and exit

Measure IPC, load-use stalls, branch penalty, occupancy and achieved clock timing. Compare all-interlock and forwarding configurations, then compare early and late branch resolution. Report both cycles and frequency: a large bypass mux may reduce cycle count while extending the critical path.

Graduate when the CPU1 software/EEI contract is preserved, adversarial control-flow tests pass, and every stage's stall/kill priority can be explained from a waveform. Explain why a load can block its consumer but not necessarily independent work, why correct forwarding chooses the youngest older producer, and why precise exceptions constrain store timing. CPU3 will expose the next bottleneck: frequent trips to slow memory.

The [stage verification plan](verification.md) defines stable UVM scenario IDs, independent checking, coverage crosses, and assertion/formal obligations for the complete graduation target. Planned tests require explicit execution evidence before being reported as passed.
