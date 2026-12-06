# First lab: watch one instruction become architectural state

Start with [CPU1](../cores/cpu01/README.md) and its [interface contract](../verification/cpu01-contract.md). You need basic binary arithmetic, combinational versus sequential logic, and familiarity with `always_comb`, `always_ff`, and nonblocking assignment. You do not need an existing RISC-V toolchain: the first tests construct instruction words in SystemVerilog.

## Run the baseline

```sh
make bootstrap
make test CPU=1 SEED=1
make test CPU=1 SEED=42
make uvm CPU=1 TEST=cpu01_smoke_test SEED=1
```

The standalone bench checks architectural retirement against a separate instruction interpreter. UVM adds reusable transaction-level stimulus, independent bus observations, functional coverage, and fault/reset campaigns. Both use the same *independent* reference model; that is useful reuse, but it means agreement between the two benches is not agreement between two independently authored ISA models.

The core does not execute one instruction every cycle. It fetches a word, decodes it, performs the operation, optionally completes a data-memory transaction, and reports the result at retirement. A load has to wait for its response. Backpressure can lengthen the wait without changing the eventual architectural result.

## Predict before looking

Consider this instruction sequence. The notation is RISC-V assembly for explanation. Add it as a named case using the bench's SystemVerilog encoders before expecting this exact waveform; it is not a selectable built-in program.

```asm
addi x1, x0, 5
addi x2, x1, -2
add  x3, x1, x2
addi x0, x3, 9
ebreak
```

Before running, write the expected retired PCs, register destinations, and values. With reset PC zero and four-byte instructions, the first three PCs are 0, 4, and 8, with `x1=5`, `x2=3`, and `x3=8`. The fourth instruction retires without changing `x0`. The terminal EBREAK produces the course execution environment's breakpoint event. CPU1 halts on that event; it has no privileged trap handler.

For a load/store variant, place a data address outside the instruction image, store a word, and load bytes from its four offsets. Predict the byte values and sign extension before tracing. Remember that the bus address is word aligned, while the retirement record preserves the effective byte address and byte-lane masks. This distinction becomes essential when caches and forwarding are introduced.

## Follow the implementation

Read these files in order:

1. [cpu01_pkg.sv](../rtl/cpu01_pkg.sv): decode, operation, and retirement types.
2. [rv32i_decode.sv](../rtl/rv32i_decode.sv): legal encodings and immediate formation.
3. [rv32i_alu.sv](../rtl/rv32i_alu.sv): arithmetic, comparison, and shift semantics.
4. [cpu01_core.sv](../rtl/cpu01_core.sv): state changes and memory handshakes.
5. [cpu01_ref_pkg.sv](../tb/cpu01_ref_pkg.sv): the separate architectural interpreter.
6. [cpu01_tb.sv](../tb/cpu01_tb.sv): program construction, memory response, and checks.

Do not use the interpreter to predict the waveform's cycle count. It specifies what an instruction means; the RTL and memory delays determine when that result becomes visible. That separation lets the same architectural comparison survive a pipeline redesign.

## Observe delays and faults

```sh
build/fast/cpu01_tb +SEED=1 +NO_STALLS
build/fast/cpu01_tb +SEED=20261205 +MAX_DELAY=31
build/fast/cpu01_tb +SEED=1 +VCD
make uvm CPU=1 TEST=cpu01_fault_test SEED=1
make uvm CPU=1 TEST=cpu01_reset_test SEED=42
```

The bench prints the result and writes `build/cpu01.vcd` when requested. Open the dump in a waveform viewer. Inspect the clock, reset, request valid/ready, response valid/ready, PC and retirement record. A request transfer occurs only when both request valid and ready are sampled high. A response is a separate transfer. While a valid item is blocked, its payload must remain unchanged.

For the fault test, identify the faulting instruction and prove that no later instruction changes a register or memory. For reset during a transaction, identify the cancellation boundary. Both the core and this teaching memory fabric reset together; a production interconnect that survives core reset needs explicit transaction-generation or drain rules.

## Your first modifications

Add a directed program that distinguishes signed from unsigned comparison. Then add one that distinguishes arithmetic from logical right shift on a negative value. Explain why a test using only positive values misses the second error.

Next, temporarily introduce a local arithmetic error and confirm the checker reports the first bad retirement with its PC and expected result. Revert the mutation. The existing `cpu01_mutation_test` deliberately corrupts the *monitor's observed result* to test the scoreboard path; the recorded standalone mutation experiment also changed the DUT arithmetic shift itself. These test different failure boundaries.

Finish the lab by explaining one passing trace and one failing trace without referring to the testbench's final PASS line. You are ready for CPU2 when you can separate instruction semantics, transfer timing, and architectural commitment.

## Continue with the implemented CPU2 pipeline

Read the [CPU2 lesson](../cores/cpu02/README.md), [interface and pipeline contract](../verification/cpu02-contract.md), and [scenario plan](../cores/cpu02/verification.md). Its ISA and terminal fault behavior stay the same, while IF/ID/EX/MEM/WB overlap and separate instruction/data ports allow independent traffic. CPU2 has recorded passing standalone and UVM campaigns; CPUs3–28 remain planned. The [CPU2 validation record](cpu02-validation.md) distinguishes measured scenario evidence from remaining coverage and formal obligations, including its open UVM AUIPC bin.

```sh
make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=42
build/cpu02/fast/cpu02_tb +SEED=1 +VCD
make regress CPU=2
make coverage CPU=2
make report CPU=2
```

The waveform is `build/cpu02/cpu02.vcd`; logs are under `build/cpu02/results/`. The complete regression is a prerequisite for the report. `make regress-all` runs CPU1 and CPU2 serially. Omitting `CPU` selects CPU1, and selecting a planned CPU fails explicitly rather than reporting an empty pass.

First trace a dependency chain through the MEM and WB forwarding paths. Use distinct values for two older writes to the same destination, and explain why the youngest matching producer wins. Then trace a load whose consumer reaches EX before the response arrives. The consumer must wait for that load rather than take a matching but older WB value. Compare the `ex_fire` event with forwarding selections: a selected mux value during a stall is not evidence that the instruction consumed it.

Next follow a taken branch while a wrong-path fetch is blocked or outstanding. The presented request must retain its payload; its eventual response is discarded. Trace the fetch's accepted-request ID through response, admission or discard, and retirement. Two instructions with the same binary word still have different ownership. Finally inject an older data fault while younger work waits in the pipeline: the oldest fault wins and younger register or store effects must not escape.

The [UVM guide](uvm.md) explains the accepted-request scoreboard, independent fetch ownership and clock sampling needed to check those cases. CPU2's random UVM programs and four reset trigger classes complement the standalone suite's paired-image experiment and ten reset phases; running one test does not close all twelve scenario specifications.
