`timescale 1ns/1ps
module cpu02_uvm_top;
  import uvm_pkg::*;
  import cpu02_uvm_pkg::*;
  logic clk=0;
  always #5 clk=~clk;
  cpu02_uvm_if bus(clk);
  cpu02_core dut(
    .clk_i(clk),.rst_ni(bus.rst_n),
    .imem_req_valid_o(bus.i_req_valid),.imem_req_ready_i(bus.i_req_ready),.imem_req_addr_o(bus.i_req_addr),
    .imem_rsp_valid_i(bus.i_rsp_valid),.imem_rsp_ready_o(bus.i_rsp_ready),
    .imem_rsp_rdata_i(bus.i_rsp_rdata),.imem_rsp_error_i(bus.i_rsp_error),
    .dmem_req_valid_o(bus.d_req_valid),.dmem_req_ready_i(bus.d_req_ready),.dmem_req_addr_o(bus.d_req_addr),
    .dmem_req_write_o(bus.d_req_write),.dmem_req_wdata_o(bus.d_req_wdata),.dmem_req_wstrb_o(bus.d_req_wstrb),
    .dmem_rsp_valid_i(bus.d_rsp_valid),.dmem_rsp_ready_o(bus.d_rsp_ready),
    .dmem_rsp_rdata_i(bus.d_rsp_rdata),.dmem_rsp_error_i(bus.d_rsp_error),
    .halted_o(bus.halted),.trap_pc_o(bus.trap_pc),.trap_cause_o(bus.trap_cause),.trap_value_o(bus.trap_value),
    .cycle_o(bus.cycles),.instret_o(bus.instret),.retire_o(bus.retired),.debug_o(bus.debug_state)
  );
  initial begin
    uvm_config_db#(virtual cpu02_uvm_if)::set(null,"uvm_test_top.env.*","vif",bus);
    run_test();
  end
  initial begin
    #100000000;
    $fatal(1,"CPU2 UVM global watchdog expired");
  end
endmodule
