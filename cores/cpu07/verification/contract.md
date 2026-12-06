# CPU7 implementation contract

CPU7 introduces a real second integer execution lane and prediction-driven instruction fetching. Its two-hart system reuses CPU6's coherent fabric and CPU5's RV64 architectural engine. The implementation is a deliberately serialized **group scheduler**: one group performs fetch/translation, decode, optional predicted fetch, execution and retirement before the next group executes. A group can contain two instructions. This is an executable width and recovery milestone; overlapping pipeline groups and high-throughput superscalar execution remain graduation work.

The [lesson](../README.md) describes the complete curriculum stage. The [test mapping](tests.md) distinguishes executed evidence from the broader [verification plan](../verification.md).

## Source ownership and inherited behavior

| Owner | Implementation |
|---|---|
| `cores/cpu07/rtl/cpu07_pairing.sv` | Legal instruction classes, dependency and resource policy |
| `cores/cpu07/rtl/cpu07_predictor.sv` | BTB, bimodal/gshare counters, speculative history, RAS and recovery |
| `cores/cpu07/rtl/cpu07_core.sv` | Pairing/prediction integration, retirement-prefix assertions and measurements |
| `cores/cpu07/rtl/cpu07_soc.sv` | Two CPU7 harts on the CPU6 coherent fabric |
| CPU5 | Register state, integer/FP execution, privilege, PMP, Sv39, traps and the optional second physical ALU lane |
| CPU6 | Private MSI caches, coherence serialization, shared L2, atomics and IPIs |

The common engine's second lane is disabled for CPU5 and enabled by CPU7's explicit pairing decision. Each lane reads the pre-group register state; a successful pair writes two different architectural GPR destinations and produces two retirement records on the same clock. CPU7 does not duplicate an ISA interpreter and label the result a second lane.

All authored hardware, stimulus, reference checking and UVM components are SystemVerilog. The CPU7 directed integer reference is separately decoded and does not call the RTL decoder, ALU or decompressor. It complements the inherited architectural environment; it is intentionally not an independent F/D, privilege or translation implementation.

## Fetch and group formation

The physical memory port and cache hierarchy use the CPU5 `mem_req_t` and `mem_rsp_t` contract. The engine forms candidates from one aligned 64-bit fetch word. Each candidate retains its original virtual PC, raw instruction, expanded instruction and 2- or 4-byte length. The second candidate is available only if both complete instructions are present in that word and their compressed decodes are legal. An instruction crossing the word boundary is assembled by the engine and initially executes alone.

CPU7 never skips an ineligible older candidate to issue a younger one. A branch, jump, memory operation, CSR, fence, atomic, multiply/divide or FP operation executes as a single-instruction group. A younger control-flow instruction therefore becomes the oldest instruction of the next group. This conservative policy avoids accepting a memory or FP side effect before the older instruction's exception status is known.

`dual_issue_enable_i`, `prediction_enable_i` and `gshare_i` are experiment configuration inputs. Hold them stable between resets. All combinations preserve architectural semantics; disabling width forces one instruction per group, and disabling prediction uses the engine's sequential fetch path.

## Pairing policy

Only legal RV64 `LUI`, `AUIPC`, OP-IMM, OP-IMM-32, non-M OP and non-M OP-32 instructions may pair. Shift encoding checks use the correct RV64 six-bit shift amount or W-operation five-bit amount. Reserved function combinations and M-extension encodings are excluded from the simple lanes.

The older lane's nonzero destination must not match either actually read younger source. There is no same-group RAW forwarding in this implementation. Two writes to the same nonzero destination are also rejected. Writes to x0 create no register dependency. An older read of a register that the younger lane writes is safe because both operand reads precede both writes; WAR is permitted.

| Reason | Meaning |
|---|---|
| `PAIR_ACCEPT` | Both independent simple instructions can execute |
| `PAIR_MISSING` | A complete valid oldest/youngest candidate pair is unavailable |
| `PAIR_OLDER_FAULT`, `PAIR_YOUNGER_FAULT` | Explicit fault indication in the reusable pairing unit |
| `PAIR_CLASS` | Illegal encoding or an instruction requiring a serial resource |
| `PAIR_RAW` | Older destination is a used younger source |
| `PAIR_WAW` | Both instructions write the same nonzero register |
| `PAIR_RESOURCE` | Required resources or the width experiment configuration disallow a pair |

The unit exposes fault/resource inputs for independent policy testing. In the integrated core, the engine filters invalid compressed candidates and independently requires both decoded instructions to be simple ALU operations. Faulting instructions consequently execute alone; a fault in the next instruction cannot erase the already committed older instruction.

## Retirement and interruption

The two retirement records are ordered by `order`: lane 1 is exactly lane 0 plus one. Lane 1 may be valid only with a valid, nonfaulting lane 0. Lane 0's sequential next PC is lane 1's original PC. Assertions reject simultaneous incompatible register writes and any memory or FP operation appearing in a paired retirement.

Interrupt selection occurs at the common engine's group boundary. An accepted simple pair commits as an ordered prefix of two before the next interrupt boundary. Memory, privilege, FP and trap behavior follow CPU5's contract. There is no partially complete long-latency two-lane group in this milestone. Testing arbitrary mixed-unit partial completion is still part of the broader curriculum plan.

## Branch predictor

The predictor has sixteen direct-mapped BTB entries. The index is PC bits `[4:1]`, retaining halfword alignment. A full 64-bit PC tag distinguishes aliases. Each entry stores a target, conditional/unconditional kind, and a RAS action. The sixteen two-bit direction counters initialize weakly not taken (`01`). Conditional branches consult a counter; unconditional jumps bypass direction prediction.

In bimodal mode the direction index is the BTB index. In gshare mode it is that index XOR the four-bit global history. The lookup index and pre-lookup history are saved with the prediction. Resolution trains the **saved index**, including after speculative history changes. A BTB miss predicts the supplied fallthrough address, and an actual branch still trains its saved direction context at resolution.

There is exactly one outstanding predictor context. The predictor asserts busy until that context resolves or is cancelled. Acceptance allocates a 32-bit token; a response with a different token has no training or architectural effect and is counted as stale. Token reuse assumes fewer than 2^32 lookups while a stale response can still exist. Joint reset cancels the engine, its memory endpoint and predictor state together.

An accepted conditional BTB hit speculatively shifts its predicted direction into history. Resolution reconstructs history from the saved checkpoint and the actual conditional outcome. A flush restores committed history. A false BTB control entry is removed when its instruction resolves as noncontrol. BTB entries train only at the engine's commit boundary; squashed instructions do not train.

The return-address stack holds eight addresses. RISC-V x1/x5 hints determine push, pop and pop-then-push actions. A push to a full stack evicts the oldest entry. An empty return falls back to the BTB target. The checkpoint includes the entire stack contents as well as depth, so a wrong-path overflow cannot permanently overwrite a committed return address. Resolved actions reconstruct the stack from the checkpoint. The unit suite tests empty/full behavior and the alternate-link/coroutine cases.

The wrapper clears BTB tags across serial SYSTEM instructions, instruction fences and traps, and cancels abandoned contexts. This conservative policy avoids retaining virtual-address predictions across privilege or translation changes. It is not a constant-time or side-channel-isolation claim.

## What prediction does in this implementation

The predicted next PC actually selects a speculative instruction fetch in the common engine. That request traverses translation, protection and the coherent memory path. A successful response is retained as a one-word next-group candidate only if it matches the resolved architectural next PC. A mismatched response or speculative translation/bus fault cannot become an architectural fault or revive a discarded group. CSR/return/fence/trap paths discard speculative fetch state.

The current scheduler performs this predicted fetch before executing the current group. It therefore demonstrates prediction ownership and recovery **without hiding resolution latency through overlapping groups**. Prediction can add traffic and execution cycles in this implementation. Report observed cycles, paired retirements, direction/target misses and recoveries separately; predictor accuracy alone is not an IPC result.

## Coherence and memory visibility

`cpu07_soc` connects two CPU7 harts to the same CPU6 fabric used by CPU6. The fabric owns private MSI state, newest-data transfer, shared L2 behavior, atomic serialization, IPI registers and the DMA policy. Per-hart reservation-clear signals remain connected. CPU7's system wrapper exposes DMA and quiesce interfaces and preserves external memory transaction identity.

The directed CPU7 suite uses distinct writable regions per hart and a central physical-address ledger at each coherence serialization event. It checks returned data, permitted updates, monotonic transaction identity and the single-writer invariant. Architectural stores must later match those serialized store requests exactly; an unmatched store remaining when the program sleeps is a failure. This catches a wrong-path store even if the final register signature would look correct.

The CPU6 protocol suite supplies the adversarial shared-line and atomics evidence. CPU7's private-data programs do not replace that suite or establish all RVWMO outcomes. A cold reset resets the harts, fabric and physical-memory model together. Independent abrupt hart reset with dirty ownership is outside this wrapper's contract.

## Qualification limits

The implementation does not yet establish an overlapped superscalar pipeline, multiple unresolved branches, mixed-unit lane pairing, full mandatory coverage-cross closure, formal proof, FPGA operation, timing/PPA closure or SMP Linux boot. The existing curriculum verification IDs retain those requirements. Neither simultaneous dual retirement nor a passing two-hart program by itself proves those broader properties.

Normative ISA and RAS hints: [RISC-V ISA 20250508, base integer control transfer](https://docs.riscv.org/reference/isa/v20250508/unpriv/rv32.html). Predictor decomposition comparison: [BOOM next-line predictor documentation](https://docs.boom-core.org/en/latest/sections/branch-prediction/nl-predictor.html). CPU7 is a separate teaching implementation with the explicit limits above.
