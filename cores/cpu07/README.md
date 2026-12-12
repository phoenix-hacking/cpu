# CPU7 — Dual-issue in-order superscalar

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status:** executable width/prediction milestone implemented, with a two-hart coherent system and stage-specific standalone, unit and UVM environments. Full curriculum graduation remains open. Prerequisite: [CPU6](../cpu06/README.md). Next: [CPU8](../cpu08/README.md). See the [implementation contract](verification/contract.md), [executed-test mapping](verification/tests.md) and [validation record](validation.md).

## The executable milestone

CPU7 has two real integer ALU lanes. Eligible independent instructions read the pre-group register state, update two different GPR destinations, and retire in order on the same clock. The pairing unit rejects RAW and WAW hazards, reserved encodings, missing candidates and operations needing a serial resource. The second instruction is taken from the same aligned 64-bit fetch word, with 16-bit and 32-bit instruction lengths preserved.

The predictor combines a sixteen-entry tagged BTB, sixteen two-bit counters, selectable bimodal or four-bit gshare indexing, and an eight-entry return-address stack. It saves the lookup index/history and a complete RAS checkpoint for its one outstanding context. Its predicted PC drives a real speculative instruction fetch; a wrong address or a speculative translation/bus error cannot become an architectural result.

This milestone uses a serialized **group scheduler** inherited from CPU5: fetch/translation, decode, optional prediction-driven fetch, execute, and commit. It does not overlap several groups in an elastic superscalar pipeline. Prediction currently establishes correct fetch ownership and recovery; it can add cycles because the speculative request completes before the current group executes. The wider group genuinely executes two ALUs and retires two instructions, while memory, FP, M, privilege and control operations remain single-instruction groups.

The standalone suite compares one versus two lanes on identical arithmetic programs, then runs sixteen workload families on one and two active harts. Its separate integer interpreter, physical-memory endpoint, coherence-value ledger and unretired-store ledger check different failure modes. The predictor unit suite uses its own integer tables and RAS queues. The UVM environment drives program transactions through a class sequencer/driver and checks passive retirement, coherence and predictor observations in class scoreboards. See [verification details](verification/tests.md) for the exact boundary between these tests and the larger graduation plan below.

Run from this folder with `make regress`, `make coverage` and `make report`, or from the repository root with `CPU=7`. Generated reports retain unhit bins and source hashes. Inherit CPU5's architectural/FP/translation tests and CPU6's adversarial coherence/atomic checks before claiming completion of the full stage.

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

Availability also depends on instruction placement in this implementation. Both complete candidates must fit in the same aligned 64-bit fetch word. If the four instructions above start at an eight-byte boundary, `add` and `sub` straddle two words and therefore execute separately despite having independent results. Aligning those two instructions within one fetch word makes the dependency example eligible for a pair. This distinction separates the issue policy from the frontend's supply limit.

Two independent loads also cannot pair if the core has one data-cache port. A branch in the older lane can invalidate the younger instruction; a branch in the younger lane cannot erase the older instruction's legitimate completion. Two writers to the same architectural destination require an explicitly ordered policy: initially reject them, then optionally demonstrate younger-wins writeback with full proof of exception ordering.

## Branch prediction as an integrated decision

Introduce a tagged BTB, a two-bit bimodal direction table, and a return-address stack. Add gshare as a controlled replacement for bimodal. A direction predictor answers taken/not-taken; the BTB identifies a branch and supplies target/type information; the RAS predicts a particular class of indirect targets. A correct direction with the wrong target is still a wrong next PC. [BOOM's next-line predictor documentation](https://docs.boom-core.org/en/latest/sections/branch-prediction/nl-predictor.html) is a useful decomposition.

For gshare, compute an index from the branch PC and the history that existed when prediction occurred. Save that index and history metadata. Training with the current, later history updates the wrong context. Speculatively advance history when predicting, and restore it on a wrong path. A resolved branch can be correct while belonging to an older branch's wrong path; choose a training policy deliberately.

A future wider fetch group may contain two control-flow instructions. Select the first predicted taken instruction in program order, mask following slots, and preserve each instruction's original PC and length. The current implementation serializes control-flow instructions. RISC-V compressed instructions mean two instructions need not occupy eight bytes. Calls and returns are inferred from the ISA's link-register conventions, including the alternate link register; they are not separate universal opcodes. See [RV32I control-transfer conventions](https://docs.riscv.org/reference/isa/v20250508/unpriv/rv32.html).

## State and recovery

Every pipeline bundle needs per-lane valid, exception, PC, instruction length, destination, and memory metadata. “Bundle valid” alone cannot express an older valid instruction beside a younger killed one. Retirement accepts only an oldest contiguous prefix; a younger successful result must wait behind an older fault or unresolved operation. Retain full privilege and FP flag precision.

On a branch miss, cancel younger instructions and their outstanding response identities. Restore predictor history and RAS state according to the checkpoint policy. A request accepted before the redirect may still respond later; response arrival cannot revive its killed lane. Include interrupt entry with a partially completed bundle in the architectural boundary definition.

## Build and historical experiment

Implement `pairing_rules`, a two-lane decode bundle, register-file port arbitration, result forwarding, and dual retirement first with prediction disabled. Then add `btb`, `bimodal`, `gshare`, and `ras`, testing each independently before combining them. Retain the CPU6 interconnect and run both one-active-hart and two-active-hart configurations. All stimulus, instruction generation, and checking remain SV/UVM.

Two-level prediction and superscalar issue developed as responses to different throughput constraints. [Yeh and Patt's original work](https://users.cs.duke.edu/~lkw34/papers/yeh-2level_brpred-micro1991.pdf) is a historical reference for learning correlation. The stage is an educational combination, not a replica of one commercial RISC processor.

Measure accepted pairs, rejection reasons, retired IPC, branch-direction MPKI, target misses, recovery cycles, and active register ports. Compare one lane versus two on independent arithmetic and serial dependency chains. Compare predictors at equal total state budgets, including tags/history/RAS where applicable. A larger direction table cannot repair a missing BTB target, and a wider backend cannot hide a permanently starved fetch stream.

## Work through the executable design

1. Read `rtl/cpu07_pairing.sv` beside the independent policy checks in `tb/cpu07_unit_tb.sv`. Explain why the source-use tests distinguish OP-IMM from OP, why x0 creates no dependency, and why rejecting WAW simplifies precise writeback. Run `make unit-test` and find all eight policy reasons in the unit checks.
2. Read the candidate and retirement connections in `rtl/cpu07_core.sv`. Follow one pair through the shared engine and identify the two distinct register writes and consecutive order numbers. Run `make fast-regress` and compare the no-stalls width experiment. The independent program should benefit; the dependent body should still serialize.
3. Follow one gshare prediction in `rtl/cpu07_predictor.sv`: PC/history lookup, saved token/index/checkpoint, speculative state change, actual outcome and committed reconstruction. Predict which table entry changes before reading the unit oracle. Repeat for a return with an empty RAS and for a push into a full RAS.
4. Run `make uvm TEST=cpu07_prediction_test SEED=42`. Trace the passive monitor's pre-edge lookup and post-edge state sample into the class scoreboard. Explain why checking only the final next PC would miss a wrong saved index that corrupts future training.
5. Run `make uvm TEST=cpu07_reset_test SEED=42`. A declared interrupted epoch resets the harts, cache fabric and memory endpoint together while a request is outstanding. Explain which identities and checkpoints are discarded, and why this experiment does not establish safe independent hart reset while another hart retains dirty ownership.
6. Read both checker-negative tests in `verification/uvm/cpu07_uvm_pkg.sv`, then run `make uvm-regress`. The campaign requires exact detection of a corrupted younger order and a corrupted saved predictor index. A failure with a different ID is not accepted evidence for the intended checker.

The commands use the root pinned tools and manifest when invoked from this folder. The [scenario mapping](verification/tests.md) explains the generated programs, coverage goals and remaining tests; the [validation record](validation.md) contains measured results for a specific source snapshot.

## Graduation

Satisfy [verification](verification.md), [assessment](../../docs/assessment.md), and [source-provenance](../../docs/sources.md) requirements. Show a cycle trace for RAW, same-destination, one-port, branch, and exception pairing decisions. Explain why width increases the number of arbitration and recovery combinations, why architectural IPC differs from lane utilization, and why gshare's saved lookup context matters even when its arithmetic is only an XOR.
