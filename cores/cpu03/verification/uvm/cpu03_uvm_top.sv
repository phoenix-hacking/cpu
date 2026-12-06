`timescale 1ns/1ps
module cpu03_uvm_top;
  import uvm_pkg::*;
  import cpu03_uvm_pkg::*;
  logic clk=0;
  always #5 clk=~clk;
  cpu03_uvm_if vif(clk);
  assign vif.control='0;
  assign vif.sleeping=1'b0;
  cpu03_core dut(
    .clk_i(clk),.rst_ni(vif.rst_n),
    .imem_req_valid_o(vif.i_req_valid),.imem_req_ready_i(vif.i_req_ready),
    .imem_req_addr_o(vif.i_req_addr),.imem_rsp_valid_i(vif.i_rsp_valid),
    .imem_rsp_ready_o(vif.i_rsp_ready),.imem_rsp_rdata_i(vif.i_rsp_rdata),
    .imem_rsp_error_i(vif.i_rsp_error),
    .dmem_req_valid_o(vif.d_req_valid),.dmem_req_ready_i(vif.d_req_ready),
    .dmem_req_addr_o(vif.d_req_addr),.dmem_req_write_o(vif.d_req_write),
    .dmem_req_wdata_o(vif.d_req_wdata),.dmem_req_wstrb_o(vif.d_req_wstrb),
    .dmem_rsp_valid_i(vif.d_rsp_valid),.dmem_rsp_ready_o(vif.d_rsp_ready),
    .dmem_rsp_rdata_i(vif.d_rsp_rdata),.dmem_rsp_error_i(vif.d_rsp_error),
    .halted_o(vif.halted),.trap_pc_o(vif.trap_pc),.trap_cause_o(vif.trap_cause),
    .trap_value_o(vif.trap_value),.cycle_o(vif.cycles),.instret_o(vif.instret),
    .retire_o(vif.retired),.debug_o(vif.debug_state));
  initial begin
    uvm_config_db#(virtual cpu03_uvm_if)::set(null,"*","vif",vif);
    run_test();
  end
  initial begin #100000000; $fatal(1,"CPU03 UVM global watchdog"); end
endmodule
