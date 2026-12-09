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
  cpu14_qualified_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) impl(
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
