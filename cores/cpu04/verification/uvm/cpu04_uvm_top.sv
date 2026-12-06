`timescale 1ns/1ps
module cpu04_uvm_top;
  import uvm_pkg::*;
  import cpu04_uvm_pkg::*;
  logic clk=0;
  always #5 clk=~clk;
  cpu03_uvm_if vif(clk);
  cpu04_state_if state_vif(clk);
  assign state_vif.rst_n=vif.rst_n;
  cpu04_core dut(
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
    .irq_software_i(vif.irq_software),.irq_timer_i(vif.irq_timer),.irq_external_i(vif.irq_external),
    .time_i(vif.timer),.debug_halt_i(vif.debug_halt),.debug_resume_i(vif.debug_resume),.debug_step_i(vif.debug_step),
    .halted_o(vif.halted),.sleeping_o(vif.sleeping),
    .trap_pc_o(vif.trap_pc),.trap_cause_o(vif.trap_cause),.trap_value_o(vif.trap_value),
    .cycle_o(vif.cycles),.instret_o(vif.instret),.retire_o(vif.retired),.debug_o(vif.debug_state),
    .csr_o(state_vif.state),.control_o(vif.control));
  initial begin
    vif.privileged=1;
    uvm_config_db#(virtual cpu03_uvm_if)::set(null,"*","vif",vif);
    uvm_config_db#(virtual cpu04_state_if)::set(null,"*","state_vif",state_vif);
    run_test();
  end
  initial begin #100000000;$fatal(1,"CPU04 UVM global watchdog");end
endmodule
