`timescale 1ns/1ps
module cpu10_backlog4_controlled_core #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,HART_ID=0,
  parameter int ENTRIES=8,
  parameter int INTEGER_REGS=48,FP_REGS=48
)(
  input logic clk_i,rst_ni,
  input logic serial_baseline_i,
  input logic[11:0] irq_i,input logic[63:0] time_i,
  input logic prediction_enable_i,gshare_i,commit_ready_i,
  output logic req_valid_o,input logic req_ready_i,output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,
  output cpu05_pkg::retire_t retire0_o,retire1_o,
  output cpu05_pkg::csr_state_t csr_state_o,output logic halted_o,
  output cpu08_pkg::backend_debug_t debug_o,
  output cpu08_pkg::allocation_t allocation_o[2],
  output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_o,
  output cpu08_pkg::result_t result_o[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o,
  output cpu07_pkg::predictor_debug_t predictor_debug_o,
  output logic[63:0] fetches_o,dispatch_pairs_o,fetch_discards_o,service_requests_o,context_flushes_o
);
  cpu08_pkg::uop_t dispatch[2];
  logic[1:0] dispatch_valid,dispatch_ready,front_valid,front_ready;
  logic dispatch_gate;
  assign dispatch_gate=!serial_baseline_i||empty;
  assign dispatch_valid[0]=front_valid[0]&&dispatch_gate;
  assign dispatch_valid[1]=front_valid[1]&&dispatch_gate&&!serial_baseline_i;
  assign front_ready[0]=dispatch_ready[0]&&dispatch_gate;
  assign front_ready[1]=dispatch_ready[1]&&dispatch_gate&&!serial_baseline_i;
  cpu05_pkg::retire_t retired0,retired1;
  logic redirect_valid,empty;
  logic[63:0] redirect_pc,x_snapshot[32],f_snapshot[32];
  cpu10_backend #(.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) backend(
    .clk_i,.rst_ni,.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready_o),.issue_o,.result_i(result_o),.result_ready_o,
    .commit_ready_i,.flush_i(1'b0),.retire0_o(retired0),.retire1_o(retired1),
    .redirect_valid_o(redirect_valid),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x_snapshot),.f_o(f_snapshot),.allocation_o,.debug_o);
  cpu08_frontend #(.RESET_PC(RESET_PC),.HART_ID(HART_ID)) frontend(
    .clk_i,.rst_ni,.irq_i,.time_i,.prediction_enable_i,.gshare_i,
    .req_valid_o,.req_ready_i,.req_o,.rsp_valid_i,.rsp_ready_o,.rsp_i,.reservation_clear_o,
    .retire0_o,.retire1_o,.csr_state_o,.halted_o,
    .dispatch_valid_o(front_valid),.dispatch_ready_i(front_ready),.dispatch_o(dispatch),
    .issue_i(issue_o),.issue_ready_o,.result_o,.result_ready_i(result_ready_o),
    .retire0_i(retired0),.retire1_i(retired1),.redirect_valid_i(redirect_valid),.redirect_pc_i(redirect_pc),
    .empty_i(empty),.backend_occupancy_i(debug_o.occupancy),.allocation_i(allocation_o),.predictor_debug_o,
    .fetches_o,.dispatch_pairs_o,.fetch_discards_o,.service_requests_o,.context_flushes_o);
  logic unused_snapshots;
  always_comb begin
    unused_snapshots=0;
    for(int k=0;k<32;k++)unused_snapshots^=^{x_snapshot[k],f_snapshot[k]};
  end
endmodule
