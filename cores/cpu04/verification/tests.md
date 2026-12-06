# CPU4 verification: a protected MCU platform

CPU4 reuses CPU3's cached RV32IMC instruction engine and adds machine/user
privilege, architectural CSRs, PMP, resumable traps, interrupts, and a small
peripheral/DMA system. Verification follows those boundaries: actual privileged
programs run through the pipeline, direct unit tests exercise difficult device
states, and a complete firmware image runs through the connected SoC.

## Executable layers and what they establish

| Layer | Source | Checks |
| --- | --- | --- |
| Protected core | `cores/cpu04/tb/cpu04_tb.sv` | 42 programs with independent retirement and complete CSR-state comparison on every active clock. Covers scenario IDs V001–V006, V011, and V012. |
| CSR/PMP/peripheral/fabric units | `cores/cpu04/tb/cpu04_unit_tb.sv` | Direct access suppression, PMP boundaries/locks, interrupt priorities, timer rollover, UART FIFO behavior, GPIO acknowledgements, DMA validation/firewall/errors, and active reset. |
| Complete firmware integration | `cores/cpu04/tb/cpu04_soc_tb.sv` | Boot from the testbench-loaded RAM image, enter U mode, handle a denied store and ECALL, copy eight DMA bytes, wake from a timer interrupt, print `BOK` plus newline, and halt/step/resume. |
| UVM | `cores/cpu04/verification/uvm/cpu04_uvm_pkg.sv` | A protected-core specialization of the common cached-core environment, with an independent privileged scoreboard, clock/state monitors, constrained stimulus, functional coverage, and negative checker tests. |

CPU3's 40 RV32I, eight M, and 26 compressed operation-family regression remains
a required shared-engine check. CPU4's protected-core regression focuses on the
new platform behavior and does not relabel its smaller instruction mix as a
complete repeat of CPU3's instruction matrix.

The generated evidence is the authority for the exact build, seeds, executed
UVM classes, and coverage results. Passing scenario IDs mean their documented
checks executed; they do not mean all combinations of privilege, instruction,
cache state, interrupt timing, and reset timing have been exhausted.

## Architectural oracle and timing contract

`cores/cpu04/tb/cpu04_ref_pkg.sv` defines `cpu04_reference`, which extends the
independent CPU3 oracle. The model computes CSR access legality, read-modify-write
values, WARL transformations, privilege, trap entry, MRET, interrupt priority,
and PMP ranges itself. It imports common transport types but calls no DUT CSR,
PMP, ALU, or decoder function.

The model API separates time from instruction retirement:

```systemverilog
// Before the edge's retirement observation:
reference.tick(driven_time, software_irq, timer_irq, external_irq);

// After the edge, for a normal instruction or synchronous exception:
expected = reference.step(fetch_error, data_error, fetch_fault_address);

// For an independently monitored interrupt-entry event:
expected = reference.interrupt_event();
```

`tick` samples the previous cycle/retirement counters and the externally driven
time, then advances the independent cycle counter. `step` applies the
architectural operation and retirement-counter update. An explicit counter
write overrides the implicit update using the pre-edge value of the other
half. A write to `mcountinhibit` uses the old inhibit state for the instruction
that performs the write. The suite checks inhibited counters, low-half
rollover, high halves, aliases, and user counter permissions with actual CSR
instructions.

The model's `arch` value is compared against the complete DUT CSR snapshot on
every active clock, including cycles without a retirement. Time and interrupt
inputs come from the testbench, rather than a DUT CSR read being used as its own
expected answer. An interrupt monitor identifies that an entry occurred; the
oracle independently requires eligibility, chooses its cause, computes the
vector, and checks all state changes.

Architectural order counts successful instructions. A synchronous trap or an
interrupt event uses the current order without incrementing it. CPU4 trap
events retain the faulting instruction PC and identify the trap vector in
`next_pc`. User ECALL has cause 8, machine ECALL has cause 11, and interrupt
events carry no instruction or memory/register effect. MRET and both legal WFI
forms are executed and checked as instructions.

## Protection and memory ownership

The independent PMP model implements 16 entries with four-byte granularity,
OFF/TOR/NA4/NAPOT addressing, the first intersecting entry, complete access
containment, permissions, locks, and widened address arithmetic. The protected
core programs exercise all three active range forms and byte/halfword/word
loads. A 32-bit instruction at address 0x20e crosses a protected range ending
at 0x210; the expected trap reports instruction PC 0x20e and fault address
0x210.

The tests prime a data line, then program a denial and access that address in
the relevant mode. CPU4 serializes protection changes and performs cache
maintenance, so these tests establish that preexisting data cannot bypass the
new policy. They are not described as retaining a line across a policy update
when the implementation intentionally invalidates it. Separate denied-device
and locked-TOR cases count external requests and require zero requests to the
forbidden address.

Architectural and physical backing memories remain separate. A successful
architectural store updates the model; a successful completed bus write updates
the endpoint. Dirty writebacks must have an older retired owner and the correct
data. Tests that finish with FENCE.I compare all backing RAM bytes against the
independent architectural state. This catches wrong-path younger stores as
well as missing older stores around an exception.

The full SoC test extends the same model with independently predicted device
reads. Its DMA checker verifies source bytes and externally completed writes,
then updates the model's uncached shared-buffer bytes. Device reads are paired
with the access that produced them; the checker never accepts a DUT execution
result as the reference value for an instruction.

## Scenario matrix

| ID | Protected-core programs | Unit / complete-SoC checks |
| --- | --- | --- |
| CPU04-V001 | All six CSR instruction forms; x0 and immediate suppression cases; source/destination aliasing; unsupported and read-only CSR writes; WARL fields; explicit counter writes, aliases, inhibition, and rollover. | Direct CSR access controls and fixed-ID/misa behavior. |
| CPU04-V002 | Machine ECALL, EBREAK, illegal instructions, load/store alignment faults, load/store bus errors, fetch errors, and compressed EBREAK. Each precise-fault program places an older store before the fault and a younger store after it. | Complete firmware denies a U-mode device store and checks the peripheral retains its old value. |
| CPU04-V003 | MRET into U, user ECALL handler return, user MRET/CSR/WFI/counter denials, enabled user counters, MPRV clearing on return, and nested M-mode traps with software save/restore. | Trap-stack unit checks and firmware user/machine transitions. |
| CPU04-V004 | TOR, NA4, and NAPOT data permissions across access widths; first denied byte at the range boundary; a split instruction cannot combine permission from separate ranges. | PMP intersections, partial matches, address wraparound, and unlocked M-mode behavior. |
| CPU04-V005 | Preexisting-cache-data denial, locked entries, overlapping entries, locked-TOR predecessor-address protection, ignored writes to locked state, and a denied MMIO store with zero external requests. | Entry-15 address WARL and reserved W-without-R configuration handling. |
| CPU04-V006 | Software/timer/external IRQs arriving while DIV is busy; simultaneous pending-source priority; MIE disabled; an older CSR disabling MIE before entry; an older load fault winning over IRQ; M WFI wake with global MIE off; U WFI interrupt eligibility. | Direct/vectored target and enable checks, plus a real SoC timer interrupt after observed WFI sleep. |
| CPU04-V007 | The core fixture drives time independently and verifies CSR time reads. | Real 64-bit timer low-half rollover, compare reprogramming, level interrupt clearing, and software-interrupt register semantics. |
| CPU04-V008 | Protected-core access rejection is checked before a device request can issue. | Full UART TX FIFO stalls without a premature write; RX reads pop once despite a held response; empty reads; GPIO input synchronization, pending state, W1C, and byte strobes. Firmware checks the four-byte console sequence. |
| CPU04-V009 | The core shares CPU3's independently checked memory semantics. | Eight-byte unaligned DMA copy with exact write count, independent payload checks, completion/W1C IRQ, and an actual firmware copy through the uncached shared region. |
| CPU04-V010 | CPU PMP state is checked independently of DMA behavior. | Invalid/zero/overflowing/overlapping descriptors, DMA bus-read errors, and a direct fabric-master bypass attempt into MMIO verify the separate DMA firewall. |
| CPU04-V011 | Halt requested while DIV is active; quiescence while halted; exactly one retirement after step; resume reaches the expected final register value. | The fully connected SoC also halts, steps one instruction, resumes, and halts again after firmware completion. |
| CPU04-V012 | Cold reset while arithmetic or a data refill owns work; a changed program must observe reset CSRs, M mode, and no old result. | Joint reset during an owned DMA memory response clears fabric ownership, PMP locks, FIFO/peripheral state, and DMA activity. |

V007–V010 are covered by the peripheral and SoC executables; the core executable
does not print fabricated hit counts for hardware it does not instantiate.
The suite rejects absent required core IDs, missing CSR forms, zero synchronous
or asynchronous traps, absent MRET/PMP denial classes, and absent debug/reset
checks. UVM functional-bin closure is reported separately from these directed
scenario gates; unhit UVM bins remain visible.

## Running and interpreting the results

Use the repository Make targets to obtain the correct shared-engine source
order and pinned Verilator/UVM releases. The protected-core binary accepts
`+SEED=N`, `+MAX_DELAY=N`, `+NO_STALLS`, and `+VCD`. The complete-SoC binary accepts
`+SEED=N`, `+MAX_DELAY=N`, and an optional `+FIRMWARE=path`.

The 42-program protected-core suite compares 723 architectural events for each
of its tested timing configurations. The complete firmware's count varies
with delays because polling loops execute different numbers of instructions;
its fixed checks are the three intended trap events, eight copied DMA bytes,
four console bytes, real WFI sleep, and successful debug control. Refer to the
evidence for exact per-run counts after the current source revision is built.

`+MUTATE_TRACE` flips an observed destination bit in the protected-core checker
path. A valid negative result prints `MUTATION_TRIGGERED` and then fails with
`CPU04_DIFF`. It is a checker-sensitivity test, not an RTL mutation or a proof
of architectural completeness. UVM has separately named negative checks for
its retirement, forbidden-store, and duplicate-device-ownership paths.

## Scope and normative references

The ISA pin is **20250508**. [Zicsr v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/zicsr.html)
defines the six CSR operations and their read/write suppression rules. The
[machine-level ISA v1.13](https://docs.riscv.org/reference/isa/v20250508/priv/machine.html)
provides the trap stack, return, interrupt, counter, and PMP semantics used to
write the independent oracle. The platform's exact CSR subset, WARL choices,
device map, reset contract, and debug interface are specified in the adjacent
implementation contract.

The console is a UART byte-FIFO transport; the project does not claim a
baud-rate serial waveform implementation. Firmware is loaded into external
RAM by the simulation environment; this is not an immutable ROM boot chain.
The DMA buffer is uncached and has no hardware coherence claim. Reset is a
joint cold-reset contract, and the debug pins are a teaching interface rather
than a claim of RISC-V Debug Specification compliance.

The included firmware demonstrates a protected application, trap handlers,
interrupt wakeup, devices, and DMA. It does **not** establish an RTOS boot,
context-switching kernel, privilege-security certification, formal proof,
architectural certification, or an FPGA timing result. These remain separate
graduation gates and should not be inferred from the passing regressions.

## Inherited UVM instruction and trap closure

`cpu04_csr_test` preserves the four CSR programs and adds the 26 inherited compressed instruction families, an M/arithmetic program, the byte-lane/cache program and five precise synchronous-fault programs. The compressed breakpoint contributes a real breakpoint trap; the other directed fault cases exercise instruction access, load alignment, load access, store alignment and machine ECALL. Trap handling uses real `mtvec`/`mepc`/`mcause`/`mtval` CSR instructions and MRET. A fixed resume address avoids returning into the failing instruction-cache line.

The inherited arithmetic/cache streams remove only their CPU3 terminal sequence before installing CPU4's normal stopping boundary. Every retirement remains checked by the CPU4 privilege-aware independent model, and the memory agent retains separate architectural and backing bytes. The [requirements ledger](requirements.json) keeps each full graduation cross explicit.
