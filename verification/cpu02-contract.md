# CPU2 executable interface and pipeline contract

`cpu02_core` is a synthesizable, five-stage, in-order RV32I processor. The stages are a returned-instruction **IF buffer**, **ID**, **EX**, **MEM**, and **WB**. A separate instruction-fetch controller can own one outstanding read while those stages are occupied. The core reuses CPU1's decoder, ALU, trap constants, and `cpu01_retire_t` interface. Its architectural behavior preserves the [CPU1 contract](cpu01-contract.md); timing and memory-port ownership change.

The [CPU2 lesson](../cores/cpu02/README.md) explains the mechanisms and the [verification plan](../cores/cpu02/verification.md) specifies the graduation requirements. Passing simulations and unresolved gates belong in the repository's validation evidence. This interface document does not claim complete verification closure.

## Architectural scope

The implemented instructions are the same 40 RV32I operations as CPU1. Register `x0` always reads zero and cannot receive a write. Arithmetic wraps at 32 bits; signed comparisons and arithmetic right shifts use signed operands. JALR clears target bit zero before checking four-byte alignment. An untaken branch does not fault merely because its hypothetical target would be misaligned.

Loads and stores are little endian. Byte and halfword lane placement, sign extension, misalignment rules, illegal encodings, FENCE behavior, and terminal ECALL/EBREAK behavior match CPU1. FENCE completes after prior data transactions have completed. The core has no compressed instructions, multiply/divide extension, `FENCE.I`, privilege/CSR interface, interrupts, caches, or translation. Self-modifying-code synchronization is outside this configuration's contract.

Every synchronous fault produces one terminal retirement event, preserving the faulting instruction's PC and suppressing that instruction's register and memory trace effects. Causes are 0 for instruction alignment, 1 for fetch access, 2 for illegal instruction, 3 for EBREAK, 4/5 for load alignment/access, 6/7 for store alignment/access, and 11 for ECALL. The ECALL number is the course's machine-like execution-environment convention; no machine-mode implementation is implied.

## Ports

The parameter `RESET_PC` is a 32-bit address, default zero. Reset is active low and asynchronous at the core interface.

| Group | Ports | Meaning |
|---|---|---|
| Clock/reset | `clk_i`, `rst_ni` | Rising-edge transfers; reset clears architectural and transaction state |
| Instruction request | `imem_req_valid_o`, `imem_req_ready_i`, `imem_req_addr_o[31:0]` | Word-aligned, side-effect-free instruction read |
| Instruction response | `imem_rsp_valid_i`, `imem_rsp_ready_o`, `imem_rsp_rdata_i[31:0]`, `imem_rsp_error_i` | Response for the accepted instruction request |
| Data request | `dmem_req_valid_o`, `dmem_req_ready_i`, `dmem_req_addr_o[31:0]`, `dmem_req_write_o`, `dmem_req_wdata_o[31:0]`, `dmem_req_wstrb_o[3:0]` | Word-aligned read or byte-strobed write |
| Data response | `dmem_rsp_valid_i`, `dmem_rsp_ready_o`, `dmem_rsp_rdata_i[31:0]`, `dmem_rsp_error_i` | Completion of the accepted data request |
| Terminal state | `halted_o`, `trap_pc_o[31:0]`, `trap_cause_o[31:0]`, `trap_value_o[31:0]` | Quiescent halt and the terminal fault record |
| Counters | `cycle_o[63:0]`, `instret_o[63:0]` | Active cycles and successfully retired instructions |
| Architectural observation | `retire_o` | `cpu01_pkg::cpu01_retire_t`, registered retirement pulse |
| Pipeline observation | `debug_o` | `cpu02_pkg::cpu02_debug_t`, described below |

### Memory handshake rules

Each channel transfers only when its own valid and ready are high at a rising edge. Request and response delays are independent. There is at most one accepted outstanding transaction on **each** memory port; an instruction read and a data access can overlap.

A response is accepted no earlier than the rising edge after its request was accepted. A responder presenting a result earlier must hold it until ready. In particular, it cannot issue an unretained same-edge response and assume the core consumed it.

The instruction port supports **credit turnover**: an old response and the next request can transfer on the same edge. The response belongs to the old request; it cannot belong to the replacement request. A memory agent or monitor must process the old response first, release its credit, then capture the new request. With a response available on every following cycle and no downstream stall, this permits one fetched word per cycle. The data stage does not require simultaneous request/response turnover.

Once a request is presented and blocked, its valid and payload remain stable until accepted, including across a branch redirect. A response's valid, data, and error must likewise remain stable while blocked. Read responses return the entire aligned 32-bit word. Read requests use zero write data and strobes. Store data is shifted into the selected byte lanes; only lanes selected by write strobes may change.

An error response completes the transaction. A write endpoint reporting an error must suppress the write's side effects. Instruction memory must support harmless speculative reads: wrong-path fetches can be accepted and later discarded. Neither interface specifies byte-sensitive device-read behavior or a complete MMIO fabric.

## Stage transfer and forwarding

WB accepts one oldest instruction each active cycle when valid. A successful WB updates the GPR file and increments `instret_o`. MEM advances when a non-memory operation is ready, or after its data response has been captured. EX advances when MEM has space, all required source values are available, and no older fault blocks it. ID and IF advance into space released by the next stage on the same edge.

EX selects the **youngest older matching producer** separately for both source operands. MEM has priority over WB. A matching MEM load whose data has not arrived blocks the consumer even if WB contains an older write to the same register. A write to `x0`, an invalid stage, or an instruction that does not use a source field cannot supply a false dependency.

The paths serve arithmetic operands, branch comparisons, JALR bases, load/store addresses, and store data. ID explicitly bypasses a simultaneous WB update when it samples register operands. An instruction already held in EX refreshes its retained operands from valid bypass results. This preserves a value when its WB producer leaves while an unrelated older memory operation still blocks EX. Holding only the original ID snapshot would lose that value.

Stage **identity**—PC, instruction, and sequence number—remains stable during a retained stall. Internal readiness, load-result, and retained-operand fields can legitimately change as their inputs arrive. Do not assert that an entire MEM or EX bundle is bitwise frozen during every stalled cycle. Valid/ready payload stability remains mandatory on the external memory ports.

There is no bypass around a blocked MEM instruction: this is an in-order pipeline. A load can allow independent instructions to occupy younger stages, but they cannot advance past its MEM position. The implementation captures a data response before using the completed MEM result on a following edge.

## Redirect, fault, and store priorities

A taken branch or jump redirects when its EX instruction transfers to MEM. A blocked EX branch may compute its target while waiting; it does not repeatedly redirect. Redirect discards younger IF and ID entries and preserves the branch and all older work. Kill takes priority over a stall.

An older MEM response error blocks and kills a younger EX instruction immediately, including a branch that otherwise could redirect. A fault already recorded in MEM or WB likewise wins over younger work. An EX exception stops and discards younger frontend work while the faulting instruction proceeds in order toward WB. Only WB reports the terminal architectural event.

A data request belongs to the sole MEM instruction. At that point all older instructions have left MEM; any remaining older WB instruction has already completed its checks. WB's trap indication blocks request authorization. Consequently, a store can be externally authorized only when no older unresolved instruction can invalidate it. It can complete its memory handshake before its own WB event; its architectural acceptance position is already protected by this ordered authorization rule. A younger fault never cancels an older accepted store.

### Wrong-path fetch ownership

The fetch controller distinguishes the next request address from the accepted request awaiting a response. It records a killed bit for each owner. A redirect can immediately replace an address that has not been presented. It cannot replace a request already held valid under backpressure: that request must still handshake, then its response must drain without populating IF.

An outstanding wrong-path response is similarly discarded. The latest redirect target is retained while old work drains. When an old response and a new target request transfer together, the old response's PC and sequence identity are used for disposal before the new owner replaces them. The single-credit protocol and these separate ownership records prevent a late result from being interpreted as the new fetch.

## Reset and terminal halt

Reset cancels both memory fabrics together with the core. The test environment must clear outstanding responses; a fabric that survives a core-only reset needs an additional generation or drain protocol. Already visible external effects are not magically reversed by resetting pipeline registers.

The terminal trap event is emitted **before `halted_o` necessarily becomes high**. The core stops fetching new work, discards younger stages, and drains any already accepted or already presented instruction read. `halted_o` asserts after this ownership has become quiescent. A memory responder must continue servicing those killed reads after seeing the trap retirement event. Eventual halt requires eventual request acceptance and response completion from the environment.

`cycle_o` includes pipeline execution and terminal fetch-drain cycles, then freezes at halt. `instret_o` counts successful retirements only; it does not count the terminal trap or killed work. The trap outputs retain their values until reset. A misaligned `RESET_PC` generates an instruction-alignment fault without issuing a fetch.

## Retirement and debug observations

`retire_o` is registered after the active edge. Its fields, zeroing rules, aligned-word memory data, effective byte address, and byte masks match CPU1. Its `order` is the successful-instruction count before the event, so a terminal trap does not advance that count. There is no RVFI claim.

`debug_o` is combinational: monitors sample stage state and events **before** the rising edge, then associate an asserted `wb_fire` and its `wb_seq` with the retirement pulse after nonblocking updates.

| Debug field | Definition |
|---|---|
| `stage_valid[4:0]` | Bits 0–4 denote IF returned-word buffer, ID, EX, MEM, WB |
| `{if,id,ex,mem,wb}_{pc,insn,seq}` | Each stage's identity; meaningful when that stage is valid |
| `if_fire`, `id_fire`, `ex_fire`, `mem_fire`, `wb_fire` | Transfers IF→ID, ID→EX, EX→MEM, MEM→WB, and WB retirement |
| `id_stall`, `ex_stall`, `mem_stall` | Retained backpressure; ID/EX kill edges are excluded |
| `load_use_stall` | A live EX source waits for its matching older MEM load |
| `forward_rs1`, `forward_rs2` | 0: retained operand; 1: WB; 2: MEM; unused sources select 0 |
| `redirect`, `redirect_pc`, `redirect_seq` | Current EX redirect event and triggering identity |
| `fetch_discard`, `discard_seq` | Accepted old response discarded on this edge |
| `if_request_held` | A request was presented and remains unaccepted |
| `if_response_pending` | One instruction request owns the response credit |
| `trap_pending` | Registered stop or a fault detected on this edge, including MEM response error and EX exception when transferring |
| `store_authorized` | A valid MEM write request is presented; acceptance still requires ready |
| `load_stall_cycles` | Cycles of actual exposed load-use interlock |
| `mem_forward_cycles`, `wb_forward_cycles` | EX-transfer cycles consuming at least one operand from that source |
| `redirects`, `fetch_discards` | Accepted redirect and discarded-response event counts |

Sequence identities are allocated for accepted instruction requests, including requests later discarded. Gaps are expected. They reset with the core and are separate from architectural retirement order. A synthetic misaligned-reset fault uses sequence zero without a memory request. The 64-bit counters are diagnostic; response correctness relies on the explicit outstanding owner and kill state.
