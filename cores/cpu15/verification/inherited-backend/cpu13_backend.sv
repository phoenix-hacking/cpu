// CPU15 inherited backend mapping. Durable acceptance and fixture interface are retained from the CPU14 adapter.
`timescale 1ns/1ps
// CPU13 keeps the CPU11 PRF/ROB ownership model and adds an explicit fused
// execution port. Both original instructions remain separate physical writers
// and retirement records. Speculative result values reside only in the PRFs.
// Recovery replays the surviving ROB prefix over the committed maps and rebuilds
// ownership. No historical free-list snapshot can lose a later-freed register.
module cpu13_backend #(
  parameter int ENTRIES=8,
  parameter int WIDTH=2,
  parameter int INTEGER_REGS=48,
  parameter int FP_REGS=48
)(
  input logic clk_i,rst_ni,
  input logic[WIDTH-1:0] dispatch_valid_i,
  input cpu08_pkg::uop_t dispatch_i[WIDTH],
  output logic[WIDTH-1:0] dispatch_ready_o,
  input logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_i,
  output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT],
  input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o,
  input logic commit_ready_i,flush_i,
  input logic fusion_enable_i,single_step_i,
  output cpu13_fusion_pkg::fusion_request_t fusion_issue_o,
  input logic fusion_issue_ready_i,
  input cpu08_pkg::result_t fusion_result_i[2],
  output logic[1:0] fusion_result_ready_o,
  output cpu13_fusion_pkg::fusion_debug_t fusion_debug_o,
  input logic memory_issue_i,input logic[63:0] memory_token_i,
  input cpu08_pkg::result_t memory_result_i,output logic memory_result_ready_o,
  input logic replay_valid_i,input logic[63:0] replay_token_i,replay_pc_i,
  output cpu11_pkg::live_t live_o[ENTRIES],
  output cpu05_pkg::retire_t retire_o[WIDTH],
  output logic[63:0] retire_token_o[WIDTH],
  output logic redirect_valid_o,
  output logic[63:0] redirect_pc_o,redirect_token_o,output logic redirect_inclusive_o,
  output logic empty_o,
  output logic[63:0] x_o[32],f_o[32],
  output cpu08_pkg::allocation_t allocation_o[WIDTH],
  output cpu08_pkg::backend_debug_t debug_o
);
  int cpu14_profile=0;
  logic[1:0] cpu14_mode;
  logic cpu14_steering;
  assign cpu14_mode=cpu14_profile<2?2'(cpu14_profile):2'd2;
  assign cpu14_steering=cpu14_profile==3;
  initial begin
    void'($value$plusargs("CPU14_PROFILE=%d",cpu14_profile));
    assert(cpu14_profile inside {[0:3]})else $fatal(1,"CPU14_INHERITED_PROFILE_RANGE");
    $display("CPU15_INHERITED_BACKEND_PROFILE profile=%0d width=%0d",cpu14_profile,WIDTH);
  end
  // CPU13's synthetic FU fixture defines producer acceptance as one durable
  // writeback. CPU14 has staged ingress, so retain each exact producer token
  // until durability or recovery and suppress repeated ingress. This adapter
  // does not fabricate operands, results, retirement, or owner-table values.
  localparam int INPUTS=cpu08_pkg::FU_COUNT+3;
  cpu08_pkg::result_t producer[INPUTS],qualified_fu[cpu08_pkg::FU_COUNT],qualified_memory,qualified_fusion[2];
  cpu08_pkg::result_t durable[2];logic[1:0] durable_accept;
  logic[INPUTS-1:0] accepted,pending,acknowledge;
  logic[63:0] pending_token[INPUTS];
  always_comb begin
    for(int p=0;p<cpu08_pkg::FU_COUNT;p++)begin
      producer[p]=result_i[p];qualified_fu[p]=result_i[p];qualified_fu[p].valid=result_i[p].valid&&!pending[p];
    end
    producer[cpu08_pkg::FU_COUNT]=memory_result_i;
    qualified_memory=memory_result_i;qualified_memory.valid=memory_result_i.valid&&!pending[cpu08_pkg::FU_COUNT];
    for(int p=0;p<2;p++)begin
      producer[cpu08_pkg::FU_COUNT+1+p]=fusion_result_i[p];qualified_fusion[p]=fusion_result_i[p];
      qualified_fusion[p].valid=fusion_result_i[p].valid&&!pending[cpu08_pkg::FU_COUNT+1+p];
    end
  end
  for(genvar p=0;p<cpu08_pkg::FU_COUNT;p++)begin: old_fu_acceptance
    assign result_ready_o[p]=acknowledge[p];
  end
  assign memory_result_ready_o=acknowledge[cpu08_pkg::FU_COUNT];
  for(genvar p=0;p<2;p++)begin: old_fusion_acceptance
    assign fusion_result_ready_o[p]=acknowledge[cpu08_pkg::FU_COUNT+1+p];
  end
  always_comb begin
    logic owner_live,killed,matched;
    logic[63:0] token,oldest;
    logic[INPUTS-1:0] candidate;
    int selected;
    acknowledge=0;candidate=0;owner_live=0;killed=0;matched=0;token=0;oldest='1;selected=-1;
    for(int p=0;p<INPUTS;p++)begin
      token=pending[p]?pending_token[p]:producer[p].token;
      owner_live=0;
      for(int i=0;i<ENTRIES;i++)if(live_o[i].valid&&live_o[i].token==token)owner_live=1;
      killed=flush_i||(redirect_valid_o&&(token>redirect_token_o||(redirect_inclusive_o&&token==redirect_token_o)));
      matched=0;
      for(int d=0;d<2;d++)if(durable_accept[d]&&durable[d].token==token)matched=1;
      if(pending[p])candidate[p]=producer[p].valid&&(matched||!owner_live||killed);
      else candidate[p]=producer[p].valid&&accepted[p]&&(!owner_live||killed);
      if(candidate[p]&&matched)selected=p;
    end
    // A cancellation also occupies the original fixture's one broadcast lane.
    // Real durability has priority; otherwise drain oldest cancelled owners.
    if(selected<0)for(int p=0;p<INPUTS;p++)if(candidate[p]&&producer[p].token<oldest)begin
      selected=p;oldest=producer[p].token;
    end
    if(selected>=0)acknowledge[selected]=1;
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin pending<=0;for(int p=0;p<INPUTS;p++)pending_token[p]<=0;end
    else for(int p=0;p<INPUTS;p++)begin
      if(pending[p]&&acknowledge[p])pending[p]<=0;
      if(!pending[p]&&producer[p].valid&&accepted[p]&&!acknowledge[p])begin pending[p]<=1;pending_token[p]<=producer[p].token;end
      if(pending[p])assert(producer[p].valid&&producer[p].token==pending_token[p])else $fatal(1,"CPU14_INHERITED_STAGED_OWNER");
    end
  end
  cpu15_policy_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) impl(
    .runahead_restore_i(1'b0),.runahead_restore_x_i('{default:'0}),.runahead_restore_f_i('{default:'0}),
    .runahead_head_o(),.runahead_head_rd_o(),.runahead_head_length_o(),.runahead_head_issued_o(),
    .value_prediction_enable_i(1'b0),.value_table_flush_i(1'b0),.value_epoch_i('0),.value_domain_i('0),
    .value_prediction_candidate_i('0),.value_prediction_order_valid_i(1'b0),.value_prediction_order_ok_i(1'b0),
    .value_prediction_order_token_i('0),.value_recover_valid_i(1'b0),.value_recover_inclusive_i(1'b0),
    .value_recover_token_i('0),.value_recover_pc_i('0),.value_prediction_query_valid_o(),.value_prediction_store_block_o(),
    .value_prediction_busy_o(),.value_prediction_query_token_o(),.value_prediction_debug_o(),.value_prediction_use_o(),
    .predictive_enable_i(1'b0),.mode_i(cpu14_mode),.steering_i(cpu14_steering),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd1),.remote_port_limit_i(2'd2),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),
    .prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),.durable_result_o(durable),.durable_accept_o(durable_accept),
    .completion_debug_o(),.launch_event_o(),.arrival_event_o(),.cancel_event_o(),.wait_event_o(),
    .write_event_o(),.fabric_debug_o(),.allocation_cluster_o(),.issue_cluster_o(),
    .result_i(qualified_fu),.result_ready_o(accepted[cpu08_pkg::FU_COUNT-1:0]),
    .memory_result_i(qualified_memory),.memory_result_ready_o(accepted[cpu08_pkg::FU_COUNT]),
    .fusion_result_i(qualified_fusion),.fusion_result_ready_o(accepted[INPUTS-1:cpu08_pkg::FU_COUNT+1]),.*);
endmodule
