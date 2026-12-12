`timescale 1ns/1ps
// Shared pin-level verification interface for the cached cores. CPU4's top
// connects the additional privileged controls; CPU3 leaves them inactive.
interface cpu03_uvm_if(input logic clk);
  import cpu01_pkg::*;
  import cpu03_pkg::*;
  logic rst_n=0;
  logic i_req_valid,i_req_ready=0;
  logic [31:0] i_req_addr;
  logic i_rsp_valid=0,i_rsp_ready,i_rsp_error=0;
  logic [31:0] i_rsp_rdata=0;
  logic d_req_valid,d_req_ready=0,d_req_write;
  logic [31:0] d_req_addr,d_req_wdata;
  logic [3:0] d_req_wstrb;
  logic d_rsp_valid=0,d_rsp_ready,d_rsp_error=0;
  logic [31:0] d_rsp_rdata=0;
  logic halted,sleeping;
  logic [31:0] trap_pc,trap_cause,trap_value;
  logic [63:0] cycles,instret;
  cpu01_retire_t retired;
  cpu03_debug_t debug_state;
  priv_req_t control;
  logic [63:0] timer=0;
  logic irq_software=0,irq_timer=0,irq_external=0;
  logic debug_halt=0,debug_resume=0,debug_step=0;
  bit privileged=0;

  a_instruction_request_stable: assert property(
    @(posedge clk) disable iff(!rst_n)
    i_req_valid && !i_req_ready |=> i_req_valid && $stable(i_req_addr));
  a_data_request_stable: assert property(
    @(posedge clk) disable iff(!rst_n)
    d_req_valid && !d_req_ready |=> d_req_valid &&
      $stable({d_req_addr,d_req_write,d_req_wdata,d_req_wstrb}));
  a_instruction_response_stable: assert property(
    @(posedge clk) disable iff(!rst_n)
    i_rsp_valid && !i_rsp_ready |=> i_rsp_valid && $stable({i_rsp_rdata,i_rsp_error}));
  a_data_response_stable: assert property(
    @(posedge clk) disable iff(!rst_n)
    d_rsp_valid && !d_rsp_ready |=> d_rsp_valid && $stable({d_rsp_rdata,d_rsp_error}));
  a_instruction_bus_alignment: assert property(
    @(posedge clk) disable iff(!rst_n) i_req_valid |-> i_req_addr[1:0]==0);
  a_data_bus_alignment: assert property(
    @(posedge clk) disable iff(!rst_n) d_req_valid |-> d_req_addr[1:0]==0);
  a_instruction_pc_alignment: assert property(
    @(posedge clk) disable iff(!rst_n) retired.valid |-> !retired.pc[0]);
  a_read_strobes: assert property(
    @(posedge clk) disable iff(!rst_n) d_req_valid && !d_req_write |-> d_req_wstrb==0);
  a_x0: assert property(
    @(posedge clk) disable iff(!rst_n) retired.valid && retired.rd_we |-> retired.rd_addr!=0);
  a_trap_has_no_write: assert property(
    @(posedge clk) disable iff(!rst_n) retired.valid && retired.trap |->
      !retired.rd_we && retired.mem_wmask==0);
endinterface
