`timescale 1ns/1ps
module cpu07_soc #(
  parameter logic [63:0] RESET_PC0 = 64'h8000_0000,
  parameter logic [63:0] RESET_PC1 = RESET_PC0,
  parameter int L1_LINES = 16,
  parameter int L2_LINES = 64
) (
  input logic clk_i, rst_ni,
  input logic [1:0] dual_issue_enable_i,
  input logic [1:0] prediction_enable_i,
  input logic [1:0] gshare_i,
  input logic [1:0][11:0] irq_i,
  input logic [63:0] time_i,
  input logic [1:0] quiesce_i,
  output logic [1:0] quiesce_done_o, quiesce_error_o,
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
  output cpu05_pkg::retire_t retire0_o[2], retire1_o[2],
  output cpu05_pkg::csr_state_t csr_state_o[2],
  output logic [1:0] halted_o,
  output cpu07_pkg::core_debug_t debug_o[2],
  output cpu06_pkg::coherence_event_t coherence_o,
  output cpu06_pkg::cache_entry_t cache_o[2][L1_LINES],
  output logic [63:0] l2_hits_o, l2_misses_o, l2_writebacks_o
);
  import cpu05_pkg::*;
  logic [1:0] req_valid, req_ready, rsp_valid, rsp_ready, reservation_clear, msip;
  mem_req_t req[2];
  mem_rsp_t rsp[2];
  logic [1:0][11:0] hart_irq;
  for (genvar h = 0; h < 2; h++) begin: harts
    assign hart_irq[h] = irq_i[h] | (msip[h] ? 12'h008 : 12'h000);
    cpu07_core #(.RESET_PC(h == 0 ? RESET_PC0 : RESET_PC1), .HART_ID(64'(h))) core (
      .clk_i, .rst_ni, .dual_issue_enable_i(dual_issue_enable_i[h]),
      .prediction_enable_i(prediction_enable_i[h]), .gshare_i(gshare_i[h]),
      .irq_i(hart_irq[h]), .time_i,
      .req_valid_o(req_valid[h]), .req_ready_i(req_ready[h]), .req_o(req[h]),
      .rsp_valid_i(rsp_valid[h]), .rsp_ready_o(rsp_ready[h]), .rsp_i(rsp[h]),
      .reservation_clear_o(reservation_clear[h]), .retire0_o(retire0_o[h]),
      .retire1_o(retire1_o[h]), .csr_state_o(csr_state_o[h]), .halted_o(halted_o[h]),
      .debug_o(debug_o[h])
    );
  end
  cpu06_fabric #(.L1_LINES(L1_LINES), .L2_LINES(L2_LINES)) fabric (
    .clk_i, .rst_ni, .req_valid_i(req_valid), .req_ready_o(req_ready), .req_i(req),
    .rsp_valid_o(rsp_valid), .rsp_ready_i(rsp_ready), .rsp_o(rsp), .reservation_clear_i(reservation_clear),
    .quiesce_i, .quiesce_done_o, .quiesce_error_o, .snoop_pause_i(2'b00),
    .dma_req_valid_i, .dma_req_ready_o, .dma_req_i, .dma_rsp_valid_o, .dma_rsp_ready_i, .dma_rsp_o,
    .msip_o(msip), .mem_req_valid_o, .mem_req_ready_i, .mem_req_o,
    .mem_rsp_valid_i, .mem_rsp_ready_o, .mem_rsp_i,
    .event_o(coherence_o), .cache_o, .l2_hits_o, .l2_misses_o, .l2_writebacks_o
  );
endmodule
