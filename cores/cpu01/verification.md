# CPU1 verification plan

**Status:** this document specifies the full graduation suite. Scenario rows are **planned** until an evidence record explicitly maps the ID to an executed test, configuration, seed, and result. CPU1 starter RTL/tests may cover a subset; consult the repository's recorded results rather than interpreting this plan as a passing report. [Lesson](README.md).

## Environment and independence

Use the shared [SV/UVM architecture](../../docs/uvm.md) and [verification policy](../../docs/verification.md). An instruction-sequence generator creates legal and deliberately illegal RV32I words; an active memory agent independently controls acceptance delay, response delay, contents, and errors. Passive request/retirement monitors feed an independent sequential SV interpreter and a byte-addressed memory scoreboard. The interpreter must not call the DUT decoder or ALU. A separate protocol checker tracks accepted transactions even when no instruction retires.

Each `CPU01-Vnnn` is both a stable requirement/test scenario identifier and the coverage-plan key. Derive assertion and coverage names with suffixes such as `_P1` and `_C1`; do not renumber IDs when tests are split. Planned UVM sequence/test registration should preserve these IDs in logs.

## Required scenarios

| ID | Stimulus and required behavior | Independent checker / assertion or formal obligation | Required coverage bins and crosses |
|---|---|---|---|
| CPU01-V001 | Generate every register/immediate ALU class with zero, all ones, signed extrema, carry/borrow, and shift amounts 0/1/31. Results wrap at XLEN with correct signed comparisons. | Bit-vector SV ISA model; prove `x0==0` and successful destination write equals the retired instruction's operation. | Opcode × operand-sign class × destination-zero; shift kind × boundary amount. |
| CPU01-V002 | Exercise LUI/AUIPC and every immediate format with top/bottom encoded bits, negative offsets, and PC carries. | Independently reconstruct immediates from encoding bits; verify AUIPC uses the instruction PC, not a later fetch PC. | Format × sign × bit-boundary pattern; PC carry/no-carry. |
| CPU01-V003 | Generate every branch condition with equal, adjacent, signed-extreme, and unsigned-extreme operands; alternate taken/untaken. | Model next PC and no destination write; prove only the executed condition controls the architectural branch. | Branch kind × outcome × signed/unsigned disagreement. |
| CPU01-V004 | JAL/JALR with `rd=0`, `rd=rs1`, negative offsets, and odd computed targets. Include unsupported target alignment. | Check original source snapshot, link PC, low-bit clearing, and chosen precise misalignment trap contract. | Jump kind × destination alias × target alignment × trap. |
| CPU01-V005 | Load every width/sign at every legal byte offset; initialize distinguishable bytes including `0x80` and `0xff`. | Byte-memory model assembles little-endian values and extends independently; failed loads preserve old destination. | Width × signedness × lane × extension class. |
| CPU01-V006 | Store byte/half/word into patterned memory and reload surrounding bytes; vary data and address aliases. | Byte-strobe scoreboard proves untouched bytes remain unchanged and one accepted store produces one write. | Width × lane × strobe mask × subsequent load width. |
| CPU01-V007 | Use `x0` as all source/destination roles, including loads into `x0` from erroring addresses. | Register invariant plus bus monitor: suppressing register write does not suppress a required memory access or its fault. | Instruction class × zero role × access success/error. |
| CPU01-V008 | Inject reserved opcode/function fields and unsupported extension instructions, plus ECALL/EBREAK. | EEI trap oracle checks precise PC/cause and absence of unintended register/store updates. | Illegal field × instruction class × preceding successful class; ECALL/EBREAK separately. |
| CPU01-V009 | Independently stall request acceptance and responses, including long accepted-store waits and immediate completion. | Request stability while blocked; response requires an owned request; retire and store exactly once. Bounded formal checks use explicit response-fairness assumptions. | Fetch/data × read/write × accept-delay bin × response-delay bin. |
| CPU01-V010 | Inject fetch/load/store access errors and configured misalignment faults at each supported width. | Trap model and side-effect ledger verify failure has the specified atomic/no-partial-write semantics and preserves older state. | Fault kind × width × PC/address boundary × latency. |
| CPU01-V011 | Place FENCE between memory operations and exercise benign base-ISA encodings whose ordering effect is trivial in a one-in-flight core. | Decode oracle distinguishes legal FENCE from unsupported extensions; accepted memory obligations satisfy the documented EEI fence contract. | Fence predecessor/successor classes × outstanding transaction state. |
| CPU01-V012 | Assert/deassert reset in every controller phase, before/at/after handshake; return an old response afterward where the interface allows it. | Reset-domain contract checks restart PC, zero architectural reset state where specified, and no stale response attachment or duplicate store. | Controller phase × transaction accepted/pending × response coincidence × reset duration. |

## Closure and adversarial method

Bias random generation toward dependencies, small aliasing address pools, boundary values, and repeated accesses. Uniform random addresses rarely test byte overlap. Pair every semantic scenario with multiple memory delays and with reset at a meaningful transaction boundary. Do not invent reset cancellation: if memory reset cancels requests, reset both endpoints; if it does not, quarantine/drain responses as specified.

Use reduced formal proofs for request ownership, `x0`, legal controller transitions, and no duplicate retirement. State assumptions about memory response uniqueness and fairness; cover the antecedent of each implication to detect vacuous proofs. Seed and opcode coverage alone do not establish ISA coverage.

The graduation gate is all mandatory scenario bins exercised, zero unexplained model/protocol mismatches, reviewed unsupported encodings/EEI behavior, and reproducible evidence under the [common assessment](../../docs/assessment.md). Include deliberate checker-negative experiments such as a corrupted load result and a duplicated retirement, and show that they fail. Full architecture compliance requires the complete supported-opcode matrix, not merely a successful sample program. Architectural authority and project-source context are linked from [sources](../../docs/sources.md).
