# CPU8–CPU10 execution boundary

Three different backends implement the same boundary. CPU8 tracks one pending architectural writer, CPU9 stores results in a tagged ROB, and CPU10 stores values in separate integer/FP physical register files. Processor RTL and all checkers remain SystemVerilog.

Each backend module (`cpu08_backend`, `cpu09_backend`, `cpu10_backend`) has this interface, using `cpu08_pkg` and `cpu05_pkg`:

```systemverilog
parameter int ENTRIES=8;
input logic clk_i,rst_ni;
input logic [1:0] dispatch_valid_i;
input cpu08_pkg::uop_t dispatch_i[2];
output logic [1:0] dispatch_ready_o;
input logic [cpu08_pkg::FU_COUNT-1:0] issue_ready_i;
output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT];
input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT];
output logic [cpu08_pkg::FU_COUNT-1:0] result_ready_o;
input logic commit_ready_i;
input logic flush_i;
output cpu05_pkg::retire_t retire0_o,retire1_o;
output logic redirect_valid_o;
output logic [63:0] redirect_pc_o;
output logic empty_o;
output logic [63:0] x_o[32],f_o[32];
output cpu08_pkg::allocation_t allocation_o[2];
output cpu08_pkg::backend_debug_t debug_o;
```

Dispatch accepts a contiguous prefix, never lane 1 alone. `allocation_o` records accepted dispatches with unique nonzero 64-bit lifetime tokens. Token 0 denotes an initial/committed source without a pending producer. Tokens do not wrap during supported execution; assert on exhaustion. Captured operand producer identities survive later writers and retirement. Integer x0 is constant; FP f0 is writable.

There are two interchangeable ALU lanes, one multiply/divide lane, one FP lane, and a serial lane. The serial lane services only the oldest instruction; memory requests, MMIO, CSR writes and other irreversible effects cannot pass older instructions. Younger arithmetic may execute while that oldest memory request waits. Each instruction issues at most once. Request payload remains stable while valid and not ready; a blocked request may be withdrawn only when explicitly flushed or squashed by a redirect. Result producers retain their response until accepted. Each backend arbitrates one accepted result per cycle and rejects stale tokens without waking or overwriting a new owner.

`retire*_o` are architectural event pulses, gated by `commit_ready_i`, with strictly consecutive orders. At most two nonfaulting, nonserial instructions retire together. A fault or serial instruction retires alone. Faults suppress all register/FP flag/memory effects; the processor wrapper replaces a trap event's `next_pc` with the CSR-computed trap target. Prefetch/decode faults enter the queue as already completed faulting operations.

On an accepted control result whose actual successor differs from `uop.predicted_pc`, early recovery preserves that branch and every older entry, removes younger entries, reconstructs surviving naming state, and emits `redirect_valid_o/redirect_pc_o`. The branch subsequently retires without a second redirect. A head fault or `serial_flush` performs full younger recovery at retirement. New dispatch is blocked on recovery. `flush_i` is an externally requested full speculative flush preserving committed architectural state; it does not itself retire or supply a redirect PC. Its caller must ensure no accepted, unretired serial service can have an external side effect; integrated cores tie this input low and use backend-owned branch/fault recovery. Physical-register reclamation must preserve every committed or surviving value, including a source no longer named by the newest speculative map.

Reset is joint cold reset of backend, execution units, and external memory ownership. In-flight operations are canceled at that reset boundary. Late responses across ordinary branch/exception flushes are explicitly supported and rejected by lifetime identity. The processor wrapper must drain accepted fetch traffic after a redirect using its fetch epoch, and preserve serial-service ownership until retirement.

`uop.serializing` stops dispatch beyond context-changing CSR/system/fence instructions until their retirement/recovery; ordinary loads/stores may have younger arithmetic in flight. Frontend decode captures `frm`, privilege and FP-enable legality only in the correct context. `issue_o[*].source_token` and operands are observations for an independent dependency ledger, not an architectural oracle.

CPU10 may add `INTEGER_REGS` and `FP_REGS` parameters, both at least 33. Its ROB holds result metadata and physical destination identities, not an additional speculative value file. Committed architectural snapshots are reconstructed from committed maps and physical data.
