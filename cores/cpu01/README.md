# CPU1 — Tiny multicycle RV32I

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status: implementation stage.** The [repository status](../../README.md) records the available RTL, run commands and tested scope. This lesson describes the complete graduation target; passing the starter regression alone does not establish every target below.

**Prerequisites:** binary arithmetic, Boolean logic, registers, synchronous state machines and basic SystemVerilog. **Next:** [CPU2](../cpu02/README.md). Read the [source provenance](../../docs/sources.md) and [common assessment gates](../../docs/assessment.md).

## The problem this machine solves

A CPU is a state-transition system that interprets an instruction stream. Begin with one instruction in flight so that every change has an identifiable cause. The question is not yet how to overlap work: it is how a binary encoding causes the right register, PC or memory update, even when memory takes several cycles.

The architectural state is the software-visible state. Instruction registers, operand latches and the controller state are implementation state. Two machines may use different numbers of cycles while producing the same architectural retirement sequence. That distinction is the comparison boundary for the entire curriculum.

## State and dataflow

Build a PC, instruction register, 32-entry integer register file, immediate generator, shared ALU, branch comparator, byte formatter and controller. A useful conceptual sequence is fetch request, fetch response, decode, execute, optional data request/response, and retire. The actual RTL may combine steps if its timing and memory contracts allow it.

A ready/valid request transfers exactly once when both signals are asserted. Before acceptance, keep its address, command, data and byte strobes stable. After acceptance, retain enough state to recognize the corresponding response. A memory wait is not permission to issue the same store repeatedly.

Consider memory bytes at `0x100` beginning with `0x80`. Execute `addi x1,x0,256`, `lb x2,0(x1)`, then `lbu x3,0(x1)`. The address calculation is identical for the loads. The formatter produces `0xffffff80` for the signed byte and `0x00000080` for the unsigned byte. The distinction belongs to instruction semantics, not memory contents. Trace each instruction's PC, accepted request, returned byte, destination value and next PC.

Now make the data response arrive seven cycles late. The result and retirement order must remain identical; only timing changes. A second exercise stores one byte into a word and demonstrates that the remaining bytes survive. The [RV32I specification](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html) is the authority for encodings, register behavior, immediates, control transfers and load/store semantics.

## Faults, reset and the execution environment

Define the execution-environment interface before coding traps. A teaching core may stop with a precise trap record instead of implementing the privileged machine architecture introduced at CPU4. State this explicitly: a halt/trap output is not an implementation of `mtvec`, `mret` or operating-system exception delivery.

Reject unsupported encodings deterministically. Specify instruction and data misalignment behavior, access errors, reset-vector alignment, and what reset does to accepted transactions. A load to `x0` still performs the memory access and can fault; suppressing its destination write must not suppress its architectural effects. A failed load must not replace its destination register. A failed store needs a memory contract that prevents an unreported partial write.

## Historical connection

Berkeley's [RISC I design report](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1982/5449.html) connects a deliberately manageable instruction set to implementable hardware and student-led design. CPU1 applies that educational principle to RISC-V; its multicycle controller is a curriculum choice, not a reproduction of RISC I.

## Incremental SystemVerilog work

1. Specify instruction classes and the retirement record in an SV package. Keep raw instruction and PC available until retirement or fault.
2. Implement and unit-test immediate formation, signed/unsigned comparisons, shifts and byte selection independently.
3. Add the register file with explicit `x0` handling, then the controller and memory transactions. Use clocked state updates and complete combinational defaults.
4. Write an independent sequential SV reference model. Avoid sharing the DUT decoder with the checker: the same decode bug could otherwise agree with itself.
5. Add a programmable-latency SV memory model, error injection and a small program whose results are observable through retirement and memory signatures.

All hardware, testbench and reference behavior is SystemVerilog. External assemblers may produce workload images, but are not hidden CPU implementations.

## Verification obligations

The [stage verification plan](verification.md) maps the full graduation target to stable UVM scenario IDs, independent checkers, coverage, and assertion/formal obligations. Execution evidence must identify which planned scenarios are actually covered.

Check that `x0` remains zero, no instruction retires twice, no response appears without an accepted request, and architectural writes belong to a valid successful instruction. Compare retirement against the sequential model rather than internal cycle numbers.

Exercise every implemented opcode and legal operand class, shift amounts at boundaries, negative immediates, signed minimum values, all byte positions, taken/untaken branches, `JALR` targets, illegal function fields, delayed fetches, delayed stores and reset near a handshake. Include incorrect programs to demonstrate that the checker fails. Report architectural-test coverage separately from claims of ISA completeness.

## Measurement, ablation and exit

Measure cycles per instruction by class, memory-wait cycles, synthesis resource use and the longest combinational path. Compare a shared ALU with a separate address adder using identical programs and memory timing. Explain whether saved cycles justify added hardware.

Graduate only with an explicit supported-ISA/EEI table, reproducible tests, no unexplained mismatches, and the common gates appropriate to the implemented scope. Be able to answer: Why is an instruction's execution latency different from throughput? Which state must survive a delayed response? Why can an instruction that writes `x0` still matter? Which single-instruction waits will CPU2 try to overlap?
