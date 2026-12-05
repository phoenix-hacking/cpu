# CPU7 — Dual-issue in-order superscalar

**Status:** curriculum defined; this stage's RTL and verification suite are not implemented yet. Prerequisite: [CPU6](../cpu06/README.md). Next: [CPU8](../cpu08/README.md).

## Width exposes dependencies and control flow

CPU6 obtains throughput from two software threads. CPU7 improves each core's ability to process one instruction stream: fetch, decode, issue, and retire up to two architectural instructions per cycle. It retains the RV64, privilege, translation, FP, and two-core platform contract. Width is a maximum capacity, not a promise of IPC=2.

Begin with one older lane and one younger lane. The issue decision must consider source dependencies, destination conflicts, execution-port compatibility, memory ordering, and exceptions together. If only the younger instruction is eligible, the initial strictly in-order policy waits; skipping the older instruction is the subject of CPU8. Allowing a pair must reserve every required resource atomically so that one lane cannot disappear after the other has advanced.

## Worked pairing example

Consider four instructions:

```asm
addi x5, x0, 7
add  x6, x5, x7
sub  x8, x9, x10
sd   x8, 0(x11)
```

The second instruction depends on the first. A simple two-ALU machine still cannot execute both simultaneously unless the younger lane has a defined same-cycle dependent path that meets timing. The baseline rejects that pair. The independent `sub` may pair with the `add` once the latter becomes oldest and its source is available. The store depends on `x8`; its address and data readiness are distinct even though this stage initially handles them conservatively.

Two independent loads also cannot pair if the core has one data-cache port. A branch in the older lane can invalidate the younger instruction; a branch in the younger lane cannot erase the older instruction's legitimate completion. Two writers to the same architectural destination require an explicitly ordered policy: initially reject them, then optionally demonstrate younger-wins writeback with full proof of exception ordering.

## Branch prediction as an integrated decision

Introduce a tagged BTB, a two-bit bimodal direction table, and a return-address stack. Add gshare as a controlled replacement for bimodal. A direction predictor answers taken/not-taken; the BTB identifies a branch and supplies target/type information; the RAS predicts a particular class of indirect targets. A correct direction with the wrong target is still a wrong next PC. [BOOM's next-line predictor documentation](https://docs.boom-core.org/en/latest/sections/branch-prediction/nl-predictor.html) is a useful decomposition.

For gshare, compute an index from the branch PC and the history that existed when prediction occurred. Save that index and history metadata. Training with the current, later history updates the wrong context. Speculatively advance history when predicting, and restore it on a wrong path. A resolved branch can be correct while belonging to an older branch's wrong path; choose a training policy deliberately.

A fetch group may contain two control-flow instructions. Select the first predicted taken instruction in program order, mask following slots, and preserve each instruction's original PC and length. RISC-V compressed instructions mean two instructions need not occupy eight bytes. Calls and returns are inferred from the ISA's link-register conventions, including the alternate link register; they are not separate universal opcodes. See [RV32I control-transfer conventions](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html).

## State and recovery

Every pipeline bundle needs per-lane valid, exception, PC, instruction length, destination, and memory metadata. “Bundle valid” alone cannot express an older valid instruction beside a younger killed one. Retirement accepts only an oldest contiguous prefix; a younger successful result must wait behind an older fault or unresolved operation. Retain full privilege and FP flag precision.

On a branch miss, cancel younger instructions and their outstanding response identities. Restore predictor history and RAS state according to the checkpoint policy. A request accepted before the redirect may still respond later; response arrival cannot revive its killed lane. Include interrupt entry with a partially completed bundle in the architectural boundary definition.

## Build and historical experiment

Implement `pairing_rules`, a two-lane decode bundle, register-file port arbitration, result forwarding, and dual retirement first with prediction disabled. Then add `btb`, `bimodal`, `gshare`, and `ras`, testing each independently before combining them. Retain the CPU6 interconnect and run both one-active-hart and two-active-hart configurations. All stimulus, instruction generation, and checking remain SV/UVM.

Two-level prediction and superscalar issue developed as responses to different throughput constraints. [Yeh and Patt's original work](https://users.cs.duke.edu/~lkw34/papers/yeh-2level_brpred-micro1991.pdf) is a historical reference for learning correlation. The stage is an educational combination, not a replica of one commercial RISC processor.

Measure accepted pairs, rejection reasons, retired IPC, branch-direction MPKI, target misses, recovery cycles, and active register ports. Compare one lane versus two on independent arithmetic and serial dependency chains. Compare predictors at equal total state budgets, including tags/history/RAS where applicable. A larger direction table cannot repair a missing BTB target, and a wider backend cannot hide a permanently starved fetch stream.

## Graduation

Satisfy [verification](verification.md), [assessment](../../docs/assessment.md), and [source-provenance](../../docs/sources.md) requirements. Show a cycle trace for RAW, same-destination, one-port, branch, and exception pairing decisions. Explain why width increases the number of arbitration and recovery combinations, why architectural IPC differs from lane utilization, and why gshare's saved lookup context matters even when its arithmetic is only an XOR.
