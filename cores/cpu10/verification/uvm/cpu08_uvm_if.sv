`timescale 1ns/1ps
interface cpu08_uvm_if(input logic clk);
  import cpu05_pkg::*;
  logic rst_n,active,done,commit_ready,prediction_enable;
  int stage;
  cpu08_pkg::backend_debug_t debug;
  cpu08_pkg::allocation_t allocated[2];
  cpu08_pkg::issue_t issued[cpu08_pkg::FU_COUNT];
  cpu08_pkg::result_t completed[cpu08_pkg::FU_COUNT];
  logic[cpu08_pkg::FU_COUNT-1:0] issue_ready,result_ready;
  logic[63:0] time_value;
  logic cvalid,cready,crvalid,crready,clear_res;
  mem_req_t creq,mreq;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready;
  retire_t retired[2];
  csr_state_t csrs;
  assert property(@(posedge clk)disable iff(!rst_n) cvalid&&!cready |=> cvalid&&$stable(creq))
    else $fatal(1,"CPU08_CORE_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) mvalid&&!mready |=> mvalid&&$stable(mreq))
    else $fatal(1,"CPU08_MEMORY_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) mrvalid&&!mrready |=> mrvalid&&$stable(mrsp))
    else $fatal(1,"CPU08_AGENT_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) retired[0].valid&&retired[0].trap |->
    !retired[0].rd_write&&!retired[0].fp_write&&!retired[0].mem_write&&retired[0].mem_mask==0)
    else $fatal(1,"CPU08_TRAP_EFFECT");
  assert property(@(posedge clk)disable iff(!rst_n) retired[1].valid |-> retired[0].valid&&!retired[0].trap&&!retired[1].trap)
    else $fatal(1,"CPU08_RETIRE_PREFIX");
endinterface
