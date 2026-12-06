`timescale 1ns/1ps
interface cpu05_uvm_if(input logic clk);
  import cpu05_pkg::*;
  logic rst_n,active,done;
  logic[63:0] time_value;
  logic cvalid,cready,crvalid,crready,clear_res;
  mem_req_t creq,mreq;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready;
  retire_t retired;
  csr_state_t csrs;
  assert property(@(posedge clk)disable iff(!rst_n) cvalid&&!cready |=> cvalid&&$stable(creq))
    else $fatal(1,"CPU05_CORE_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) mvalid&&!mready |=> mvalid&&$stable(mreq))
    else $fatal(1,"CPU05_MEMORY_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) mrvalid&&!mrready |=> mrvalid&&$stable(mrsp))
    else $fatal(1,"CPU05_AGENT_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n) retired.valid&&retired.trap |->
    !retired.rd_write&&!retired.fp_write&&!retired.mem_write&&retired.mem_mask==0)
    else $fatal(1,"CPU05_TRAP_EFFECT");
endinterface
