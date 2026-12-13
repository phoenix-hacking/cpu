`timescale 1ns/1ps
// Packed boundary lets the simulator compile one SMT implementation and
// instantiate up to 64 independent copies with different physical tile IDs.
/* verilator lint_off PINCONNECTEMPTY */
module cpu21_smp_processor #(parameter bit COMPACT=0)(
  input logic clk_i,rst_ni,fetch_enable_i,input logic [5:0] tile_i,input logic [31:0] epoch_i,
  input logic [63:0] time_i,input logic [23:0] irq_i,input logic [1:0] commit_ready_i,
  input logic [3:0][20:0] writes_i,
  input logic snoop_i,input logic [63:0] snoop_addr_i,
  output logic valid_o,input logic ready_i,output cpu17_pkg::request_t request_o,
  input logic valid_i,output logic ready_o,input cpu17_pkg::response_t response_i,
  output logic [1:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o,
  input logic flush_i,freeze_i,output logic quiet_o,
  output logic [1:0][63:0] satp_o,scratch_o,
  input logic [1:0][3:0] check_xor_i,
  output logic fault_o
);
  /* verilator hier_block */
  logic [11:0] irq[2];
  logic stale,full;
  cpu05_pkg::csr_state_t csr[2];
  cpu05_pkg::retire_t retired[2][4];
  logic [1:0] ras;
  logic issue;
  assign fault_o=stale || full || |ras;
  assign valid_o=issue && !(|ras);
  for(genvar h=0;h<2;h++) begin: threads
    assign satp_o[h]=csr[h].satp;
    assign scratch_o[h]=csr[h].sscratch;
    assign irq[h]=irq_i[12*h+:12];
    for(genvar l=0;l<4;l++) begin: slots
      assign trace_o[4*h+l]=retired[h][l];
    end
  end
  cpu21_smp_tile #(.LANES(COMPACT ? 1 : 2),.COMPACT(COMPACT)) tile(
    .fetch_enable_i,.ras_o(ras),.check_xor_i,
    .clk_i,.rst_ni,.smt_enable_i(1'b1),.solo_hart_i(1'b0),.epoch_i,
    .tuning_i('0),.switch_i('0),.tile_id_i(tile_i),.flush_i,.freeze_i,.quiet_o,.writes_i,.snoop_i,.snoop_addr_i,
    .irq_i(irq),.time_i,.commit_ready_i,.req_valid_o(issue),.req_ready_i(ready_i && !(|ras)),
    .req_o(request_o),.rsp_valid_i(valid_i),.rsp_ready_o(ready_o),.rsp_i(response_i),
    .stale_o(stale),.exhausted_o(full),.halted_o,.retire_o(retired),.depth_o(),
    .runahead_o(),.switch_ready_o(),.switch_done_o(),.switch_reject_o(),.draining_o(),
    .domain_o(),.epoch_o(),.trap_wait_o(),.vector_busy_o(),.vstart_o(),.vl_o(),.counts_o(),
    .predictor_o(),.csr_o(csr),.enabled_o(),.fetch_o(),.mem_grant_o(),.issued_o(),.stats_o());
endmodule
/* verilator lint_on PINCONNECTEMPTY */
