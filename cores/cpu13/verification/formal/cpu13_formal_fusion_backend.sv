`timescale 1ns/1ps
// A reduced actual CPU13 backend+executor: two ROB owners, two spare integer
// physical registers, arbitrary RV64 immediates, arbitrary request/result/commit
// stalls, late single-step, and an optional inclusive replay of either member.
// The independent two-owner ledger observes only public allocation/handshakes.
module cpu13_formal_fusion_backend #(parameter int CUT_MEMBER=0)(
  input logic clk,allow_issue,allow_first,allow_second,commit_ready,single_step,request_replay,
  input logic[19:0] upper,input logic[11:0] lower,
  output logic[5:0] formal_seen=0
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu13_fusion_pkg::*;
  logic[5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  logic sent=0,replayed=0;
  logic[1:0] alive=0,issued_model=0,done_model=0;
  logic[1:0] alive_d,issued_d,done_d;
  logic[63:0] expected_first=0,expected_second=0,committed=0,committed_d;
  logic[31:0] first_raw=0,second_raw=0;
  logic[63:0] retired_count=0,retired_d,completed_count=0,completed_d,issued_count=0,issued_count_d,stale_count=0,stale_d;
  logic[63:0] pair_count=0,pair_count_d;
  logic first_retired=0,second_retired=0,first_retired_d,second_retired_d;
  logic[1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[2];logic[31:0] raw[2];csr_state_t csr;
  issue_t ordinary_issue[FU_COUNT];result_t ordinary_result[FU_COUNT];
  logic[FU_COUNT-1:0] ordinary_ready,ordinary_result_ready;
  fusion_request_t offer,request,owner;
  logic fusion_ready,backend_fusion_ready;
  result_t fused_results[2],visible_results[2];
  logic[1:0] result_ready,backend_result_ready;
  logic[63:0] operations;
  fusion_debug_t fusion_debug;
  allocation_t allocation[2];backend_debug_t debug_out;
  live_t owners[2];retire_t retired[2];logic[63:0] retired_tokens[2];
  logic replay,redirect,inclusive,empty,memory_ready,step;
  logic[63:0] replay_token,redirect_pc,redirect_token,x[32],f[32];
  logic[5:0] formal_cover;
  logic signed[63:0] upper_reference,lower_reference;
  always_comb begin
    csr='0;csr.privilege=PRIV_M;
    raw[0]={upper,5'd5,7'h37};raw[1]={lower,5'd5,3'b000,5'd5,7'h13};
    upper_reference=64'($signed(upper));upper_reference=upper_reference<<<12;
    lower_reference=64'($signed(lower));
    dispatch_valid=rst_n&&!sent?2'b11:2'b00;
    step=sent&&single_step;
    replay_token=CUT_MEMBER==1?64'd1:64'd2;
    replay=rst_n&&CUT_MEMBER!=0&&!replayed&&sent&&request_replay&&
      (CUT_MEMBER==1?alive[0]:alive[1]);
    request=offer;request.valid=offer.valid&&allow_issue;
    backend_fusion_ready=fusion_ready&&allow_issue;
    for(int k=0;k<2;k++)begin
      visible_results[k]=fused_results[k];
      visible_results[k].valid=fused_results[k].valid&&(k==0?allow_first:allow_second);
      result_ready[k]=backend_result_ready[k]&&(k==0?allow_first:allow_second);
    end
    for(int p=0;p<FU_COUNT;p++)ordinary_ready[p]=!ordinary_result[p].valid;
    formal_cover[0]=allocation[0].valid&&allocation[1].valid;
    formal_cover[1]=offer.valid&&backend_fusion_ready;
    formal_cover[2]=fused_results[0].valid&&fused_results[1].valid&&!allow_first&&!allow_second;
    formal_cover[3]=pair_count==1&&step&&retired[0].valid&&retired_tokens[0]==1&&!retired[1].valid;
    formal_cover[4]=CUT_MEMBER==0?(first_retired&&second_retired):(replay&&pair_count==1);
    formal_cover[5]=CUT_MEMBER==0?(retired_count==2&&operations==1):
      CUT_MEMBER==1?(replayed&&alive==0&&stale_count==2):
        (replayed&&first_retired&&stale_count>=1);
  end
  cpu08_decode decode_first(.raw_i(raw[0]),.pc_i(64'h1000),.csr_i(csr),.uop_o(dispatch[0]));
  cpu08_decode decode_second(.raw_i(raw[1]),.pc_i(64'h1004),.csr_i(csr),.uop_o(dispatch[1]));
  cpu13_fused_execute executor(.clk_i(clk),.rst_ni(rst_n),.request_i(request),.ready_o(fusion_ready),
    .result_o(fused_results),.result_ready_i(result_ready),.accepted_operations_o(operations),.owner_o(owner));
  cpu13_backend #(.ENTRIES(2),.WIDTH(2),.INTEGER_REGS(34),.FP_REGS(33)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(ordinary_ready),.issue_o(ordinary_issue),.result_i(ordinary_result),.result_ready_o(ordinary_result_ready),
    .commit_ready_i(commit_ready),.flush_i(1'b0),.fusion_enable_i(1'b1),.single_step_i(step),
    .fusion_issue_o(offer),.fusion_issue_ready_i(backend_fusion_ready),.fusion_result_i(visible_results),
    .fusion_result_ready_o(backend_result_ready),.fusion_debug_o(fusion_debug),
    .memory_issue_i(1'b0),.memory_token_i(64'b0),.memory_result_i(result_t'('0)),.memory_result_ready_o(memory_ready),
    .replay_valid_i(replay),.replay_token_i(replay_token),.replay_pc_i(64'h1004),.live_o(owners),
    .retire_o(retired),.retire_token_o(retired_tokens),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),
    .redirect_token_o(redirect_token),.redirect_inclusive_o(inclusive),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocation),.debug_o(debug_out));
  always_comb begin: independent_ledger
    int index;
    index=0;alive_d=alive;issued_d=issued_model;done_d=done_model;
    committed_d=committed;retired_d=retired_count;completed_d=completed_count;
    issued_count_d=issued_count;stale_d=stale_count;pair_count_d=pair_count;
    first_retired_d=first_retired;second_retired_d=second_retired;
    if(rst_n)begin
      for(int lane=0;lane<2;lane++)if(retired[lane].valid)begin
        assert(commit_ready&&!replay);assert(retired_tokens[lane]==1||retired_tokens[lane]==2);
        index=int'(retired_tokens[lane]-1);
        assert(alive_d[index]&&done_d[index]);
        assert(index==0||first_retired_d);
        assert(retired[lane].order==retired_d&&retired[lane].pc==64'h1000+64'(4*index));
        assert(retired[lane].insn==(index==0?first_raw:second_raw));
        assert(retired[lane].length==4&&retired[lane].privilege==PRIV_M);
        assert(retired[lane].rd_write&&retired[lane].rd==5&&!retired[lane].trap);
        assert(retired[lane].rd_data==(index==0?expected_first:expected_second));
        assert(retired[lane].next_pc==64'h1004+64'(4*index));
        alive_d[index]=0;retired_d++;
        committed_d=index==0?expected_first:expected_second;
        if(index==0)first_retired_d=1;else second_retired_d=1;
      end
      assert(!step||!(retired[0].valid&&retired[1].valid));
      for(int k=0;k<2;k++)if(visible_results[k].valid&&backend_result_ready[k])begin
        assert(visible_results[k].token==64'(k+1));
        assert(visible_results[k].value==(k==0?expected_first:expected_second));
        if(alive_d[k]&&issued_d[k]&&!done_d[k])begin done_d[k]=1;completed_d++;end
        else stale_d++;
      end
      for(int p=0;p<FU_COUNT;p++)if(ordinary_result[p].valid&&ordinary_result_ready[p])begin
        assert(ordinary_result[p].token==1); // Only a dissolved first can be ordinary.
        if(alive_d[0]&&issued_d[0]&&!done_d[0])begin
          assert(ordinary_result[p].value==expected_first);done_d[0]=1;completed_d++;
        end else stale_d++;
      end
      if(replay)begin
        assert(redirect&&inclusive&&redirect_token==replay_token);
        for(int k=0;k<2;k++)if(64'(k+1)>=replay_token)alive_d[k]=0;
        assert(!retired[0].valid&&!retired[1].valid);
      end
      if(offer.valid&&backend_fusion_ready)begin
        assert(alive_d==3&&issued_d==0&&offer.first_token==1&&offer.second_token==2);
        assert(offer.first_uop.raw==first_raw&&offer.second_uop.raw==second_raw);
        issued_d=3;issued_count_d+=2;pair_count_d++;
      end
      for(int p=0;p<FU_COUNT;p++)if(ordinary_issue[p].valid&&ordinary_ready[p])begin
        assert(ordinary_issue[p].token==1&&alive_d[0]&&!issued_d[0]);
        assert(ordinary_issue[p].uop.raw==first_raw);issued_d[0]=1;issued_count_d++;
      end
      if(allocation[0].valid)begin
        assert(!sent&&allocation[1].valid&&allocation[0].token==1&&allocation[1].token==2);
        assert(allocation[1].source_token[0]==1&&allocation[0].physical_destination!=allocation[1].physical_destination);
        alive_d=3;
      end
    end
  end
  always_ff @(posedge clk)begin
    for(int p=0;p<FU_COUNT;p++)begin
      if(!rst_n)ordinary_result[p]<='0;
      else begin
        if(ordinary_result[p].valid&&ordinary_result_ready[p])ordinary_result[p].valid<=0;
        if(ordinary_issue[p].valid&&ordinary_ready[p])begin
          ordinary_result[p]<='0;ordinary_result[p].valid<=1;ordinary_result[p].token<=ordinary_issue[p].token;
          ordinary_result[p].value<=64'($signed(ordinary_issue[p].uop.raw&32'hfffff000));
          ordinary_result[p].next_pc<=ordinary_issue[p].uop.pc+4;
        end
      end
    end
    if(rst_n)begin
      assert(x[5]==committed);
      for(int a=0;a<32;a++)begin if(a!=5)assert(x[a]==0);assert(f[a]==0);end
      assert(debug_out.dispatched==(sent?64'd2:64'd0));
      assert(debug_out.issued==issued_count&&debug_out.completed==completed_count&&debug_out.retired==retired_count);
      assert(debug_out.stale_results==stale_count&&operations==pair_count&&fusion_debug.issued_pairs==pair_count);
      assert(debug_out.occupancy==16'(alive[0])+16'(alive[1]));
      alive<=alive_d;issued_model<=issued_d;done_model<=done_d;
      committed<=committed_d;retired_count<=retired_d;completed_count<=completed_d;
      issued_count<=issued_count_d;stale_count<=stale_d;pair_count<=pair_count_d;
      first_retired<=first_retired_d;second_retired<=second_retired_d;
      if(allocation[0].valid)begin
        sent<=1;first_raw<=raw[0];second_raw<=raw[1];
        expected_first<=64'(upper_reference);expected_second<=64'(upper_reference+lower_reference);
      end
      if(replay)replayed<=1;
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
      cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    end
  end
endmodule
