`timescale 1ns/1ps
// CPU6 is a two-hart processor system. The shared fabric remains independent
// of this wrapper so CPU7 can substitute two wider cores without a dependency
// from CPU6 back to CPU7.
module cpu06_core #(
  parameter logic [63:0] RESET_PC=64'h8000_0000,
  parameter int L1_LINES=16,
  parameter int L2_LINES=64
) (
  input logic clk_i,rst_ni,
  input logic [1:0][11:0] irq_i,
  input logic [63:0] time_i,
  input logic [1:0] hart_reset_i,quiesce_i,
  output logic [1:0] quiesce_done_o,quiesce_error_o,
  input logic dma_req_valid_i,
  output logic dma_req_ready_o,
  input cpu05_pkg::mem_req_t dma_req_i,
  output logic dma_rsp_valid_o,
  input logic dma_rsp_ready_i,
  output cpu05_pkg::mem_rsp_t dma_rsp_o,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output cpu05_pkg::retire_t retire_o[2],
  output cpu05_pkg::csr_state_t csr_state_o[2],
  output logic [1:0] halted_o,msip_o,
  output cpu06_pkg::coherence_event_t event_o,
  output cpu06_pkg::cache_entry_t cache_o[2][L1_LINES],
  output logic [63:0] l2_hits_o,l2_misses_o,l2_writebacks_o
);
  logic [1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;
  cpu05_pkg::mem_req_t request[2];
  cpu05_pkg::mem_rsp_t response[2];
  logic [1:0][11:0] interrupts;
  logic [1:0] hart_was_running_q,previous_reset_q;
  always_comb begin
    interrupts=irq_i;
    interrupts[0][3]|=msip_o[0]; interrupts[1][3]|=msip_o[1];
  end
  for(genvar h=0;h<2;h++) begin: harts
    cpu06_hart #(.RESET_PC(RESET_PC),.HART_ID(64'(h))) cpu(
      .clk_i,.rst_ni(rst_ni&&!hart_reset_i[h]),.irq_i(interrupts[h]),.time_i,
      .req_valid_o(req_valid[h]),.req_ready_i(req_ready[h]),.req_o(request[h]),
      .rsp_valid_i(rsp_valid[h]),.rsp_ready_o(rsp_ready[h]),.rsp_i(response[h]),
      .reservation_clear_o(reservation_clear[h]),.retire_o(retire_o[h]),
      .csr_state_o(csr_state_o[h]),.halted_o(halted_o[h]));
  end
  cpu06_fabric #(.L1_LINES(L1_LINES),.L2_LINES(L2_LINES)) fabric(
    .clk_i,.rst_ni,.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(request),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(response),
    .reservation_clear_i(reservation_clear|hart_reset_i),.quiesce_i,
    .quiesce_done_o,.quiesce_error_o,.snoop_pause_i(2'b00),
    .dma_req_valid_i,.dma_req_ready_o,.dma_req_i,.dma_rsp_valid_o,.dma_rsp_ready_i,.dma_rsp_o,
    .msip_o,.mem_req_valid_o,.mem_req_ready_i,.mem_req_o,.mem_rsp_valid_i,.mem_rsp_ready_o,
    .mem_rsp_i,.event_o,.cache_o,.l2_hits_o,.l2_misses_o,.l2_writebacks_o);
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin hart_was_running_q<=0; previous_reset_q<=hart_reset_i; end
    else begin
      for(int h=0;h<2;h++) begin
        if(!hart_reset_i[h]) hart_was_running_q[h]<=1;
`ifndef SYNTHESIS
        if(hart_was_running_q[h]&&hart_reset_i[h]&&!previous_reset_q[h])
          assert(quiesce_done_o[h]&&!quiesce_error_o[h])
            else $fatal(1,"CPU06_CORE_RESET_REQUIRES_DIRTY_QUIESCE");
`endif
      end
      previous_reset_q<=hart_reset_i;
    end
  end
endmodule
