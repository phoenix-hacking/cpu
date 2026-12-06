# CPU1 executable contract

CPU1 is a synthesizable multicycle **RV32I base-integer teaching core** with a
terminal execution environment. Its RTL, independent instruction model, memory
agent and standalone regression are SystemVerilog. CPU1 does not implement
privileged CSRs, interrupt delivery, debug mode, a boot firmware ABI, or Linux.
Those are later curriculum milestones. Running this regression does not establish
architectural certification, formal correctness, or physical signoff.

The normative instruction reference is RV32I 2.1 in the [pinned
20250508 ISA source release](https://github.com/riscv/riscv-isa-manual/tree/584390d9d872835b1bc45ab9ea946b56db3ad485).
The following environment choices are explicit so future cores can preserve or
deliberately replace them.

## Architectural behavior

| Property | CPU1 behavior |
|---|---|
| State | 32 registers of 32 bits, a 32-bit byte-addressed PC; x0 always reads zero |
| Reset | Active-low asynchronous `rst_ni`; PC becomes parameter `RESET_PC`; all GPRs and counters become zero |
| Integer arithmetic | RV32I modulo-2^32 arithmetic, signed and unsigned comparisons, shifts using the low five shift-amount bits |
| Control flow | All six branches, JAL, JALR; JALR clears target bit 0 before checking four-byte alignment |
| Memory | Little endian; LB/LH/LW/LBU/LHU and SB/SH/SW; naturally aligned accesses only |
| Fence | FENCE retires after every preceding transaction has received its completion response; this one-outstanding core has no posted accesses or caches |
| Hints/reserved fields | Base instructions writing x0 preserve it. FENCE's reserved mode/rs1/rd fields are ignored and receive ordinary FENCE behavior |
| Unsupported encodings | Terminal illegal-instruction event; no M, C, A, FP, vector, Zicsr or Zifencei instructions |
| Termination | ECALL, EBREAK, illegal encodings, alignment faults and bus errors emit one trap event, then halt until reset |

The core recognizes the 40 base-integer operations, including ECALL and EBREAK
as traps. That statement describes its implementation scope; it is not a claim
that a privileged RISC-V platform or a complete certification run exists.

## Request and response protocol

`cpu01_core` has one unified instruction/data port. A request transfers at a rising
edge with both `mem_req_valid_o` and `mem_req_ready_i` high. Its payload is:

| Signal | Meaning |
|---|---|
| `mem_req_addr_o[31:0]` | Four-byte-aligned physical byte address of a 32-bit bus beat |
| `mem_req_instr_o` | One for instruction fetch, zero for data |
| `mem_req_write_o` | One for stores, zero for all reads |
| `mem_req_wdata_o[31:0]` | Store bytes shifted into their selected little-endian lanes |
| `mem_req_wstrb_o[3:0]` | One bit per writable lane; all zero on reads |

The core owns and holds the entire request until acceptance. At most one request
is outstanding. The endpoint must return exactly one response for each accepted
request and must not return unsolicited responses. A response transfers when
`mem_rsp_valid_i && mem_rsp_ready_o` is sampled high. Its data and error indication
must remain stable while valid is asserted and ready is low.

**The core consumes a response no earlier than the cycle after request
acceptance.** An endpoint may offer a combinational same-cycle response only if
it holds that response until the subsequent response handshake. A pulse that
disappears before `mem_rsp_ready_o` is not a compatible response.

Reads return the complete aligned word through `mem_rsp_rdata_i`; the core
selects and sign-extends the requested byte/halfword. A store response completes
the store. For this teaching execution environment, an endpoint returning an
error must suppress the write's memory side effects. The core cannot undo a
store already made visible by a faulty endpoint.

There is no transaction ID because there is no overlap. Reset cancels the core's
ownership of an outstanding transaction: **reset the memory endpoint/fabric with
the core**, so a response from the previous execution cannot be consumed after
restart. Preserving outstanding traffic across an independently reset core is
outside this interface contract.

## Traps and retirement

`retire_o` is the packed `cpu01_retire_t` record declared in
[`cpu01_pkg.sv`](../rtl/cpu01_pkg.sv). It is valid for one cycle per architectural
instruction completion or terminal trap. It is a curriculum trace, not an RVFI
compatibility claim.

`order` is the count of successfully retired instructions before this event.
Successful instructions increment `instret_o`; traps do not. A trap is the final
event before reset, so it cannot be followed by a duplicate order in the same
execution. `cycle_o` counts active cycles, including the trapping cycle, and
freezes in the halted state. Neither counter is exposed as an architectural CSR.

For successful instructions the record includes the instruction PC, next PC,
encoding, and any nonzero-destination GPR write. Memory effects include the
original effective byte address, masks relative to the aligned bus word, and
the raw aligned read word or lane-shifted write word. Unused fields are zero.
For a trap, `next_pc == pc`; GPR-write and memory-effect fields are zero. A fetch
fault has `insn == 0` because no instruction was obtained.

| Cause | Meaning | `tval` |
|---:|---|---|
| 0 | Instruction-address misalignment | Misaligned target; for a bad reset PC, that PC |
| 1 | Instruction-access error | Fetch PC |
| 2 | Illegal/unsupported instruction | Instruction encoding |
| 3 | EBREAK | Instruction PC |
| 4 | Misaligned load | Effective byte address |
| 5 | Load-access error | Effective byte address |
| 6 | Misaligned store | Effective byte address |
| 7 | Store-access error | Effective byte address |
| 11 | ECALL | Zero |

Cause 11 is the chosen machine-like ECALL code for this minimal environment; it
does not imply a privileged M-mode implementation. `trap_pc_o`, `trap_cause_o`
and `trap_value_o` retain the final trap until reset. Taken branches and jumps
report misalignment on the branch/jump instruction and suppress link writes.
An untaken branch with a misaligned hypothetical target retires normally.
Misaligned data accesses are rejected before a data request is issued. Loads to
x0 still access memory and still report errors.

## Reading the implementation

1. [`rv32i_decode.sv`](../../../shared/rtl/rv32i_decode.sv) recognizes encodings and reconstructs
   immediates. Check its legal funct7 combinations before extending the ISA.
2. [`rv32i_alu.sv`](../../../shared/rtl/rv32i_alu.sv) gives arithmetic and address generation a
   common datapath. Separate branch predicates and PC+4 logic keep the control
   decisions visible to a beginner.
3. [`cpu01_core.sv`](../rtl/cpu01_core.sv) owns the PC, GPR file and transaction
   metadata. Its six states are FETCH_REQ, FETCH_RSP, EXECUTE, DATA_REQ, DATA_RSP
   and HALTED. The two sequential tasks identify the successful-commit and
   terminal-trap boundaries.
4. [`cpu01_ref_pkg.sv`](../tb/cpu01_ref_pkg.sv) owns an independent architectural
   register file and byte memory. It evaluates one instruction at a time without
   instantiating or calling the DUT decoder/ALU.

## Standalone regression obligations

[`cpu01_tb.sv`](../tb/cpu01_tb.sv) compares complete retirement records with that
independent model, checks the final byte memory, and includes hand-calculated
control-flow and byte-lane results. It varies request backpressure and response
latency with a reproducible xorshift seed. Its operation counters require all
40 base operations to be exercised; these counters are **operation coverage**,
not exhaustive functional, branch, toggle, assertion or cross coverage.

The directed cases cover arithmetic corner operands, every shift amount,
signed/unsigned comparisons, x0 destinations, all branch predicates, backward
loops, JALR source/destination aliasing, little-endian byte lanes, load
sign-extension, illegal funct fields, unsupported extensions, taken/untaken
misaligned control flow, misaligned loads/stores, fetch/load/store bus errors,
faulting loads to x0, and reset with an outstanding fetch. A seeded mixed program
adds arithmetic, dependencies, branches and data traffic.

The reference class is reusable by higher verification tiers:

```systemverilog
cpu01_reference model = new();
model.put_word(0, 32'h02a00093); // addi x1,x0,42
model.put_word(4, 32'h00100073); // ebreak
model.reset_state();
expected = model.step();
```

Its `step(fetch_error, data_error)` arguments are deliberate error-injection
inputs from the test environment. Expected load data comes from the model's own
memory. For UVM, initialize the driver and reference memories from the same
program transaction, then let each update its own independent copy.
