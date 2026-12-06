`timescale 1ns/1ps
module cpu05_core #(
  parameter logic[63:0] RESET_PC=0,
  parameter logic[63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  output logic req_valid_o,input logic req_ready_i,output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,output cpu05_pkg::retire_t retire_o,
  output cpu05_pkg::csr_state_t csr_state_o,output logic halted_o
);
  cpu05_pkg::retire_t unused_retire;
  logic[1:0] unused_valid;
  logic[1:0][63:0] unused_pc;
  logic[1:0][31:0] unused_insn;
  logic[1:0][2:0] unused_len;
  logic unused_accept,unused_cancel,unused_resolve,unused_taken,unused_trap;
  logic[63:0] unused_resolve_pc,unused_next,unused_target;
  logic[31:0] unused_resolve_insn;
  logic[2:0] unused_resolve_len;
  cpu05_engine #(.RESET_PC(RESET_PC),.HART_ID(HART_ID)) engine(
    .clk_i,.rst_ni,.irq_i,.time_i,.req_valid_o,.req_ready_i,.req_o,.rsp_valid_i,.rsp_ready_o,.rsp_i,
    .reservation_clear_o,.retire0_o(retire_o),.retire1_o(unused_retire),.csr_state_o,.halted_o,
    .candidate_valid_o(unused_valid),.candidate_pc_o(unused_pc),.candidate_insn_o(unused_insn),.candidate_len_o(unused_len),
    .pair_allow_i(1'b0),.pred_valid_i(1'b0),.pred_pc_i(64'b0),.pred_accept_o(unused_accept),.pred_cancel_o(unused_cancel),
    .resolve_valid_o(unused_resolve),.resolve_pc_o(unused_resolve_pc),.resolve_next_pc_o(unused_next),
    .resolve_target_o(unused_target),.resolve_taken_o(unused_taken),.resolve_insn_o(unused_resolve_insn),
    .resolve_len_o(unused_resolve_len),.resolve_trap_o(unused_trap));
endmodule
