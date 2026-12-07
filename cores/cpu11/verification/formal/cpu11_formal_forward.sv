`timescale 1ns/1ps
// Actual LSQ, reduced to four dynamic owners. Data and alias choice remain symbolic.
module cpu11_formal_forward #(parameter int FULL_OLDER=1, SLOT_SWAP=0)(input logic clk, input logic[63:0] older_data,newer_data,younger_data,memory_data,
  input logic newer_alias,
  output logic[3:0] formal_seen=0);
  import cpu05_pkg::*; import cpu08_pkg::*; import cpu11_pkg::*;
  logic [5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk) if(cycle<63) cycle<=cycle+1;
  live_t owners[4];
  translate_req_t xreq; translate_rsp_t xrsp;
  data_req_t req; data_rsp_t rsp;
  result_t result;
  memory_event_t event_out,complete_out,replay_out,translation_out;
  memory_debug_t debug_out;
  logic xv,xrv,xrr,dv,drv,drr,issue,replay;
  logic [63:0] issue_token,replay_token,replay_pc;
  localparam int OLD_SLOT=SLOT_SWAP?1:0, NEW_SLOT=SLOT_SWAP?0:1;
  logic [63:0] expect_word;
  logic [7:0][63:0] expect_sources;
  logic [7:0] expect_mask;
  logic[3:0] formal_cover;
  always_comb begin
    formal_cover[0]=result.valid&&result.token==3;
    formal_cover[1]=event_out.valid&&event_out.token==3&&newer_alias;
    formal_cover[2]=event_out.valid&&event_out.token==3&&!newer_alias;
    formal_cover[3]=result.valid&&newer_data!=older_data&&younger_data!=expect_word;
  end
  always_ff @(posedge clk)if(rst_n)formal_seen<=formal_seen|formal_cover;
  integer old_bytes,new_bytes,old_offset;
  localparam logic[1:0] newer_size=1,older_size=2;
  localparam logic[2:0] newer_offset=2,older_offset=0;
  always_comb begin
    old_bytes=FULL_OLDER?8:(1<<older_size);
    old_offset=FULL_OLDER?0:int'(older_offset);
    new_bytes=1<<newer_size;
    for(int i=0;i<4;i++)owners[i]='0;
    owners[OLD_SLOT].valid=rst_n;owners[OLD_SLOT].token=1;
    owners[OLD_SLOT].source_ready=3'b011;
    owners[OLD_SLOT].uop.insn=32'h00000023 | ((FULL_OLDER?32'd3:32'(older_size))<<12);
    owners[OLD_SLOT].uop.pc=64'h100;owners[OLD_SLOT].uop.length=4;
    owners[OLD_SLOT].operand[0]=64'h80000000+64'(old_offset);
    owners[OLD_SLOT].operand[1]=older_data;
    owners[NEW_SLOT].valid=rst_n;owners[NEW_SLOT].token=2;
    owners[NEW_SLOT].source_ready=3'b011;
    owners[NEW_SLOT].uop.insn=32'h00000023 | (32'(newer_size)<<12);
    owners[NEW_SLOT].uop.pc=64'h104;owners[NEW_SLOT].uop.length=4;
    owners[NEW_SLOT].operand[0]=(newer_alias?64'h80000000:64'h80000010)+64'(newer_offset);
    owners[NEW_SLOT].operand[1]=newer_data;
    owners[2].valid=rst_n;owners[2].token=3;owners[2].source_ready=3'b001;
    owners[2].uop.insn=32'h00003003;owners[2].uop.pc=64'h108;owners[2].uop.length=4;
    owners[2].operand[0]=64'h80000000;
    // Complete younger data is intentionally present, but is never a legal source.
    owners[3].valid=rst_n;owners[3].token=4;owners[3].source_ready=3'b011;
    owners[3].uop.insn=32'h00003023;owners[3].uop.pc=64'h10c;owners[3].uop.length=4;
    owners[3].operand[0]=64'h80000000;owners[3].operand[1]=younger_data;
    expect_word=memory_data;expect_sources='0;expect_mask=0;
    for(int b=0;b<8;b++)begin
      if(b>=old_offset&&b<old_offset+old_bytes)begin
        expect_word[8*b+:8]=8'(older_data>>(8*(b-old_offset)));
        expect_sources[b]=1;expect_mask[b]=1;
      end
      if(newer_alias&&b>=int'(newer_offset)&&b<int'(newer_offset)+new_bytes)begin
        expect_word[8*b+:8]=8'(newer_data>>(8*(b-int'(newer_offset))));
        expect_sources[b]=2;expect_mask[b]=1;
      end
    end
  end
  always_ff @(posedge clk)begin
    xrv<=rst_n&&xv;
    xrsp<='0;xrsp.token<=xreq.token;xrsp.pa<=xreq.va;
    drv<=rst_n&&dv;
    rsp<='0;rsp.token<=req.token;rsp.response.rdata<=memory_data;
  end
  cpu11_lsq #(.ENTRIES(4),.SSIT_ENTRIES(2),.AGING_INTERVAL(8)) dut(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_CONSERVATIVE),.live_i(owners),
    .snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .translate_valid_o(xv),.translate_ready_i(1'b1),.translate_req_o(xreq),
    .translate_rsp_valid_i(xrv),.translate_rsp_ready_o(xrr),.translate_rsp_i(xrsp),
    .data_valid_o(dv),.data_ready_i(1'b1),.data_req_o(req),
    .data_rsp_valid_i(drv),.data_rsp_ready_o(drr),.data_rsp_i(rsp),
    .result_o(result),.result_ready_i(1'b1),.issue_o(issue),.issue_token_o(issue_token),
    .replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_out),.completion_o(complete_out),.replay_o(replay_out),
    .translation_o(translation_out),.debug_o(debug_out));
  always_ff @(posedge clk)if(rst_n)begin
    assume($stable({older_data,newer_data,younger_data,memory_data,newer_alias}));
    assert(!replay);
    if(event_out.valid&&event_out.token==3)begin
      assert(event_out.byte_source==expect_sources);
      assert(event_out.forward_mask==expect_mask);
      assert(!event_out.store);
    end
    if(result.valid)begin
      assert(result.token==3);assert(!result.fault);
      assert(result.value==expect_word);assert(result.mem_rdata==expect_word);
    end
    cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);cover(formal_cover[3]);
  end
endmodule
