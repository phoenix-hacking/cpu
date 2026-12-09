`timescale 1ns/1ps
// Actual-backend ownership proof. Only the environment and independent public-
// interface ledger live here; scheduling, delivery and retirement are DUT RTL.
module cpu14_formal_issue #(
  parameter int MODE=0, FLUSH=0, NEGATIVE=0
)(input logic clk_i,input logic[1:0] arbitrary_ready,input logic arbitrary_commit);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  localparam int ENTRIES=2, WIDTH=2, OWNERS=4;
  logic[5:0] cycle=0;
  wire rst_n=(cycle!=0);
  wire flush=FLUSH&&(cycle==6);
  wire fair=(cycle>=(FLUSH?18:12));
  logic[2:0] sent=0;
  logic[1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[WIDTH];
  allocation_t allocation[WIDTH];
  logic[WIDTH-1:0] allocation_cluster;
  issue_t issue[FU_COUNT],observed_issue[FU_COUNT],held_issue[FU_COUNT];
  logic[FU_COUNT-1:0] issue_ready,result_ready,held=0,issue_cluster;
  result_t result_q[FU_COUNT],fusion_result[2];
  retire_t retire[WIDTH];
  logic[63:0] retire_token[WIDTH];
  live_t live[ENTRIES];
  logic empty;
  logic[OWNERS-1:0] allocated=0,issued=0,retired=0,cancelled=0;
  uop_t owner_uop[OWNERS];
  logic saw_hold=0,saw_pair=0,saw_reuse=0,saw_flush=0;
  logic[ENTRIES-1:0] slot_seen=0;
  logic[63:0] slot_token[ENTRIES];
  logic[24:0] checks;
  logic[OWNERS-1:0] edge_issued,edge_retired,edge_allocated;
  logic all_results_empty;

  always_comb begin
    dispatch_valid=0;
    for(int lane=0;lane<WIDTH;lane++)begin
      dispatch[lane]='0;
      dispatch[lane].kind=OP_ALU;
      dispatch[lane].pc=64'h1000+64'(sent+lane)*4;
      dispatch[lane].predicted_pc=dispatch[lane].pc+4;
      dispatch[lane].raw=32'h00000013;dispatch[lane].insn=32'h00000013;
      dispatch[lane].length=4;dispatch[lane].source_used=3'b001;
      dispatch[lane].source_reg[0]=5'(lane+1);
      if(rst_n&&!flush&&sent+lane<OWNERS&&(sent<2||cycle>=8))dispatch_valid[lane]=1;
    end
    issue_ready='0;
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!result_q[p].valid&&(fair||arbitrary_ready[p%2]);
      observed_issue[p]=issue[p];
    end
    // Exact checker control: duplicate an actually offered owner on a second
    // accepted port. All other public payloads remain identical.
    if(NEGATIVE&&issue[0].valid&&issue_ready[0])begin
      observed_issue[1]=issue[0];issue_ready[1]=1;
    end
    fusion_result[0]='0;fusion_result[1]='0;
  end

  cpu14_qualified_backend #(.ENTRIES(ENTRIES),.WIDTH(WIDTH),.INTEGER_REGS(33),.FP_REGS(33),.BANKS(2)) dut(
    .clk_i(clk_i),.rst_ni(rst_n),.predictive_enable_i(1'b0),.mode_i(2'(MODE)),
    .steering_i(1'b0),.writeback_enable_i(1'b1),.read_port_limit_i(2'd1),
    .write_port_limit_i(2'd2),.remote_port_limit_i(2'd2),.local_latency_i(8'd1),.remote_latency_i(8'd2),
    .allocation_cluster_o(allocation_cluster),.issue_cluster_o(issue_cluster),
    .dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issue),.result_i(result_q),.result_ready_o(result_ready),
    .commit_ready_i(fair||arbitrary_commit),.flush_i(flush),.fusion_enable_i(1'b0),.single_step_i(1'b0),
    .fusion_issue_ready_i(1'b0),.fusion_result_i(fusion_result),
    .memory_issue_i(1'b0),.memory_token_i(64'd0),.memory_result_i('0),
    .replay_valid_i(1'b0),.replay_token_i(64'd0),.replay_pc_i(64'd0),
    .live_o(live),.retire_o(retire),.retire_token_o(retire_token),.empty_o(empty),.allocation_o(allocation)
  );

  always_comb begin : independent_checks
    logic[OWNERS-1:0] live_mask;
    int live_count,expected_count;
    checks='1;edge_issued=0;edge_retired=0;edge_allocated=0;
    live_mask=0;live_count=0;expected_count=0;all_results_empty=1;
    checks[0]=!dispatch_ready[1]||dispatch_ready[0];
    for(int lane=0;lane<WIDTH;lane++)begin
      checks[1]&=allocation[lane].valid==(dispatch_valid[lane]&&dispatch_ready[lane]);
      if(allocation[lane].valid)begin
        checks[1]&=allocation[lane].uop==dispatch[lane];
        checks[2]&=allocation[lane].token>=1&&allocation[lane].token<=OWNERS;
        for(int t=0;t<OWNERS;t++)if(allocation[lane].token==t+1)begin
          checks[3]&=!allocated[t];checks[4]&=!edge_allocated[t];edge_allocated[t]=1;
        end
      end
    end
    for(int p=0;p<FU_COUNT;p++)begin
      if(observed_issue[p].valid&&issue_ready[p])begin
        checks[5]&=observed_issue[p].token>=1&&observed_issue[p].token<=OWNERS;
        for(int t=0;t<OWNERS;t++)if(observed_issue[p].token==t+1)begin
          checks[6]&=allocated[t]&&!cancelled[t]&&!retired[t];
          checks[7]&=!issued[t]&&!edge_issued[t];edge_issued[t]=1;
          checks[9]&=observed_issue[p].uop==owner_uop[t];
        end
        checks[8]&=(p==FU_ALU0||p==FU_ALU1)&&observed_issue[p].uop.kind==OP_ALU;
        checks[10]&=observed_issue[p].operand=='0&&observed_issue[p].source_token=='0;
        checks[11]&=MODE!=2||issue_cluster[p]==(p==FU_ALU1);
      end
      if(held[p]&&!flush)checks[12]&=issue[p]==held_issue[p];
      checks[13]&=!(issue[p].valid&&issue_ready[p]&&result_q[p].valid);
      if(result_q[p].valid)begin
        all_results_empty=0;
        for(int t=0;t<OWNERS;t++)if(result_q[p].token==t+1)checks[14]&=allocated[t]&&issued[t];
      end
      // A result remains in this environment's one-entry service register until
      // accepted or cancelled. Its immutable payload is constructed at issue.
      if(result_q[p].valid)checks[15]&=result_q[p].value==0&&result_q[p].next_pc==64'h1000+4*result_q[p].token;
    end
    for(int lane=0;lane<WIDTH;lane++)if(retire[lane].valid)begin
      checks[16]&=retire_token[lane]>=1&&retire_token[lane]<=OWNERS;
      for(int t=0;t<OWNERS;t++)if(retire_token[lane]==t+1)begin
        checks[17]&=allocated[t]&&!cancelled[t];checks[18]&=issued[t];
        checks[19]&=!retired[t]&&!edge_retired[t];edge_retired[t]=1;
      end
    end
    checks[20]=!retire[1].valid||retire[0].valid;
    for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
      live_count++;
      checks[21]&=live[e].token>=1&&live[e].token<=OWNERS;
      for(int t=0;t<OWNERS;t++)if(live[e].token==t+1)begin
        checks[21]&=allocated[t]&&!retired[t]&&!cancelled[t];
        checks[22]&=!live_mask[t];live_mask[t]=1;
      end
    end
    for(int t=0;t<OWNERS;t++)if(allocated[t]&&!retired[t]&&!cancelled[t])expected_count++;
    checks[23]=live_count==expected_count;
    checks[24]=sent==OWNERS&&empty&&all_results_empty&&(allocated==(retired|cancelled));
  end

  always_ff @(posedge clk_i)begin
    if(cycle<63)cycle<=cycle+1;
    if(!rst_n)begin
      sent<=0;allocated<=0;issued<=0;retired<=0;cancelled<=0;held<=0;
      saw_hold<=0;saw_pair<=0;saw_reuse<=0;saw_flush<=0;slot_seen<=0;
      for(int p=0;p<FU_COUNT;p++)begin result_q[p]<='0;held_issue[p]<='0;end
      for(int t=0;t<OWNERS;t++)owner_uop[t]<='0;
      for(int e=0;e<ENTRIES;e++)slot_token[e]<=0;
    end else begin
      sent<=sent+3'(allocation[0].valid)+3'(allocation[1].valid);
      allocated<=allocated|edge_allocated;issued<=issued|edge_issued;retired<=retired|edge_retired;
      if(flush)begin cancelled<=cancelled|(allocated&~retired);saw_flush<=1;end
      for(int lane=0;lane<WIDTH;lane++)if(allocation[lane].valid)
        for(int t=0;t<OWNERS;t++)if(allocation[lane].token==t+1)owner_uop[t]<=allocation[lane].uop;
      for(int p=0;p<FU_COUNT;p++)begin
        held[p]<=issue[p].valid&&!issue_ready[p]&&!flush;held_issue[p]<=issue[p];
        if(issue[p].valid&&!issue_ready[p])saw_hold<=1;
        if(flush||(result_q[p].valid&&result_ready[p]))result_q[p]<='0;
        if(issue[p].valid&&issue_ready[p])begin
          result_q[p]<='0;result_q[p].valid<=1;result_q[p].token<=issue[p].token;
          result_q[p].next_pc<=issue[p].uop.pc+4;
        end
      end
      if(issue[0].valid&&issue_ready[0]&&issue[1].valid&&issue_ready[1])saw_pair<=1;
      for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
        if(slot_seen[e]&&slot_token[e]!=live[e].token)saw_reuse<=1;
        slot_seen[e]<=1;slot_token[e]<=live[e].token;
      end
      formal_dispatch_prefix: assert(checks[0]);
      formal_allocation_handshake: assert(checks[1]);
      formal_allocation_range: assert(checks[2]);
      formal_allocation_fresh: assert(checks[3]);
      formal_allocation_unique: assert(checks[4]);
      formal_issue_range: assert(checks[5]);
      formal_issue_owner: assert(checks[6]);
      formal_issue_unique: assert(checks[7]);
      formal_issue_port: assert(checks[8]);
      formal_issue_payload: assert(checks[9]);
      formal_issue_operand: assert(checks[10]);
      formal_issue_cluster: assert(checks[11]);
      formal_issue_held: assert(checks[12]);
      formal_service_capacity: assert(checks[13]);
      formal_result_owner: assert(checks[14]);
      formal_result_payload: assert(checks[15]);
      formal_retire_range: assert(checks[16]);
      formal_retire_owner: assert(checks[17]);
      formal_retire_issued: assert(checks[18]);
      formal_retire_unique: assert(checks[19]);
      formal_retire_prefix: assert(checks[20]);
      formal_live_owner: assert(checks[21]);
      formal_live_unique: assert(checks[22]);
      formal_conservation: assert(checks[23]);
      if(!NEGATIVE&&cycle>=30)begin formal_bounded_drain: assert(checks[24]);end
      cover(allocated[0]&&allocated[1]);
      cover(saw_hold);
      cover(saw_pair);
      cover(saw_reuse);
      cover(FLUSH?saw_flush&&cancelled!=0:retired[0]&&retired[1]);
      cover(cycle>=30&&checks[24]);
    end
  end
endmodule
