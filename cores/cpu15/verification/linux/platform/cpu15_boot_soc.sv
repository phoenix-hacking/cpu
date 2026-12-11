`timescale 1ns/1ps
// Linux boot platform for the inherited-compatible CPU15 policy core.
// Compile with the explicit CPU14 compatibility shell and CPU15 core adapter.
module cpu15_boot_soc #(
  parameter logic [63:0] RESET_PC=64'h1000,
  parameter int WIDTH=6
)(
  input logic clk_i,rst_ni,
  input logic rx_valid_i,output logic rx_ready_o,input logic [7:0] rx_data_i,
  output logic tx_valid_o,input logic tx_ready_i,output logic [7:0] tx_data_o,
  input logic external_irq_i,
  output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output cpu05_pkg::retire_t retire_o[2][WIDTH],
  output cpu05_pkg::csr_state_t csr_o[2],
  output logic [1:0] msip_o,mtip_o,meip_o,seip_o,
  output logic [63:0] time_o
);
  import cpu05_pkg::*;
  import cpu11_pkg::*;
  logic [1:0][11:0] irq;
  memory_policy_t policy[2];
  logic core_req_valid,core_req_ready,core_rsp_valid,core_rsp_ready;
  logic io_req_valid,io_req_ready,io_rsp_valid,io_rsp_ready;
  mem_req_t core_req,io_req;
  mem_rsp_t core_rsp,io_rsp;
  always_comb begin
    irq='0;
    for(int h=0;h<2;h++)begin
      irq[h][7]=mtip_o[h];irq[h][9]=seip_o[h];irq[h][11]=meip_o[h];
      policy[h]=memory_policy_t'(0);
    end
  end
  cpu13_smp #(.RESET_PC(RESET_PC),.WIDTH(WIDTH),.ENTRIES(16),.L1_LINES(16),.L2_LINES(64)) cores_i(
    .clk_i,.rst_ni,.irq_i(irq),.time_i(time_o),.fusion_enable_i(2'b00),.opcache_enable_i(2'b00),
    .single_step_i(2'b00),.prediction_enable_i(2'b11),.gshare_i(2'b11),.commit_ready_i(2'b11),
    .memory_policy_i(policy),.hart_reset_i(2'b00),.quiesce_i(2'b00),.msip_o,
    .dma_req_valid_i(1'b0),.dma_req_i('0),.dma_rsp_ready_i(1'b1),
    .mem_req_valid_o(core_req_valid),.mem_req_ready_i(core_req_ready),.mem_req_o(core_req),
    .mem_rsp_valid_i(core_rsp_valid),.mem_rsp_ready_o(core_rsp_ready),.mem_rsp_i(core_rsp),
    .retire_o,.csr_state_o(csr_o));
  cpu15_boot_timer_route time_i(
    .clk_i,.rst_ni,.req_valid_i(core_req_valid),.req_ready_o(core_req_ready),.req_i(core_req),
    .rsp_valid_o(core_rsp_valid),.rsp_ready_i(core_rsp_ready),.rsp_o(core_rsp),
    .other_req_valid_o(io_req_valid),.other_req_ready_i(io_req_ready),.other_req_o(io_req),
    .other_rsp_valid_i(io_rsp_valid),.other_rsp_ready_o(io_rsp_ready),.other_rsp_i(io_rsp),.mtip_o,.time_o);
  cpu15_boot_console_irq io_i(
    .clk_i,.rst_ni,.req_valid_i(io_req_valid),.req_ready_o(io_req_ready),.req_i(io_req),
    .rsp_valid_o(io_rsp_valid),.rsp_ready_i(io_rsp_ready),.rsp_o(io_rsp),
    .other_req_valid_o(mem_req_valid_o),.other_req_ready_i(mem_req_ready_i),.other_req_o(mem_req_o),
    .other_rsp_valid_i(mem_rsp_valid_i),.other_rsp_ready_o(mem_rsp_ready_o),.other_rsp_i(mem_rsp_i),
    .rx_valid_i,.rx_ready_o,.rx_data_i,.tx_valid_o,.tx_ready_i,.tx_data_o,.external_irq_i,.meip_o,.seip_o);
endmodule
