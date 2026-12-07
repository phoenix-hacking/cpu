`timescale 1ns/1ps
// Actual LSQ: an older address resolves after retained younger readers.
module cpu11_formal_replay #(parameter int FAULTS=0)(input logic clk,input logic[63:0] memory_word,input logic[1:0] store_delay,
  output logic[3:0] formal_seen=0);
  import cpu05_pkg::*; import cpu08_pkg::*; import cpu11_pkg::*;
  logic [5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  live_t owners[3];translate_req_t xreq;translate_rsp_t xrsp;
  data_req_t req;data_rsp_t rsp;result_t result;
  memory_event_t event_out,complete_out,replay_out,translation_out;
  memory_debug_t debug_out;
  logic xv,xrv,xrr,dv,drv,drr,issue,replay;
  logic [63:0] issue_token,replay_token,replay_pc;
  logic [1:0] observed_load=0,observed_fault=0;
  logic saw_store_replay=0,saw_snoop_replay=0;
  logic[3:0] formal_cover;
  wire snoop=cycle==20;
  always_comb begin
    if(FAULTS!=3)begin
      formal_cover[0]=saw_store_replay;formal_cover[1]=saw_snoop_replay;
      formal_cover[2]=replay&&result.valid;formal_cover[3]=cycle>=22&&observed_load!=0;
    end else begin
      formal_cover[0]=observed_fault==3;formal_cover[1]=cycle==20&&!replay;
      formal_cover[2]=xrv&&xrsp.token==1&&!replay;formal_cover[3]=cycle>=22&&observed_load==0;
    end
  end
  always_ff @(posedge clk)if(rst_n)formal_seen<=formal_seen|formal_cover;
  always_comb begin
    for(int i=0;i<3;i++)begin
      owners[i]='0;owners[i].valid=rst_n;owners[i].token=64'(i+1);
      owners[i].uop.pc=64'h100+64'(i*4);owners[i].uop.length=4;
      owners[i].uop.insn=i==0?32'h00003023:32'h00003003;
      owners[i].source_ready=i==0?{1'b0,1'b1,(cycle>=8+6'(store_delay))}:3'b001;
      owners[i].operand[0]=64'h80000000;owners[i].operand[1]=64'h1234;
    end
  end
  always_ff @(posedge clk)begin
    xrv<=rst_n&&xv;xrsp<='0;xrsp.token<=xreq.token;xrsp.pa<=xreq.va;
    xrsp.fault<=((xreq.token==2&&(FAULTS&1)!=0)||(xreq.token==3&&(FAULTS&2)!=0));
    xrsp.cause<=13;xrsp.tval<=xreq.va;
    drv<=rst_n&&dv;rsp<='0;rsp.token<=req.token;rsp.response.rdata<=memory_word;
    if(!rst_n)begin observed_load<=0;observed_fault<=0;saw_store_replay<=0;saw_snoop_replay<=0;end
    else begin
      assume($stable({memory_word,store_delay}));
      if(event_out.valid&&!event_out.store)begin
        assert(event_out.token==2||event_out.token==3);
        observed_load[event_out.token-2]<=1;
      end
      if(translation_out.valid&&translation_out.fault)observed_fault[translation_out.token-2]<=1;
      if(xrv&&xrsp.token==1)begin
        if(observed_load!=0)begin
          assert(replay);assert(replay_token==(observed_load[0]?64'd2:64'd3));
          assert(replay_out.related_token==1);saw_store_replay<=1;
        end else assert(!replay);
      end
      if(snoop)begin
        if(observed_load!=0)begin
          assert(replay);assert(replay_token==(observed_load[0]?64'd2:64'd3));
          assert(replay_out.related_token==0);saw_snoop_replay<=1;
        end else assert(!replay);
      end
      if(replay)begin
        assert(replay_token==2||replay_token==3);
        assert(!observed_fault[replay_token-2]);
        assert(replay_pc==64'h100+4*(replay_token-1));
      end
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);cover(formal_cover[3]);
    end
  end
  cpu11_lsq #(.ENTRIES(3),.SSIT_ENTRIES(2),.AGING_INTERVAL(8)) dut(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_BLIND),.live_i(owners),
    .snoop_valid_i(snoop),.snoop_addr_i(64'h80000000),
    .translate_valid_o(xv),.translate_ready_i(1'b1),.translate_req_o(xreq),
    .translate_rsp_valid_i(xrv),.translate_rsp_ready_o(xrr),.translate_rsp_i(xrsp),
    .data_valid_o(dv),.data_ready_i(1'b1),.data_req_o(req),
    .data_rsp_valid_i(drv),.data_rsp_ready_o(drr),.data_rsp_i(rsp),
    .result_o(result),.result_ready_i(1'b0),.issue_o(issue),.issue_token_o(issue_token),
    .replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_out),.completion_o(complete_out),.replay_o(replay_out),
    .translation_o(translation_out),.debug_o(debug_out));
endmodule
