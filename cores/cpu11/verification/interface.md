# CPU11/CPU12 shared implementation interfaces

CPU11 has `WIDTH=2`; CPU12 uses the same backend and service with `WIDTH=4`.
The five execution ports and `cpu08_pkg` operation, allocation, issue and result
types are preserved. `cpu11_pkg` contains additional ownership records.

## Frontend boundary

`cpu11_frontend` has parameters `RESET_PC`, `WIDTH=2` and ports:

```systemverilog
input logic clk_i, rst_ni;
input cpu05_pkg::csr_state_t csr_state_i;
input logic irq_pending_i, wake_i, sleep_i;
input logic [63:0] irq_cause_i;
input logic prediction_enable_i, gshare_i;
output logic fetch_valid_o;
input logic fetch_ready_i;
output cpu11_pkg::fetch_req_t fetch_req_o;
input logic fetch_rsp_valid_i;
output logic fetch_rsp_ready_o;
input cpu11_pkg::fetch_rsp_t fetch_rsp_i;
output logic [WIDTH-1:0] dispatch_valid_o;
input logic [WIDTH-1:0] dispatch_ready_i;
output cpu08_pkg::uop_t dispatch_o[WIDTH];
input cpu05_pkg::retire_t retire_i[WIDTH];
input cpu08_pkg::allocation_t allocation_i[WIDTH];
input cpu08_pkg::issue_t issue_i[cpu08_pkg::FU_COUNT];
input logic [cpu08_pkg::FU_COUNT-1:0] issue_ready_i;
input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT];
input logic [cpu08_pkg::FU_COUNT-1:0] result_ready_i;
input logic redirect_valid_i;
input logic [63:0] redirect_pc_i;
input logic invalidate_i, empty_i;
input logic [15:0] backend_occupancy_i;
output cpu07_pkg::predictor_debug_t predictor_debug_o;
output logic [63:0] fetches_o, dispatch_pairs_o, fetch_discards_o, context_flushes_o;
```

The service returns a 64-bit word aligned to `address & ~7`. `size=3` means all
eight bytes passed execute permission checks. `size=1` means only the requested
halfword was authorized; other word bytes must not be decoded or retained as
executable. Identity is the exact `(token,epoch)` supplied by the frontend.
The service never withdraws an accepted external request. The frontend drains
and discards an obsolete response. A dropped nonbinding prefetch has
`dropped=1,fault=0`; demand faults retain their cause and original VA in `tval`.

`retire_i` is the service-corrected, registered architectural retirement array.
Redirect combines backend branch/replay with the service's precise trap/context
redirect. `invalidate_i` marks architectural instruction/translation context
synchronization. The frontend owns committed-PC tracking, IRQ draining, fault
injection and inhibition of younger dispatch across serializing instructions.
Backend emptiness can become true on the same edge that the service registers
its last retirement prefix. Interrupt injection therefore bypasses the visible
retirement array, in lane order, into the committed PC before constructing the
IRQ operation. Otherwise `mepc` could point to the previous instruction. The
CPU11 frontend boundary bench exercises both retirement widths and an older
committed-PC fallback.

## Backend and memory boundary

The backend exports `live_o[ENTRIES]` from registered state. Each record carries
the ROB lifetime token, source-ready bits and current PRF values, independently
for address and store-data operands. The LSQ has at most one matching record per
live ROB slot, never uses a recycled slot without checking its lifetime token,
and retains executed load provenance until retirement or recovery.

The LSQ requests an inclusive recovery with `replay_valid_o`, `replay_token_o`
and `replay_pc_o`. Retirement is inhibited on that edge; the backend retains
strictly older entries and reconstructs maps/ownership from the surviving
prefix. A simultaneous earlier branch recovery wins by age. All younger
consumers are discarded, including completed ones.

Ordinary load/store completion joins the common result port. Store/uncached
service requires the current oldest instruction. Atomic, fence, CSR and other
serial operations retain the separate oldest-only serial execution path.

Physical translations use `translate_req_t`/`translate_rsp_t`, with lifetime
token carried through the blocking walker. The cache interface uses
`data_req_t`/`data_rsp_t`. Accepted physical requests retain exact transport
ownership independently of whether their speculative consumers survive.

## Coherent wrapper

Private speculative read-cache copies observe the inherited fabric's
serialization events. An externally serialized write invalidates matching
copies; executed unretired loads on the affected coherence line are replayed.
The fabric remains authoritative for atomics, ownership and globally visible
stores. Joint cold reset clears both cores and their external obligations;
per-hart reset retains the inherited quiesce requirement.
