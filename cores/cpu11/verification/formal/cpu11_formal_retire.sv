`timescale 1ns/1ps
// Replay arrives at the real backend while two ALUs complete and head work retires.
module cpu11_formal_retire #(parameter int SELECT_NEWEST=0)(input logic clk,input logic request_replay,commit_ready,
  output logic[3:0] formal_seen=0);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  logic [5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  uop_t dispatch[2];logic [1:0] dispatch_valid,dispatch_ready;
  issue_t issues[FU_COUNT];result_t results[FU_COUNT];
  logic [FU_COUNT-1:0] issue_ready,result_ready;
  live_t owners[4];retire_t retired[2];logic [63:0] retired_tokens[2];
  allocation_t allocations[2];backend_debug_t debug_out;
  logic replay,redirect,inclusive,empty,memory_ready;
  logic [63:0] replay_token,redirect_pc,redirect_token,x[32],f[32];
  logic [3:0] live_count;
  logic head_done;
  logic[3:0] formal_cover;
  always_comb begin
    formal_cover[0]=replay&&head_done&&commit_ready;
    formal_cover[1]=replay&&live_count>1;
    formal_cover[2]=retired[0].valid&&!replay;
    formal_cover[3]=replay&&(results[0].valid||results[1].valid);
  end
  always_ff @(posedge clk)if(rst_n)formal_seen<=formal_seen|formal_cover;
  always_comb begin
    dispatch_valid=rst_n?2'b11:2'b00;
    for(int lane=0;lane<2;lane++)begin
      dispatch[lane]='0;dispatch[lane].pc=64'h100+64'(lane*4);
      dispatch[lane].predicted_pc=dispatch[lane].pc+4;
      dispatch[lane].raw=32'h00000013;dispatch[lane].insn=32'h00000013;
      dispatch[lane].length=4;dispatch[lane].kind=OP_ALU;
    end
    live_count=0;head_done=0;replay_token=0;
    for(int i=0;i<4;i++)if(owners[i].valid)begin
      live_count++;
      if(owners[i].head&&owners[i].done)head_done=1;
      if(replay_token==0||(SELECT_NEWEST!=0?owners[i].token>replay_token:owners[i].token<replay_token))
        replay_token=owners[i].token;
    end
    replay=request_replay&&rst_n&&live_count!=0;
    for(int p=0;p<FU_COUNT;p++)issue_ready[p]=!results[p].valid||result_ready[p];
  end
  always_ff @(posedge clk)begin
    for(int p=0;p<FU_COUNT;p++)begin
      if(!rst_n)results[p]<='0;
      else if(issue_ready[p])begin
        results[p]<='0;
        if(issues[p].valid)begin
          results[p].valid<=1;results[p].token<=issues[p].token;
          results[p].next_pc<=issues[p].uop.pc+4;
        end
      end
    end
    if(rst_n)begin
      if(replay)begin
        for(int lane=0;lane<2;lane++)assert(!retired[lane].valid);
        assert(redirect);assert(inclusive);assert(redirect_token==replay_token);
      end
      if(cycle>1&&$past(replay))
        for(int i=0;i<4;i++)if(owners[i].valid)assert(owners[i].token<$past(replay_token));
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);cover(formal_cover[3]);
    end
  end
  cpu11_backend #(.ENTRIES(4),.WIDTH(2),.INTEGER_REGS(33),.FP_REGS(33)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),
    .dispatch_ready_o(dispatch_ready),.issue_ready_i(issue_ready),.issue_o(issues),
    .result_i(results),.result_ready_o(result_ready),.commit_ready_i(commit_ready),.flush_i(1'b0),
    .memory_issue_i(1'b0),.memory_token_i(64'b0),.memory_result_i(result_t'('0)),
    .memory_result_ready_o(memory_ready),.replay_valid_i(replay),.replay_token_i(replay_token),
    .replay_pc_i(64'h108),.live_o(owners),.retire_o(retired),.retire_token_o(retired_tokens),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.redirect_token_o(redirect_token),
    .redirect_inclusive_o(inclusive),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocations),.debug_o(debug_out));
endmodule
