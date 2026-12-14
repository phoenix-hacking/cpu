# CPU5 FP state and privilege interactions

This campaign adds finite full-core evidence for original requirements
CPU05-V008 and CPU05-V009. The actual CPU5 core, MMU, CSR block, FP execution
and L2 run instruction streams against the independently decoded SV RV64 model.
Every retirement, memory response and architectural CSR snapshot is checked.
The local checker applies the engine's conservative FS-dirty policy to a
successful FP store, decoded from the retired instruction. It does not copy
the DUT's status into the oracle; a disabled or faulted store remains forbidden.
This conservative tracking is permitted by the pinned
[RISC-V privileged specification](https://docs.riscv.org/reference/isa/v20250508/_attachments/riscv-privileged.pdf),
section 3.1's extension-context-status discussion.

The FP-state product includes all four FS values, eight operation classes,
trap/return before or after an operation, and CSR ordering. The operations are
FP divide with an independently sourced flag result, sign injection,
classification, FCSR write, flag set/clear, FP load and FP store. M-mode handlers
save a live FP register through memory, overwrite and reload it, and save,
alter and restore FCSR/status with actual instructions when FS is enabled.
FS=Off operations must trap without their prohibited effect. The golden divide
input comes from the unchanged, independently generated SoftFloat corpus.

The privilege product covers U/S/M origins, both delegation configurations,
ECALL/EBREAK/illegal instructions, MRET/SRET and TSR restriction, machine CSR
access, both global-enable values and direct/vectored trap mode. A separate
interrupt product covers six implemented interrupt sources under all those
origin/delegation/enable/vector combinations. Interrupts are injected after a
known instruction retires; the checker requires the expected trap or absence,
correct resume PC, privilege stack, cause, vector and state preservation.
Machine interrupt sources cannot delegate in the declared CSR implementation;
the matrix explicitly expects their machine destination despite attempted
delegation. Synchronous exceptions always use the base vector.
For a delegated TSR-prohibited SRET, the supervisor handler invokes a machine
ECALL service that clears TSR before the supervisor resumes the original
context. This exercises legal nested recovery instead of attempting another
prohibited SRET in the handler.

The companion CSR matrix checks 560 synchronous and 288 interrupt cells. It
crosses all implemented causes with origin, delegation, independent machine
and supervisor global-enable states, and vector mode. It checks trap records,
the relevant enable/privilege stack, target and return address, and WARL
delegation masks. ECALL causes are restricted to their actual origin; M-mode
instruction-page faults are excluded because M-mode fetch bypasses translation.
Data page faults in M-mode remain covered because MPRV can translate data.
The full-core runs connect these CSR decisions to real instruction, FP and L2
execution; the CSR-boundary product does not itself claim a new page-walker run.

Two schedules independently stall request acceptance and memory responses.
Coverage is emitted only after a program finishes with every expected target
and interrupt observed. Corrupted FP flags and privilege observations must
fail at the independent retirement checker. Neither negative run contributes
coverage. The finite matrices do not claim full-stage or formal closure.

```sh
python3 tools/cpu05-backlog3.py run --verilator /path/to/verilator --jobs 1
python3 tools/cpu05-backlog3.py check
python3 tools/cpu05-backlog3.py self-test
python3 tools/cpu05-backlog3-privilege.py run --verilator /path/to/verilator --jobs 1
python3 tools/cpu05-backlog3-privilege.py check
python3 tools/cpu05-backlog3-privilege.py self-test
```

The archive binds the exact sources, corpus, generation/link commands, binary
hash, individual commands, exit statuses and raw log hashes. Portable checks
need Python and committed files. Fresh simulation needs the pinned toolchain.
