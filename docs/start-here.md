# First lab: watch one instruction become architectural state

Start with [CPU1](../cores/cpu01/README.md) and its [interface contract](../cores/cpu01/verification/contract.md). You need basic binary arithmetic, combinational versus sequential logic, and familiarity with `always_comb`, `always_ff`, and nonblocking assignment. You do not need an existing RISC-V toolchain: the first tests construct instruction words in SystemVerilog.

CPU1–CPU13 have executable implementations. [CPU11](../cores/cpu11/validation.md) and [CPU12](../cores/cpu12/validation.md) have completed their declared finite curriculum qualification; the [publication history](cpu11-cpu12-publication.md) preserves the earlier recovery work. CPU13's current qualification status is recorded in its [validation page](../cores/cpu13/validation.md). Work inside each CPU's folder:

| CPU | New question | Main files |
| --- | --- | --- |
| [CPU1](../cores/cpu01/README.md) | What does one instruction change? | `cores/cpu01/rtl/`, `tb/`, and `verification/` |
| [CPU2](../cores/cpu02/README.md) | How can instructions overlap without using the wrong value? | `cores/cpu02/rtl/`, `tb/`, and `verification/` |
| [CPU3](../cores/cpu03/README.md) | Where does the newest byte live while caches and variable instruction lengths complicate supply? | `cores/cpu03/rtl/`, `tb/`, and `verification/` |
| [CPU4](../cores/cpu04/README.md) | Which agent may change protected state, and at which instruction boundary? | `cores/cpu04/rtl/`, `tb/`, `firmware/`, and `verification/` |

The common RV32I decoder and ALU live in `shared/rtl/`. CPU4 deliberately uses CPU3's engine instead of maintaining a second copy. CPU5 adds RV64/F/D/Sv39 and supervisor software; CPU6 adds coherent two-hart execution; CPU7 adds paired ALU retirement and prediction. Each has its own executable suite and validation record. CPU11 adds speculative memory scheduling, CPU12 adds a four-wide decoupled frontend, and CPU13 adds LUI/ADDI fusion and a decoded-operation cache. CPUs14–28 contain lessons and verification plans; their RTL and executable suites remain future work.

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

1. [cpu01_pkg.sv](../cores/cpu01/rtl/cpu01_pkg.sv): decode, operation, and retirement types.
2. [rv32i_decode.sv](../shared/rtl/rv32i_decode.sv): legal encodings and immediate formation.
3. [rv32i_alu.sv](../shared/rtl/rv32i_alu.sv): arithmetic, comparison, and shift semantics.
4. [cpu01_core.sv](../cores/cpu01/rtl/cpu01_core.sv): state changes and memory handshakes.
5. [cpu01_ref_pkg.sv](../cores/cpu01/tb/cpu01_ref_pkg.sv): the separate architectural interpreter.
6. [cpu01_tb.sv](../cores/cpu01/tb/cpu01_tb.sv): program construction, memory response, and checks.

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

Read the [CPU2 lesson](../cores/cpu02/README.md), [interface and pipeline contract](../cores/cpu02/verification/contract.md), and [scenario plan](../cores/cpu02/verification.md). Its ISA and terminal fault behavior stay the same, while IF/ID/EX/MEM/WB overlap and separate instruction/data ports allow independent traffic. CPU2 has recorded passing standalone and UVM campaigns. The [CPU2 validation record](../cores/cpu02/validation.md) distinguishes measured scenario evidence from remaining coverage and formal obligations, including its open UVM AUIPC bin.

```sh
make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=42
build/cpu02/fast/cpu02_tb +SEED=1 +VCD
make regress CPU=2
make coverage CPU=2
make report CPU=2
```

The waveform is `build/cpu02/cpu02.vcd`; logs are under `build/cpu02/results/`. The complete regression is a prerequisite for the report. `make regress-all` runs CPU1 through CPU13 serially. Omitting `CPU` selects CPU1, and selecting a planned CPU fails explicitly rather than reporting an empty pass.

First trace a dependency chain through the MEM and WB forwarding paths. Use distinct values for two older writes to the same destination, and explain why the youngest matching producer wins. Then trace a load whose consumer reaches EX before the response arrives. The consumer must wait for that load rather than take a matching but older WB value. Compare the `ex_fire` event with forwarding selections: a selected mux value during a stall is not evidence that the instruction consumed it.

Next follow a taken branch while a wrong-path fetch is blocked or outstanding. The presented request must retain its payload; its eventual response is discarded. Trace the fetch's accepted-request ID through response, admission or discard, and retirement. Two instructions with the same binary word still have different ownership. Finally inject an older data fault while younger work waits in the pipeline: the oldest fault wins and younger register or store effects must not escape.

The [UVM guide](uvm.md) explains the accepted-request scoreboard, independent fetch ownership and clock sampling needed to check those cases. CPU2's random UVM programs and four reset trigger classes complement the standalone suite's paired-image experiment and ten reset phases; running one test does not close all twelve scenario specifications.

## CPU3: distinguish architectural bytes from backing RAM

Read the [CPU3 lesson](../cores/cpu03/README.md), [cache and execution contract](../cores/cpu03/verification/contract.md), and [test map](../cores/cpu03/verification/tests.md). The baseline adds iterative multiply/divide, integer compressed instructions, and separate 1 KiB direct-mapped caches with 16-byte lines. Associative or disabled-cache configurations and performance ablations are exercises, not implemented baseline results.

```sh
make test CPU=3 SEED=1
make unit-test CPU=3
make uvm CPU=3 TEST=cpu03_cache_test SEED=42
make uvm CPU=3 TEST=cpu03_selfmod_test SEED=42
build/cpu03/fast/cpu03_tb +SEED=1 +VCD
```

Start with two words at `0x8000` and `0x8400`. In this cache geometry their indices match and their tags differ. Store a new value at `0x8000`, then access `0x8400`. Before viewing the waveform, identify which address the dirty victim must write, which data belongs to it, and why the new demand cannot overwrite that identity while the external port waits.

Follow the same value through the independent model, dirty cache line, and physical endpoint. A retired store changes the model before it necessarily changes backing RAM. The endpoint changes only when a successful external write completes. At the test's FENCE.I epilogue, the two memories must agree. The [validation record](../cores/cpu03/validation.md) explains the checked dirty-owner and four-beat refill obligations.

Then watch a 32-bit instruction that starts at byte offset 14. Its low half is in one cache line and its high half is in the next. Find the original PC, the two requests, the assembled instruction, and its retirement. Inject an error into the second half and explain why the trap still belongs to the original instruction. Compare a two-byte compressed call's link address with a four-byte call's link address.

Finally use the self-modifying-code test. The program first executes a function returning one result, rewrites an instruction through the data cache, performs FENCE.I, and calls the function again. Explain why invalidating an I-cache line is insufficient if an older refill can reinstall it later. Inspect the generation and completed-beat checks; the reference does not borrow the cache's own state machine as its correctness oracle.

## CPU4: run protected firmware and account for every agent

Read the [CPU4 lesson](../cores/cpu04/README.md), [platform contract](../cores/cpu04/verification/contract.md), [test map](../cores/cpu04/verification/tests.md), and [firmware guide](../cores/cpu04/firmware/README.md). Start with protected-core instructions, then connect the peripherals:

```sh
make test CPU=4 SEED=1
make unit-test CPU=4
make uvm CPU=4 TEST=cpu04_pmp_test SEED=42
make soc-test CPU=4 SEED=1 MAX_DELAY=7
make soc-regress CPU=4
```

The firmware image is already supplied and is loaded into writable RAM by the simulation environment. It enters user mode, attempts a protected device store, returns through a machine-mode handler, performs a DMA copy, sleeps with WFI, handles a timer interrupt, and produces `BOK` followed by a newline. This demonstrates a protected bare-metal platform. It does not boot an RTOS or provide an immutable ROM boot chain.

For the denied store, predict `mepc`, `mcause`, `mtval`, the new privilege, and the interrupt-status stack. Observe the external bus as well as retirement: the forbidden device write must never reach its target. Returning with MRET restores architectural privilege and interrupt state, not just a PC value. The standalone suite also exercises an older fault and an older CSR update while an interrupt is pending.

For the DMA copy, identify the separately protected DMA master and the uncached shared region. CPU PMP alone does not constrain that master. Check the source bytes, accepted DMA reads, completed writes, and CPU-visible destination. The current uncached policy deliberately avoids cached-buffer coherence; do not claim a cache-coherent DMA path from this demonstration.

The UART interface carries ready/valid bytes through small FIFOs; it does not generate a baud-rate serial line. WFI stops instruction fetch, while the platform clock continues. Boundary debug halt likewise leaves timer and DMA activity running. These distinctions make the experiment's observed behavior understandable without implying physical power gating or a standard debug transport.

To collect a full report after exploring a single case:

```sh
make regress CPU=3
make coverage CPU=3
make report CPU=3
make regress CPU=4
make coverage CPU=4
make report CPU=4
```

The [toolchain guide](toolchain.md) explains why a report needs all its prerequisite runs, source-bound binaries, and matching logs. A PASS from a selected smoke test is useful local feedback; the [CPU3](../cores/cpu03/validation.md) and [CPU4](../cores/cpu04/validation.md) validation pages state the larger campaign's measured scope and the gates still open.
