# CPU5 — RV64 application processor

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU4](../cpu04/README.md). Next: [CPU6](../cpu06/README.md).

## The change in the machine

CPU4 protects a small physical address space. An application processor must run mutually isolated programs, translate their addresses, save richer architectural state, and give an operating system a precise account of faults. This stage chooses RV64IMAFDC with Zicsr/Zifencei and M/S/U privilege, Sv39, a shared-ready L2, and a documented Linux boot platform. F and D are part of this curriculum's chosen application-processor scope; they are not a claim that every minimal Linux configuration requires floating-point hardware.

This is deliberately several milestones under one canonical stage. Finish each milestone's checks before combining them. A boot log cannot diagnose whether a later failure originated in signed arithmetic, page permissions, an interrupt, or an incorrectly rounded conversion.

## Five implementation milestones

1. **RV64 integer foundation.** Parameterize datapaths and interfaces deliberately. `ADDW` computes a 32-bit result and sign-extends it to 64 bits; it does not preserve the old high half. Revisit shift masks, immediates, multiplication halves, divide corner cases, load extension, and compressed encodings. RV32 and RV64 decode tables differ. Maintain a separately decoded SV architectural model.
2. **Atomic and ordering contract.** Implement LR/SC, AMOs, acquire/release bits, and fences. A reservation records a defined physical granule and can fail for implementation-permitted reasons; SC must never report success without performing its conditional store atomically. Document eventual-success conditions for constrained LR/SC loops. A store buffer improves throughput only if its forwarding and ordering satisfy the [RISC-V A extension](https://docs.riscv.org/reference/isa/v20260120/unpriv/a-st-ext.html) and RVWMO.
3. **Floating-point state.** Add 32 FLEN=64 registers, F/D arithmetic and conversion, `fcsr`, rounding modes, accrued exception flags, NaN boxing, and privilege-controlled FP state. Use integer/bit-vector SV algorithms for the checking model: host `real` arithmetic is not an adequate bit-exact oracle for every rounding mode or NaN case. Serialize CSR changes initially. The [F specification](https://docs.riscv.org/reference/isa/unpriv/f-st-ext.html) defines the architectural contract.
4. **Privilege and translation.** Add S-mode CSRs, delegation, trap return, interrupt routing, `satp`, separate instruction/data TLBs, and an Sv39 page-table walker. Choose and document an allowed A/D-bit policy. Start with one walker and conservative invalidation; add ASIDs and superpages only after base-page permissions work. Follow the [supervisor specification](https://docs.riscv.org/reference/isa/v20260120/priv/supervisor.html).
5. **Platform integration.** Define RAM, ROM, UART, timer, interrupt controller, device tree, firmware/SBI boundary, and L2 interfaces. Bring up a tiny supervisor payload before an externally built kernel. Record binary hashes and tool versions. The [Linux boot requirements](https://docs.kernel.org/arch/riscv/boot.html) and [SBI specification](https://github.com/riscv-non-isa/riscv-sbi-doc) define software interfaces; neither substitutes for RTL verification.

## Worked translation and fault example

For Sv39 virtual address `0x0000000040001234`, the three VPN fields are `1, 0, 1`, and the page offset is `0x234`. Starting from the physical root in `satp`, the walker reads a level-2 pointer, then level-1 pointer, then a level-0 leaf. If that leaf maps physical page `0x80200000`, the result is `0x80200234`. Walker memory requests use physical addresses; recursively sending them through the same untranslated request path would deadlock.

Translation is more than adding the offset. Check virtual-address canonicality, PTE validity, the invalid `W=1,R=0` combination, access type, privilege, U permission, SUM/MXR behavior, and superpage alignment. A successful TLB lookup must retain enough permission information to make the same decision as a walk. Distinguish page faults from physical access faults during walks.

Now revoke execute permission while an instruction walk is outstanding. After the software-required synchronization, that old walk must not install a translation that resurrects execution permission. Use a translation epoch, cancellation, or a proven ordering scheme. An ASID tag separates contexts but does not by itself make every stale permission safe.

## Precise state and recovery

A faulting instruction contributes no forbidden memory effect and reports its original PC and cause. Older completed instructions remain visible; younger work is discarded. Interrupts are taken at a documented architectural boundary, even if a divider, floating-point unit, or walker is busy. FP exception *flags* ordinarily accrue in architectural state; do not turn every IEEE arithmetic exception into a processor trap.

Keep page-table updates, TLB invalidation, instruction synchronization, and data-cache coherence conceptually separate. `SFENCE.VMA` manages address-translation ordering; `FENCE.I` manages the local instruction stream. CPU6 supplies the remote coordination needed once another hart can retain old translations or instructions.

## Modules, experiment, and historical connection

Build `rv64_decode`, `atomic_unit`, `fp_execute`, `fp_csr_state`, `supervisor_csr`, `itlb`, `dtlb`, `sv39_ptw`, and `l2_cache` as separately reviewed SV units. Preserve the established ready/valid, transaction-identity, and retirement contracts. Hardware, UVM components, memory models, and reference models remain SystemVerilog; externally supplied firmware and OS workloads are test inputs.

Virtual memory and privileged operating systems precede modern RISC processors. This stage studies their integration into an in-order RISC-V machine; [CVA6 documentation](https://docs.openhwfoundation.org/projects/cva6-user-manual/index.html) is a modern comparison, not an imported implementation or a promise of identical behavior.

Measure TLB miss rate, walk-memory accesses, fence cost, L2 hit/miss latency, and useful execution time. Compare base pages with superpages, with identical mapped bytes and permissions. Separate cold boot time from steady-state application work. For FP, report latency, initiation interval, rounding correctness, and state-save cost separately.

## Graduation

Complete the [stage verification plan](verification.md) and [common assessment](../../docs/assessment.md). Demonstrate each milestone independently, then supervisor traps, user isolation, context switching, and a reproducible Linux boot. Explain why a stale TLB hit can violate protection even when RAM contains the correct PTE; why an AMO is not a load followed by an ordinary store; and why `ADDW`, NaN boxing, and FP flag retirement deserve distinct checkers. Keep evidence linked to [source provenance](../../docs/sources.md).
