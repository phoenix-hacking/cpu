`timescale 1ns/1ps
interface cpu02_uvm_if(input logic clk);
  import cpu01_pkg::*;
  import cpu02_pkg::*;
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
  logic halted;
  logic [31:0] trap_pc,trap_cause,trap_value;
  logic [63:0] cycles,instret;
  cpu01_retire_t retired;
  cpu02_debug_t debug_state;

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
  a_instruction_alignment: assert property(
    @(posedge clk) disable iff(!rst_n) i_req_valid |-> i_req_addr[1:0]==0);
  a_data_alignment: assert property(
    @(posedge clk) disable iff(!rst_n) d_req_valid |-> d_req_addr[1:0]==0);
  a_read_strobes: assert property(
    @(posedge clk) disable iff(!rst_n) d_req_valid && !d_req_write |-> d_req_wstrb==0);
  // Stage identities must survive a stall. Recovery kills younger work even
  // when its normal transfer is blocked. Independent request/retirement
  // scoreboards establish side-effect authority; a mirrored debug flag cannot.
  a_decode_hold: assert property(
    @(posedge clk) disable iff(!rst_n) debug_state.id_stall |=>
      debug_state.stage_valid[1] && $stable({debug_state.id_pc,debug_state.id_insn,debug_state.id_seq}));
  a_execute_hold: assert property(
    @(posedge clk) disable iff(!rst_n) debug_state.ex_stall |=>
      debug_state.stage_valid[2] && $stable({debug_state.ex_pc,debug_state.ex_insn,debug_state.ex_seq}));
  a_memory_hold: assert property(
    @(posedge clk) disable iff(!rst_n) debug_state.mem_stall |=>
      debug_state.stage_valid[3] && $stable({debug_state.mem_pc,debug_state.mem_insn,debug_state.mem_seq}));
  a_redirect_kills_front: assert property(
    @(posedge clk) disable iff(!rst_n) debug_state.redirect |=> !debug_state.stage_valid[0] && !debug_state.stage_valid[1]);
  a_x0: assert property(
    @(posedge clk) disable iff(!rst_n) retired.valid && retired.rd_we |-> retired.rd_addr!=0);
  a_trap_has_no_write: assert property(
    @(posedge clk) disable iff(!rst_n) retired.valid && retired.trap |->
      !retired.rd_we && retired.mem_wmask==0);
  a_halt_quiescent: assert property(
    @(posedge clk) disable iff(!rst_n) halted |-> !i_req_valid && !d_req_valid);
endinterface
