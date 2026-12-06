`timescale 1ns/1ps
// Protected version of the CPU3 cached pipeline. IRQ/time inputs are synchronous
// here; cpu04_soc owns asynchronous pin synchronization and the device clocks.
module cpu04_core #(
  parameter logic [31:0] RESET_PC = 32'h00000000
) (
  input logic clk_i, rst_ni,
  output logic imem_req_valid_o,
  input logic imem_req_ready_i,
  output logic [31:0] imem_req_addr_o,
  input logic imem_rsp_valid_i,
  output logic imem_rsp_ready_o,
  input logic [31:0] imem_rsp_rdata_i,
  input logic imem_rsp_error_i,
  output logic dmem_req_valid_o,
  input logic dmem_req_ready_i,
  output logic [31:0] dmem_req_addr_o,
  output logic dmem_req_write_o,
  output logic [31:0] dmem_req_wdata_o,
  output logic [3:0] dmem_req_wstrb_o,
  input logic dmem_rsp_valid_i,
  output logic dmem_rsp_ready_o,
  input logic [31:0] dmem_rsp_rdata_i,
  input logic dmem_rsp_error_i,
  input logic irq_software_i, irq_timer_i, irq_external_i,
  input logic [63:0] time_i,
  input logic debug_halt_i, debug_resume_i, debug_step_i,
  output logic halted_o, sleeping_o,
  output logic [31:0] trap_pc_o, trap_cause_o, trap_value_o,
  output logic [63:0] cycle_o, instret_o,
  output cpu01_pkg::cpu01_retire_t retire_o,
  output cpu03_pkg::cpu03_debug_t debug_o,
  output cpu04_pkg::csr_state_t csr_o,
  output cpu03_pkg::priv_req_t control_o
);
  import cpu03_pkg::*;
  import cpu04_pkg::*;
  priv_rsp_t priv_rsp;
  priv_req_t priv_req;
  access_t ifetch_access, data_access, iline_access, dline_access;
  access_result_t ifetch_result, data_result, iline_result, dline_result;
  logic [1:0] data_privilege;
  logic ifetch_allow, data_allow, iline_allow, dline_allow;
  logic [63:0] unused_engine_cycle, unused_engine_instret;

  function automatic logic cache_ram(input logic [31:0] address,input logic [4:0] size);
    logic [32:0] limit;
    limit = {1'b0,address} + {28'b0,size};
    return limit <= {1'b0,RAM_BASE+RAM_BYTES};
  endfunction

  cpu04_csr csr (
    .clk_i, .rst_ni,
    .csr_valid_i(priv_req.csr_valid), .csr_addr_i(priv_req.csr_addr),
    .csr_op_i(priv_req.csr_funct3[1:0]), .csr_source_i(priv_req.csr_source),
    .csr_read_i(priv_req.csr_read), .csr_write_i(priv_req.csr_write),
    .csr_commit_i(priv_req.csr_commit), .csr_rdata_o(priv_rsp.csr_rdata),
    .csr_illegal_o(priv_rsp.csr_illegal), .retire_success_i(priv_req.retire_success),
    .trap_valid_i(priv_req.trap_valid), .trap_pc_i(priv_req.trap_pc),
    .trap_cause_i(priv_req.trap_cause), .trap_tval_i(priv_req.trap_tval),
    .mret_commit_i(priv_req.mret_commit),
    .irq_software_i, .irq_timer_i, .irq_external_i, .time_i,
    .irq_pending_o(priv_rsp.irq_pending), .irq_wake_o(priv_rsp.irq_wake),
    .irq_cause_o(priv_rsp.irq_cause), .trap_vector_o(priv_rsp.trap_vector),
    .mret_pc_o(priv_rsp.mret_pc), .mret_illegal_o(priv_rsp.mret_illegal),
    .wfi_illegal_o(priv_rsp.wfi_illegal), .privilege_o(priv_rsp.privilege),
    .data_privilege_o(data_privilege), .state_o(csr_o)
  );
  assign priv_rsp.halt_req = debug_halt_i;
  assign priv_rsp.resume = debug_resume_i;
  assign priv_rsp.step = debug_step_i;
  assign control_o = priv_req;
  assign sleeping_o = priv_req.sleeping;
  assign cycle_o = csr_o.mcycle;
  assign instret_o = csr_o.minstret;

  cpu04_pmp instruction_permission (
    .cfg_i(csr_o.pmpcfg), .addr_i(csr_o.pmpaddr), .privilege_i(priv_rsp.privilege),
    .address_i(ifetch_access.addr), .bytes_i(ifetch_access.size),
    .write_i(ifetch_access.write), .execute_i(ifetch_access.execute), .allow_o(ifetch_allow)
  );
  cpu04_pmp data_permission (
    .cfg_i(csr_o.pmpcfg), .addr_i(csr_o.pmpaddr), .privilege_i(data_privilege),
    .address_i(data_access.addr), .bytes_i(data_access.size),
    .write_i(data_access.write), .execute_i(data_access.execute), .allow_o(data_allow)
  );
  cpu04_pmp instruction_line_permission (
    .cfg_i(csr_o.pmpcfg), .addr_i(csr_o.pmpaddr), .privilege_i(priv_rsp.privilege),
    .address_i(iline_access.addr), .bytes_i(iline_access.size),
    .write_i(iline_access.write), .execute_i(iline_access.execute), .allow_o(iline_allow)
  );
  cpu04_pmp data_line_permission (
    .cfg_i(csr_o.pmpcfg), .addr_i(csr_o.pmpaddr), .privilege_i(data_privilege),
    .address_i(dline_access.addr), .bytes_i(dline_access.size),
    .write_i(dline_access.write), .execute_i(dline_access.execute), .allow_o(dline_allow)
  );
  assign ifetch_result.allow = !ifetch_access.valid ||
                               (ifetch_allow && cache_ram(ifetch_access.addr,ifetch_access.size));
  assign ifetch_result.cacheable = cache_ram(ifetch_access.addr,ifetch_access.size);
  assign data_result.allow = !data_access.valid || data_allow;
  assign data_result.cacheable = cache_ram(data_access.addr,data_access.size);
  assign iline_result.allow = !iline_access.valid ||
                              (iline_allow && cache_ram(iline_access.addr,iline_access.size));
  assign iline_result.cacheable = cache_ram(iline_access.addr,iline_access.size);
  assign dline_result.allow = !dline_access.valid || dline_allow;
  assign dline_result.cacheable = cache_ram(dline_access.addr,dline_access.size);

  cpu03_system #(.RESET_PC(RESET_PC), .ENABLE_PRIV(1'b1)) engine (
    .clk_i, .rst_ni,
    .imem_req_valid_o, .imem_req_ready_i, .imem_req_addr_o,
    .imem_rsp_valid_i, .imem_rsp_ready_o, .imem_rsp_rdata_i, .imem_rsp_error_i,
    .dmem_req_valid_o, .dmem_req_ready_i, .dmem_req_addr_o,
    .dmem_req_write_o, .dmem_req_wdata_o, .dmem_req_wstrb_o,
    .dmem_rsp_valid_i, .dmem_rsp_ready_o, .dmem_rsp_rdata_i, .dmem_rsp_error_i,
    .halted_o, .trap_pc_o, .trap_cause_o, .trap_value_o,
    .cycle_o(unused_engine_cycle), .instret_o(unused_engine_instret), .retire_o, .debug_o,
    .priv_i(priv_rsp), .priv_o(priv_req),
    .ifetch_access_o(ifetch_access), .ifetch_access_i(ifetch_result),
    .data_access_o(data_access), .data_access_i(data_result),
    .iline_access_o(iline_access), .iline_access_i(iline_result),
    .dline_access_o(dline_access), .dline_access_i(dline_result)
  );
endmodule
