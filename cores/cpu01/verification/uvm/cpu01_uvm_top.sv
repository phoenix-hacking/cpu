`timescale 1ns/1ps
module cpu01_uvm_top;
  import uvm_pkg::*;
  import cpu01_uvm_pkg::*;
  logic clk=0;
  always #5 clk=~clk;
  cpu01_uvm_if bus(clk);
  cpu01_core dut(
    .clk_i(clk),.rst_ni(bus.rst_n),
    .mem_req_valid_o(bus.req_valid),.mem_req_ready_i(bus.req_ready),
    .mem_req_addr_o(bus.req_addr),.mem_req_write_o(bus.req_write),
    .mem_req_wdata_o(bus.req_wdata),.mem_req_wstrb_o(bus.req_wstrb),.mem_req_instr_o(bus.req_instr),
    .mem_rsp_valid_i(bus.rsp_valid),.mem_rsp_ready_o(bus.rsp_ready),
    .mem_rsp_rdata_i(bus.rsp_rdata),.mem_rsp_error_i(bus.rsp_error),
    .halted_o(bus.halted),.trap_pc_o(bus.trap_pc),.trap_cause_o(bus.trap_cause),
    .trap_value_o(bus.trap_value),.cycle_o(bus.cycles),.instret_o(bus.instret),.retire_o(bus.retired)
  );
  initial begin
    uvm_config_db#(virtual cpu01_uvm_if)::set(null,"uvm_test_top.env.*","vif",bus);
    run_test();
  end
  initial begin
    #100000000;
    $fatal(1,"Global UVM simulation watchdog expired");
  end
endmodule
