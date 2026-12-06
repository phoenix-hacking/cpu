`timescale 1ns/1ps
module cpu03_core #(
  parameter logic [31:0] RESET_PC = 0,
  parameter int unsigned ICACHE_LINES = 64,
  parameter int unsigned DCACHE_LINES = 64,
  parameter logic [31:0] UNCACHED_BASE = 32'h10000000,
  parameter logic [31:0] UNCACHED_MASK = 32'hf0000000
) (
  input  logic clk_i,
  input  logic rst_ni,
  output logic imem_req_valid_o,
  input  logic imem_req_ready_i,
  output logic [31:0] imem_req_addr_o,
  input  logic imem_rsp_valid_i,
  output logic imem_rsp_ready_o,
  input  logic [31:0] imem_rsp_rdata_i,
  input  logic imem_rsp_error_i,
  output logic dmem_req_valid_o,
  input  logic dmem_req_ready_i,
  output logic [31:0] dmem_req_addr_o,
  output logic dmem_req_write_o,
  output logic [31:0] dmem_req_wdata_o,
  output logic [3:0] dmem_req_wstrb_o,
  input  logic dmem_rsp_valid_i,
  output logic dmem_rsp_ready_o,
  input  logic [31:0] dmem_rsp_rdata_i,
  input  logic dmem_rsp_error_i,
  output logic halted_o,
  output logic [31:0] trap_pc_o,
  output logic [31:0] trap_cause_o,
  output logic [31:0] trap_value_o,
  output logic [63:0] cycle_o,
  output logic [63:0] instret_o,
  output cpu01_pkg::cpu01_retire_t retire_o,
  output cpu03_pkg::cpu03_debug_t debug_o
);
  cpu03_pkg::access_t unused_ifetch_access, unused_data_access, unused_iline_access, unused_dline_access;
  cpu03_pkg::access_result_t ifetch_result, data_result, iline_result, dline_result;
  cpu03_pkg::priv_rsp_t priv;
  cpu03_pkg::priv_req_t unused_priv;
  always_comb begin
    priv = '0; priv.privilege = 2'b11;
    ifetch_result.allow = (unused_ifetch_access.addr & UNCACHED_MASK) != (UNCACHED_BASE & UNCACHED_MASK);
    ifetch_result.cacheable = ifetch_result.allow;
    iline_result.allow = (unused_iline_access.addr & UNCACHED_MASK) != (UNCACHED_BASE & UNCACHED_MASK);
    iline_result.cacheable = iline_result.allow;
    data_result.allow = 1;
    data_result.cacheable = (unused_data_access.addr & UNCACHED_MASK) != (UNCACHED_BASE & UNCACHED_MASK);
    dline_result.allow = 1;
    dline_result.cacheable = (unused_dline_access.addr & UNCACHED_MASK) != (UNCACHED_BASE & UNCACHED_MASK);
  end
  cpu03_system #(.RESET_PC(RESET_PC), .ENABLE_PRIV(1'b0), .ICACHE_LINES(ICACHE_LINES), .DCACHE_LINES(DCACHE_LINES)) system_i (
    .clk_i, .rst_ni, .imem_req_valid_o, .imem_req_ready_i, .imem_req_addr_o, .imem_rsp_valid_i, .imem_rsp_ready_o, .imem_rsp_rdata_i, .imem_rsp_error_i, .dmem_req_valid_o, .dmem_req_ready_i, .dmem_req_addr_o, .dmem_req_write_o, .dmem_req_wdata_o, .dmem_req_wstrb_o, .dmem_rsp_valid_i, .dmem_rsp_ready_o, .dmem_rsp_rdata_i, .dmem_rsp_error_i, .halted_o, .trap_pc_o, .trap_cause_o, .trap_value_o, .cycle_o, .instret_o, .retire_o, .debug_o,
    .priv_i(priv), .priv_o(unused_priv),
    .ifetch_access_o(unused_ifetch_access), .data_access_o(unused_data_access), .iline_access_o(unused_iline_access), .dline_access_o(unused_dline_access),
    .ifetch_access_i(ifetch_result), .data_access_i(data_result), .iline_access_i(iline_result), .dline_access_i(dline_result)
  );
endmodule
