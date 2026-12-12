# CPU2 — Five-stage pipeline

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status: RTL, standalone and UVM suites implemented, with recorded passing campaigns; complete verification closure is not claimed.** CPU2 preserves CPU1's RV32I terminal execution environment while overlapping instructions through five stages. The [validation record](validation.md) and [execution evidence](verification/evidence/summary.json) identify measured results and remaining obligations. **Prerequisite:** [CPU1](../cpu01/README.md). **Next:** [CPU3](../cpu03/README.md).

## Run and inspect the implementation

```sh
make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=1
make regress CPU=2
make coverage CPU=2
make report CPU=2
```

The [core](rtl/cpu02_core.sv) uses the shared RV32I decoder and ALU, the [CPU1 retirement record](../cpu01/rtl/cpu01_pkg.sv), and a [pipeline observation record](rtl/cpu02_pkg.sv). The [standalone testbench](tb/cpu02_tb.sv) checks it against the unchanged [sequential SystemVerilog interpreter](../cpu01/tb/cpu01_ref_pkg.sv). Read the [CPU2 executable contract](verification/contract.md) for exact request, reset, fault and observation semantics. Keep the [source provenance](../../docs/sources.md), [actual PDF audit](../../docs/source-pdf-update.md), and [assessment gates](../../docs/assessment.md) alongside this lesson.

## The previous bottleneck

CPU1 leaves hardware idle while one instruction moves through its steps. CPU2 overlaps instruction fetch, decode, execution, memory access and writeback. The architectural program remains sequential; the implementation now contains several partially completed instructions.

Ideal steady-state throughput can approach one instruction per cycle without making an individual instruction finish in one cycle. Real throughput depends on whether hazards, memory delays and redirects prevent useful overlap. Treat “five stages” as a concrete starting design, not a universal property of RISC processors.

## State and dataflow

Each pipeline register carries a valid bit, instruction PC, original encoding, operands or operand identifiers, destination, control information and fault metadata. A bubble is an invalid entry. A stall preserves a valid instruction's identity. A kill invalidates work that must not become architectural state. These are three different operations.

The implemented IF stage holds a returned instruction. A separate one-credit fetch engine owns an offered request and an accepted response independently, so fetch can overlap ID, EX, MEM and WB. ID decodes; EX selects forwarded operands and computes; MEM completes any data transaction; WB accepts the oldest instruction into the architectural trace. Instruction and data ports can progress independently, with at most one accepted request per port awaiting its response.

For `addi x1,x0,7; add x2,x1,x1; sub x3,x2,x1`, decode may read an old architectural register value because the producer has not reached writeback. Forward the youngest older matching result that is actually available. Compare both destination identity and validity; an invalid instruction or a write to `x0` must not become a forwarding source.

Replace the first instruction with `lw x1,0(x4)`. Its result appears after the memory response, not after address generation. If the following `add` needs it in EX before that response, insert a load-use interlock. Forwarding moves an existing value; it cannot create a value before memory supplies it. MEM is younger than WB and therefore wins when both match. An unavailable matching MEM load blocks the consumer rather than falling back to an older WB value. If EX waits behind an unrelated memory operation, it retains any WB value forwarded before that producer drains.

Write a cycle table for both programs. Mark the source of each operand and every valid/ready transfer. Then delay the load response and show how backpressure propagates upstream without overwriting a stalled instruction. The [RISC-V ISA](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html) remains unchanged; the added behavior is entirely microarchitectural.

## Redirects, exceptions and stores

A resolved branch determines which younger entries are invalid. Killing a fetch request does not necessarily cancel a request already accepted by memory. Keep a request identity or a discarded-response state so a late wrong-path response cannot masquerade as the redirected instruction.

Define simultaneous-event priority. An older fault must dominate a younger branch redirect. A stall must not prevent killing an invalidated instruction. Once a store is externally visible, flushing cannot undo it: authorize stores only when older work cannot still invalidate their architectural position. In this implementation, a store can request memory from MEM only when its older WB instruction cannot fault; younger EX work is blocked immediately by an older data error. A stalled fetch request keeps its address stable across a redirect, then its eventual response is discarded. Reset must also reset the memory endpoints, as specified by the executable contract.

For `lw x1,bad_address; sw x2,0(x3)`, inject a late load error. The store must never modify memory. Carry the load's PC to the trap record even if the fetch PC is far ahead. [Smith and Pleszkun's precise-interrupt work](https://american.cs.ucdavis.edu/academic/readings/papers/smithpleszkun.pdf) is the historical bridge from overlapped execution to an exact sequential architectural boundary.

## Historical connection

Classic RISC pipelines made short, regular stages and compiler-visible performance effects central to processor design. Study the [Berkeley RISC I report](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1982/5449.html) for that design context. CPU2 keeps RISC-V's architectural semantics: it does not introduce historical branch delay slots or require software to insert correctness NOPs.

## Read and extend the SystemVerilog

1. Trace the packed stage bundles and each boundary's transfer rule. Explain how CPU1's retirement interface survives the pipeline change.
2. Work through a fully interlocked variant before comparing it with the implemented forwarding paths.
3. Follow MEM/WB forwarding into each EX operand, including newest-producer priority, store data and an unavailable load result.
4. Trace a redirect while an instruction request is stalled. Identify the offered request, pending response, discard state and next target separately.
5. Use stage observations and counters to explain a hazard stall, a discarded fetch and the authorization of a store. Treat alternative forwarding or branch-resolution configurations as experiments until they have their own evidence.

Keep the sequential SV checker independent of these stage decisions. Matching pipeline registers between DUT and checker would defeat the abstraction.

## Verification obligations

Construct a dependency matrix covering each source position and destination distance, including two older instructions writing the same register. Check `x0`, branch operands, store addresses and store data separately. Assert that a killed instruction never retires or writes memory, stalled request payload and instruction identity/control remain stable, and accepted instructions are neither lost nor duplicated. EX may refresh a retained operand from the correct older producer while stalled; that capture must not change the instruction's identity or choose an obsolete value.

Adversarial cases include branch-plus-load stall, older access fault plus younger branch, redirect during fetch backpressure, reset during outstanding fetch, a late response after redirect, and consecutive dependent stores. Randomize request acceptance and response latency independently within the documented bus contract. Compare all architectural retirements against CPU1's specification model.

## Measurement, ablation and exit

Measure IPC, load-use stalls, branch penalty, occupancy and achieved clock timing. Compare all-interlock and forwarding configurations, then compare early and late branch resolution. Report both cycles and frequency: a large bypass mux may reduce cycle count while extending the critical path.

Graduate when the CPU1 software/EEI contract is preserved, adversarial control-flow tests pass, and every stage's stall/kill priority can be explained from a waveform. Explain why a load can block its consumer but not necessarily independent work, why correct forwarding chooses the youngest older producer, and why precise exceptions constrain store timing. CPU3 will expose the next bottleneck: frequent trips to slow memory.

The [stage verification plan](verification.md) retains twelve stable scenario IDs. Recorded standalone execution exercises every named ID, the 40 RV32I base operations, and 13 illegal-encoding classes; detailed counts and seeds belong to the [validation record](validation.md). Named-scenario and operation counts are not complete functional-cross coverage or formal proof. The remaining graduation obligations require explicit evidence.

The recorded UVM campaign passed fourteen positive runs at seeds1 and42, completing 188 programs and comparing 8,304 retirements. Both retirement-value and fetch-ownership checker negatives were detected. It hit 69 of 70 defined covergroup bins: `retire_cg.operation.auipc` remains unhit in UVM, while AUIPC is exercised by the standalone suite. These defined bins do not exhaust the planned interaction crosses. The separate RTL-mutation campaign detected both forwarding-priority and kill-versus-stall defects.
