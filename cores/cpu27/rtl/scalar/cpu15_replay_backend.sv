`timescale 1ns/1ps
// CPU15 actual operand-delivery, validation, recovery and retirement backend.
// Renaming and retirement preserve the centralized reference's physical lifetime
// contract. Execution and memory read only captured delivery-fabric operands.
module cpu15_replay_backend #(
  parameter int ENTRIES=16,
  parameter int WIDTH=6,
  parameter int INTEGER_REGS=48,
  parameter int FP_REGS=48,
  parameter int BANKS=4,WRITE_PORTS=2,
  parameter int VALUE_PREDICTOR_ENTRIES=16,VALUE_PREDICTOR_THRESHOLD=2,
  parameter logic[63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,
  output logic ras_o, input logic [3:0] check_xor_i,
  input logic runahead_restore_i,
  input logic[63:0] runahead_restore_x_i[32],runahead_restore_f_i[32],
  output cpu15_integration_pkg::prediction_head_t runahead_head_o,
  output logic[4:0] runahead_head_rd_o,
  output logic[2:0] runahead_head_length_o,
  output logic runahead_head_issued_o,
  input logic predictive_enable_i,selective_context_ok_i,
  input logic value_prediction_enable_i,value_table_flush_i,
  input logic[63:0] value_epoch_i,
  input logic[15:0] value_domain_i,
  input cpu15_integration_pkg::prediction_candidate_t value_prediction_candidate_i,
  input logic value_prediction_order_valid_i,value_prediction_order_ok_i,
  input logic[63:0] value_prediction_order_token_i,
  input logic value_recover_valid_i,value_recover_inclusive_i,
  input logic[63:0] value_recover_token_i,value_recover_pc_i,
  output logic value_prediction_query_valid_o,value_prediction_store_block_o,value_prediction_busy_o,
  output logic[63:0] value_prediction_query_token_o,
  output cpu15_integration_pkg::value_prediction_debug_t value_prediction_debug_o,
  output cpu15_integration_pkg::value_prediction_use_t value_prediction_use_o[ENTRIES][3],
  output cpu14_qualification_pkg::prediction_event_t prediction_o[ENTRIES][3],prediction_cancel_o[ENTRIES][3],
  output cpu14_qualification_pkg::prediction_debug_t prediction_debug_o,
  input logic[1:0] mode_i,
  input logic steering_i,writeback_enable_i,
  input logic[1:0] read_port_limit_i,write_port_limit_i,remote_port_limit_i,
  input logic[7:0] local_latency_i,remote_latency_i,
  output cpu08_pkg::result_t durable_result_o[WRITE_PORTS],
  output logic[WRITE_PORTS-1:0] durable_accept_o,
  output cpu14_completion_pkg::completion_debug_t completion_debug_o,
  output cpu14_scalable_pkg::route_event_t launch_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t arrival_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t cancel_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_wait_event_t wait_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_write_event_t write_event_o[2],
  output cpu14_scalable_pkg::fabric_debug_t fabric_debug_o,
  output logic[WIDTH-1:0] allocation_cluster_o,
  output logic[cpu08_pkg::FU_COUNT-1:0] issue_cluster_o,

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
  output logic trap_wait_o,from_value_o,
  output logic redirect_valid_o,
  output logic[63:0] redirect_pc_o,redirect_token_o,output logic redirect_inclusive_o,
  output logic empty_o,
  output logic[63:0] x_o[32],f_o[32],
  output cpu08_pkg::allocation_t allocation_o[WIDTH],
  output cpu08_pkg::backend_debug_t debug_o
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu13_fusion_pkg::*;
  import cpu14_scalable_pkg::*;
  import cpu15_integration_pkg::*;
  localparam int RESULT_COUNT=FU_COUNT+3;
  localparam int REGS=INTEGER_REGS>FP_REGS?INTEGER_REGS:FP_REGS;
  result_t completion_offer[WRITE_PORTS];
  logic[WRITE_PORTS-1:0] provisional_accept;
  logic retiring_flush;
  logic value_scope_enable,value_retirement_allow,value_replay_valid;
  logic selective_fire,selective_wait,selective_eligible,repair_value_safe,repair_root_ready,repair_settled,repair_plan;
  logic [2:0] repair_deferral_q;
  logic[63:0] repair_actual;
  logic [ENTRIES-1:0] repair_valid,repair_head,repair_pure,repair_unsafe,repair_mask,repair_retain;
  logic [ENTRIES-1:0][63:0] repair_token;
  logic [ENTRIES-1:0][2:0] repair_used;
  logic [ENTRIES-1:0][2:0][63:0] repair_sources;
  logic[63:0] value_replay_token,value_replay_pc;
  logic effective_replay_valid;
  logic[63:0] effective_replay_token,effective_replay_pc;
  logic[31:0] value_use_count;
  prediction_head_t prediction_head;
  training_observation_t training_observation;
  speculative_value_t value_offer;
  assign value_scope_enable=value_prediction_enable_i&&mode_i==MODE_CENTRAL;
  always_comb begin
    value_use_count=0;
    for(int e=0;e<ENTRIES;e++)for(int o=0;o<3;o++)
      if(value_prediction_use_o[e][o].valid)value_use_count++;
  end

  result_t result_ports[RESULT_COUNT];
  logic[RESULT_COUNT-1:0] result_accept;
  // Payloads and ready feedback have independent combinational dependencies.
  // Keeping them separate also avoids a false cycle in compact loop lowering.
  always_comb begin
    for(int p=0;p<FU_COUNT;p++)result_ports[p]=result_i[p];
    result_ports[FU_COUNT]=memory_result_i;
    for(int p=0;p<2;p++)result_ports[FU_COUNT+1+p]=fusion_result_i[p];
  end
  for(genvar p=0;p<FU_COUNT;p++)begin: result_ready_observation
    assign result_ready_o[p]=result_accept[p];
  end
  assign memory_result_ready_o=result_accept[FU_COUNT];
  for(genvar p=0;p<2;p++)begin: fusion_ready_observation
    assign fusion_result_ready_o[p]=result_accept[FU_COUNT+1+p];
  end
  always_comb begin
    for(int i=0;i<ENTRIES;i++)begin
      live_o[i]='0;live_o[i].valid=queue_q[i].valid;live_o[i].head=(i==int'(head_q))&&queue_q[i].valid;
      live_o[i].issued=queue_q[i].issued;live_o[i].done=queue_q[i].done;
      live_o[i].token=queue_q[i].token;live_o[i].uop=queue_q[i].uop;live_o[i].source_token=queue_q[i].source_token;
      for(int o=0;o<3;o++)begin
        live_o[i].source_ready[o]=!queue_q[i].uop.source_used[o]||delivery_ready[i][o];
        if(queue_q[i].uop.source_used[o])live_o[i].operand[o]=delivery_value[i][o];
      end
    end
  end
  typedef struct packed {
    logic valid,reserved,issued,done;
    logic fused_first,fused_second;
    logic[63:0] token,pair_token;
    uop_t uop;
    logic[2:0][7:0] source_physical;
    logic[2:0][63:0] source_token,source_generation;
    logic[2:0] source_home;
    logic cluster;
    logic destination_valid;
    logic[7:0] destination_physical,stale_physical;
    result_t metadata;
  } entry_t;
  entry_t queue_q[ENTRIES],queue_d[ENTRIES];
  logic[63:0] integer_data_q[INTEGER_REGS];
  logic[63:0] fp_data_q[FP_REGS];
  logic[63:0] integer_owner_q[INTEGER_REGS],integer_owner_d[INTEGER_REGS];
  logic[63:0] fp_owner_q[FP_REGS],fp_owner_d[FP_REGS];
  logic[INTEGER_REGS-1:0] integer_busy_q,integer_busy_d,integer_free_q,integer_free_d;
  logic[FP_REGS-1:0] fp_busy_q,fp_busy_d,fp_free_q,fp_free_d;
  logic[7:0] integer_map_q[32],integer_map_d[32],integer_commit_q[32],integer_commit_d[32];
  logic[7:0] fp_map_q[32],fp_map_d[32],fp_commit_q[32],fp_commit_d[32];
  logic integer_home_q[INTEGER_REGS],integer_home_d[INTEGER_REGS];
  logic fp_home_q[FP_REGS],fp_home_d[FP_REGS];
  issue_t request_q[FU_COUNT],request_d[FU_COUNT];
  fusion_request_t fusion_request_q,fusion_request_d;
  fusion_debug_t fusion_counters_q,fusion_counters_d;
  int unsigned head_q,head_d,tail_q,tail_d,count_q,count_d;
  logic[63:0] token_q,token_d,order_q,order_d;
  backend_debug_t counters_q,counters_d;
  logic placement_configuration_seen_q;
  logic[2:0] placement_configuration_q;

  scalable_owner_t delivery_owner[2][REGS];
  scalable_consumer_t delivery_consumer[ENTRIES];
  scalable_write_t delivery_write[2];
  logic[2:0] delivery_ready[ENTRIES];
  logic[2:0][63:0] delivery_value[ENTRIES];
  logic[63:0] delivery_snapshot[2][REGS];
  always_comb begin : fabric_ownership
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)delivery_owner[n][p]='0;
    for(int p=0;p<INTEGER_REGS;p++)begin
      delivery_owner[0][p].valid=!integer_free_q[p];delivery_owner[0][p].busy=integer_busy_q[p];
      delivery_owner[0][p].token=integer_owner_q[p];delivery_owner[0][p].cluster=integer_home_q[p];
    end
    for(int p=0;p<FP_REGS;p++)begin
      delivery_owner[1][p].valid=!fp_free_q[p];delivery_owner[1][p].busy=fp_busy_q[p];
      delivery_owner[1][p].token=fp_owner_q[p];delivery_owner[1][p].cluster=fp_home_q[p];
    end
    for(int i=0;i<ENTRIES;i++)begin
      delivery_consumer[i]='0;delivery_consumer[i].valid=queue_q[i].valid;
      delivery_consumer[i].token=queue_q[i].token;delivery_consumer[i].cluster=queue_q[i].cluster;
      for(int o=0;o<3;o++)begin
        delivery_consumer[i].source[o].used=queue_q[i].uop.source_used[o]&&!queue_q[i].fused_first&&!queue_q[i].fused_second;
        delivery_consumer[i].source[o].fp=queue_q[i].uop.source_fp[o];
        delivery_consumer[i].source[o].physical=queue_q[i].source_physical[o];
        delivery_consumer[i].source[o].generation=queue_q[i].source_generation[o];
        delivery_consumer[i].source[o].home=queue_q[i].source_home[o];
      end
    end
  end
  for(genvar p=0;p<INTEGER_REGS;p++)begin: integer_observation
    assign integer_data_q[p]=delivery_snapshot[0][p];
  end
  for(genvar p=0;p<FP_REGS;p++)begin: fp_observation
    assign fp_data_q[p]=delivery_snapshot[1][p];
  end
  always_comb begin : durable_write_ownership
    for(int p=0;p<2;p++)begin
      delivery_write[p]='0;
      for(int i=0;i<ENTRIES;i++)if(durable_accept_o[p]&&queue_q[i].valid&&
        queue_q[i].token==durable_result_o[p].token&&queue_q[i].destination_valid&&!durable_result_o[p].fault)begin
        delivery_write[p].valid=1;delivery_write[p].fp=queue_q[i].uop.destination_fp;
        delivery_write[p].physical=queue_q[i].destination_physical;delivery_write[p].token=queue_q[i].token;
        delivery_write[p].cluster=queue_q[i].cluster;delivery_write[p].value=durable_result_o[p].value;
      end
    end
    for(int p=0;p<FU_COUNT;p++)issue_cluster_o[p]=mode_i==2&&(p==FU_ALU1||p==FU_FP);
  end
  logic restore_mask[2][REGS];
  logic[63:0] restore_value[2][REGS];
  always_comb begin
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)begin
      restore_mask[n][p]=0;restore_value[n][p]=0;
    end
    for(int a=0;a<32;a++)begin
      restore_mask[0][int'(integer_commit_q[a])]=1;
      restore_mask[1][int'(fp_commit_q[a])]=1;
      restore_value[0][int'(integer_commit_q[a])]=a==0?64'b0:runahead_restore_x_i[a];
      restore_value[1][int'(fp_commit_q[a])]=runahead_restore_f_i[a];
    end
    runahead_head_o=prediction_head;
    runahead_head_issued_o=count_q!=0&&queue_q[head_q].issued;
    runahead_head_length_o=count_q!=0?queue_q[head_q].uop.length:3'b0;
    runahead_head_rd_o=count_q!=0?queue_q[head_q].uop.destination:5'b0;
  end
  cpu15_policy_repair_operand_fabric #(.ENTRIES(ENTRIES),.REGS(REGS),.BANKS(BANKS)) delivery(
    .replica_bad_o(replica_bad),
    .clk_i,.rst_ni,.restore_i(runahead_restore_i),.restore_mask_i(restore_mask),.restore_value_i(restore_value),
    .predictive_enable_i,.producer_i(issue_o),.producer_accept_i(issue_ready_i),.producer_result_i(result_i),
    .prediction_o,.prediction_cancel_o,.prediction_debug_o,
    .value_offer_i(value_offer),.value_use_o(value_prediction_use_o),
    .mode_i,.read_port_limit_i,.remote_port_limit_i,.local_latency_i,.remote_latency_i,
    .owner_i(delivery_owner),.consumer_i(delivery_consumer),.write_i(delivery_write),.flush_i,
    .recover_i(redirect_valid_o),.recover_inclusive_i(redirect_inclusive_o),.recover_token_i(redirect_token_o),
    .refetch_i((repair_mask&~repair_head)&{ENTRIES{selective_fire}}),
    .source_ready_o(delivery_ready),.source_value_o(delivery_value),.snapshot_o(delivery_snapshot),
    .launch_event_o,.arrival_event_o,.cancel_event_o,.wait_event_o,.write_event_o,.debug_o(fabric_debug_o));

  // Compare registered values with checks computed at the preceding
  // write edge. The sticky stop outlives any speculative squash.
  function automatic logic rob_check(input entry_t e);
    return ^{e.valid,e.done,e.token,e.uop.destination,e.destination_valid,
             e.destination_physical,e.stale_physical,e.source_physical,e.metadata};
  endfunction
  logic [ENTRIES-1:0] rob_par;
  logic [31:0] map_par;
  logic control_par,replica_bad,stopped;
  logic [3:0] bad;
  always_comb begin
    bad=check_xor_i;
    for(int i=0;i<ENTRIES;i++)
      bad[0]|=rob_check(queue_q[i])!=rob_par[i];
    for(int a=0;a<32;a++)
      bad[1]|=(^{integer_map_q[a],integer_commit_q[a],fp_map_q[a],fp_commit_q[a]})!=map_par[a];
    bad[2]|=replica_bad;
    bad[3]|=(^{head_q,tail_q,count_q,token_q,order_q})!=control_par;
  end
  assign ras_o=rst_ni && (stopped || |bad);
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      rob_par<='0;map_par<='0;control_par<=1;stopped<=0;
    end else begin
      stopped<=ras_o;
      for(int i=0;i<ENTRIES;i++) rob_par[i]<=rob_check(queue_d[i]);
      for(int a=0;a<32;a++)
        map_par[a]<=^{integer_map_d[a],integer_commit_d[a],fp_map_d[a],fp_commit_d[a]};
      control_par<=^{head_d,tail_d,count_d,token_d,order_d};
    end
  end

  function automatic int next_slot(input int slot);
    return slot==ENTRIES-1?0:slot+1;
  endfunction
  function automatic int age_slot(input int head,input int distance);
    return (head+distance)%ENTRIES;
  endfunction
  function automatic logic compatible(input op_kind_t kind,input int port_id);
    case(port_id)
      FU_ALU0,FU_ALU1:return kind==OP_ALU||kind==OP_CONTROL;
      FU_MDU:return kind==OP_MDU;
      FU_FP:return kind==OP_FP;
      default:return kind==OP_SERIAL;
    endcase
  endfunction

  function automatic logic eligible_training(input entry_t entry);
    logic unused_entry_fields;
    unused_entry_fields=^entry;
    return entry.valid&&entry.destination_valid&&!entry.uop.destination_fp&&entry.uop.destination!=0&&
      entry.uop.insn[6:0]==7'h03&&entry.uop.insn[14:12]==3&&!entry.metadata.fault&&
      entry.metadata.mem_valid&&!entry.metadata.mem_write&&entry.metadata.mem_mask==8'hff&&
      entry.metadata.mem_addr[2:0]==0&&
      (entry.metadata.mem_addr&64'hffff_ffff_8000_0000)==64'h8000_0000;
  endfunction
  always_comb begin
    prediction_head='0;
    if(count_q!=0&&queue_q[head_q].valid)begin
      prediction_head.valid=1;prediction_head.done=queue_q[head_q].done;
      prediction_head.pc=queue_q[head_q].uop.pc;
      prediction_head.eligible=queue_q[head_q].destination_valid&&!queue_q[head_q].uop.destination_fp&&
        queue_q[head_q].uop.destination!=0&&queue_q[head_q].uop.insn[6:0]==7'h03&&
        queue_q[head_q].uop.insn[14:12]==3&&!queue_q[head_q].uop.fault;
      prediction_head.owner.epoch=value_epoch_i;prediction_head.owner.hart=HART_ID;
      prediction_head.owner.domain=value_domain_i;prediction_head.owner.token=queue_q[head_q].token;
      prediction_head.owner.physical=queue_q[head_q].destination_physical;
      if(prediction_head.eligible)
        prediction_head.owner.generation=integer_owner_q[int'(queue_q[head_q].destination_physical)];
    end
  end
  cpu15_replay_control #(.HART_ID(HART_ID),.WIDTH(WIDTH),.PREDICTOR_ENTRIES(VALUE_PREDICTOR_ENTRIES),
    .PREDICTOR_THRESHOLD(VALUE_PREDICTOR_THRESHOLD)) value_prediction(
    .clk_i,.rst_ni,.enable_i(value_scope_enable),.table_flush_i(value_table_flush_i),.domain_i(value_domain_i),
    .head_i(prediction_head),.memory_candidate_i(value_prediction_candidate_i),
    .memory_result_i,.memory_result_accepted_i(memory_result_i.valid&&memory_result_ready_o),
    .order_valid_i(value_prediction_order_valid_i),.order_ok_i(value_prediction_order_ok_i),
    .order_token_i(value_prediction_order_token_i),
    .recover_valid_i(value_recover_valid_i),.recover_inclusive_i(value_recover_inclusive_i),
    .repair_ack_i(selective_fire),.repair_value_safe_o(repair_value_safe),.repair_actual_o(repair_actual),
    .recover_token_i(value_recover_token_i),.recover_pc_i(value_recover_pc_i),
    .retire_i(retire_o),.retire_token_i(retire_token_o),.training_i(training_observation),
    .use_count_i(value_use_count),.value_offer_o(value_offer),
    .query_valid_o(value_prediction_query_valid_o),.query_token_o(value_prediction_query_token_o),
    .retirement_allow_o(value_retirement_allow),.store_block_o(value_prediction_store_block_o),
    .busy_o(value_prediction_busy_o),.replay_valid_o(value_replay_valid),
    .replay_token_o(value_replay_token),.replay_pc_o(value_replay_pc),.debug_o(value_prediction_debug_o));

  assign trap_wait_o=count_q!=0 && queue_q[head_q].done && queue_q[head_q].metadata.fault;
  int retire_plan;
  always_comb begin : retirement_outputs
    int slot;
    logic prefix,blocked,unused_slot;
    result_t r;
    retire_plan=0;slot=0;prefix=0;blocked=ras_o||flush_i||!value_retirement_allow;r='0;training_observation='0;
    for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&queue_q[i].token==effective_replay_token&&effective_replay_valid)blocked=1;
    if(!blocked&&commit_ready_i&&count_q!=0&&queue_q[head_q].done)begin
      retire_plan=1;prefix=!single_step_i&&queue_q[head_q].uop.kind!=OP_SERIAL&&!queue_q[head_q].metadata.fault&&!queue_q[head_q].metadata.serial_flush&&
        !(value_scope_enable&&eligible_training(queue_q[head_q]));
      for(int lane=1;lane<WIDTH;lane++)begin
        slot=age_slot(head_q,lane);
        if(prefix&&lane<int'(count_q)&&queue_q[slot].done&&queue_q[slot].uop.kind!=OP_SERIAL&&
          !queue_q[slot].metadata.fault&&!queue_q[slot].metadata.serial_flush)begin
          retire_plan++;
          // One predictor training port: stop the prefix after its first
          // eligible LD instead of dropping another committed observation.
          if(value_scope_enable&&eligible_training(queue_q[slot]))prefix=0;
        end else prefix=0;
      end
    end
    unused_slot=^slot;
    for(int lane=0;lane<WIDTH;lane++)begin
      retire_o[lane]='0;retire_token_o[lane]=0;
      if(lane<retire_plan)begin
        slot=age_slot(head_q,lane);r=queue_q[slot].metadata;r.value=0;
        if(queue_q[slot].destination_valid)r.value=queue_q[slot].uop.destination_fp?
          fp_data_q[int'(queue_q[slot].destination_physical)]:integer_data_q[int'(queue_q[slot].destination_physical)];
        retire_o[lane]=retirement(queue_q[slot].uop,r,order_q+64'(lane));retire_token_o[lane]=queue_q[slot].token;
        if(eligible_training(queue_q[slot])&&!training_observation.valid)begin
          training_observation.valid=1;training_observation.token=queue_q[slot].token;
          training_observation.pc=queue_q[slot].uop.pc;training_observation.value=r.value;
        end
      end
    end
  end
  // Bank ownership is evaluated from registered state, before recovery filtering.
  // The accepted oldest control result can therefore request recovery without a
  // combinational loop through its own result-valid signal.
  always_comb begin : completion_selection
    int selected,entry_index,grants;
    logic[WRITE_PORTS-1:0] visited;
    logic used_bank[2][2][BANKS];
    logic[63:0] oldest;
    selected=-1;entry_index=-1;grants=0;visited=0;oldest='1;
    provisional_accept=0;
    for(int c=0;c<2;c++)for(int n=0;n<2;n++)for(int b=0;b<BANKS;b++)used_bank[c][n][b]=0;
    retiring_flush=retire_plan!=0&&(queue_q[head_q].metadata.fault||queue_q[head_q].metadata.serial_flush);
    for(int visit=0;visit<WRITE_PORTS;visit++)begin
      selected=-1;oldest='1;
      for(int p=0;p<WRITE_PORTS;p++)if(!visited[p]&&completion_offer[p].valid&&completion_offer[p].token<oldest)begin
        selected=p;oldest=completion_offer[p].token;
      end
      if(selected>=0)begin
        visited[selected]=1;entry_index=-1;
        for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&queue_q[i].issued&&!queue_q[i].done&&
          queue_q[i].token==completion_offer[selected].token)entry_index=i;
        if(entry_index>=0&&writeback_enable_i&&!flush_i&&!retiring_flush&&grants<int'(write_port_limit_i))begin
          if(!queue_q[entry_index].destination_valid||completion_offer[selected].fault||mode_i==0||
            !used_bank[int'(queue_q[entry_index].cluster)][int'(queue_q[entry_index].uop.destination_fp)]
                      [int'(queue_q[entry_index].destination_physical)%BANKS])begin
            provisional_accept[selected]=1;grants++;
            if(queue_q[entry_index].destination_valid&&!completion_offer[selected].fault)
              used_bank[int'(queue_q[entry_index].cluster)][int'(queue_q[entry_index].uop.destination_fp)]
                       [int'(queue_q[entry_index].destination_physical)%BANKS]=1;
          end
        end
      end
    end
  end
  always_comb begin : selective_inputs
    repair_settled=1;
    for(int i=0;i<ENTRIES;i++)begin
      repair_valid[i]=queue_q[i].valid;
      repair_head[i]=queue_q[i].valid&&i==int'(head_q);
      repair_token[i]=queue_q[i].token;
      repair_used[i]=queue_q[i].uop.source_used;
      repair_sources[i]=queue_q[i].source_token;
      repair_pure[i]=(queue_q[i].uop.kind==OP_ALU||queue_q[i].uop.kind==OP_MDU)&&
        !queue_q[i].uop.serializing&&!queue_q[i].uop.destination_fp&&!queue_q[i].uop.fp_dirty&&
        !(|(queue_q[i].uop.source_fp&queue_q[i].uop.source_used));
      repair_unsafe[i]=queue_q[i].uop.fault||queue_q[i].uop.interrupt_taken||
        queue_q[i].metadata.fault||queue_q[i].metadata.interrupt_taken||
        queue_q[i].metadata.serial_flush||queue_q[i].fused_first||queue_q[i].fused_second;
      if(queue_q[i].valid&&i!=int'(head_q)&&(!queue_q[i].issued||!queue_q[i].done))
        repair_settled=0;
    end
    for(int p=0;p<FU_COUNT;p++)if(request_q[p].valid)repair_settled=0;
    if(fusion_request_q.valid)repair_settled=0;
    for(int p=0;p<RESULT_COUNT;p++)if(result_ports[p].valid)repair_settled=0;
    repair_root_ready=queue_q[head_q].valid&&queue_q[head_q].done&&queue_q[head_q].metadata.mem_valid&&
      !queue_q[head_q].metadata.mem_write&&!queue_q[head_q].metadata.fault&&
      integer_data_q[int'(queue_q[head_q].destination_physical)]==repair_actual;
    for(int p=0;p<WRITE_PORTS;p++)if(completion_offer[p].valid)begin
      if(completion_offer[p].token!=value_replay_token)repair_settled=0;
      else if(provisional_accept[p]&&!completion_offer[p].fault&&completion_offer[p].mem_valid&&
          !completion_offer[p].mem_write&&completion_offer[p].value==repair_actual)
        repair_root_ready=1;
    end
  end
  cpu15_policy_repair_plan #(.N(ENTRIES)) bounded_plan(
    .replay_i(value_replay_valid),.root_value_mismatch_only_i(repair_value_safe),
    .quiescent_i(repair_settled),.competing_redirect_i(replay_valid_i||retiring_flush||flush_i),
    .root_token_i(value_replay_token),.valid_i(repair_valid),.head_i(repair_head),
    .pure_integer_i(repair_pure),.unsafe_i(repair_unsafe),.token_i(repair_token),
    .source_used_i(repair_used),.source_token_i(repair_sources),.selective_o(repair_plan),
    .replay_mask_o(repair_mask),.retain_mask_o(repair_retain));
  assign selective_eligible=repair_plan&&selective_context_ok_i&&mode_i==MODE_CENTRAL&&
    !predictive_enable_i&&!fusion_enable_i&&!value_table_flush_i&&!runahead_restore_i&&
    current_repair_eligible();
  assign selective_fire=selective_eligible&&repair_root_ready;
  assign selective_wait=selective_eligible&&!repair_root_ready&&repair_deferral_q<3'd4;
  always_ff @(posedge clk_i)
    if(!rst_ni||!selective_wait)repair_deferral_q<=0;
    else repair_deferral_q<=repair_deferral_q+1'b1;
  function automatic logic current_repair_eligible();
    return count_q!=0&&prediction_head.eligible&&queue_q[head_q].token==value_replay_token&&
      (|repair_retain)&&(|(repair_mask&~repair_head));
  endfunction
  cpu17_redirect #(.ENTRIES(ENTRIES),.PORTS(WRITE_PORTS)) recovery(
    .flush_i,.retire_flush_i(retiring_flush),.retire_pc_i(queue_q[head_q].metadata.next_pc),
    .load_i(replay_valid_i),.load_token_i(replay_token_i),.load_pc_i(replay_pc_i),
    .value_i(value_replay_valid),.value_token_i(value_replay_token),.value_pc_i(value_replay_pc),
    .query_i(value_prediction_query_valid_o),.query_token_i(value_prediction_query_token_o),
    .repair_i(selective_fire||selective_wait),.live_i(live_o),.offer_i(completion_offer),
    .provisional_i(provisional_accept),.replay_o(effective_replay_valid),.from_value_o,
    .replay_token_o(effective_replay_token),.replay_pc_o(effective_replay_pc),
    .redirect_o(redirect_valid_o),.inclusive_o(redirect_inclusive_o),.token_o(redirect_token_o),
    .pc_o(redirect_pc_o),.durable_o(durable_accept_o));
  assign durable_result_o=completion_offer;
  cpu14_completion_buffer #(.INPUTS(RESULT_COUNT),.OUTPUTS(WRITE_PORTS),.ENTRIES(ENTRIES)) completions(
    .clk_i,.rst_ni,.result_i(result_ports),.ready_o(result_accept),.live_i(live_o),
    .flush_i,.recover_i(redirect_valid_o),.recover_inclusive_i(redirect_inclusive_o),.recover_token_i(redirect_token_o),
    .offer_o(completion_offer),.accept_i(durable_accept_o),.debug_o(completion_debug_o));
  // Held request payloads are registered state. Keep their combinational
  // dependencies separate from recovery-qualified validity and rename logic.
  // This also makes the service CSR-address path explicitly independent of
  // the current dispatch offer.
  logic[FU_COUNT-1:0] issue_offer_valid;
  // The held owner's validity has no dependency on the destination's current
  // ready. In particular a serial CSR request must not acquire a false path
  // back through service-ready and the large rename/issue transition process.
  always_comb begin : held_validity
    issue_offer_valid='0;
    for(int p=0;p<FU_COUNT;p++)for(int e=0;e<ENTRIES;e++)
      if(request_q[p].valid&&queue_q[e].valid&&request_q[p].token==queue_q[e].token&&
         !flush_i&&!(redirect_valid_o&&(queue_q[e].token>redirect_token_o||
           (redirect_inclusive_o&&queue_q[e].token==redirect_token_o))))issue_offer_valid[p]=1;
  end
  for(genvar p=0;p<FU_COUNT;p++)begin : held_payload
    assign issue_o[p].valid=issue_offer_valid[p];
    assign issue_o[p].token=request_q[p].token;
    assign issue_o[p].uop=request_q[p].uop;
    assign issue_o[p].operand=request_q[p].operand;
    assign issue_o[p].source_token=request_q[p].source_token;
  end
  // The backing queue retains full operands and recovery state. Limit
  // scalar select to four positions, recomputed after every readiness
  // change. Fused pairs and ordinary memory have dedicated issue paths.
  logic [ENTRIES-1:0] waiting27,ready27,active27;
  always_comb begin
    for(int i=0;i<ENTRIES;i++) begin
      waiting27[i]=queue_q[i].valid && !queue_q[i].issued && !queue_q[i].done &&
        !queue_q[i].reserved && !queue_q[i].fused_first && !queue_q[i].fused_second &&
        !ordinary_memory(queue_q[i].uop);
      ready27[i]=&(delivery_ready[i] | ~queue_q[i].uop.source_used);
    end
  end
  cpu27_promote #(.N(ENTRIES)) promote(
    .head_i(head_q),.limit_i(4),.prefer_ready_i(1'b1),
    .waiting_i(waiting27),.ready_i(ready27),.active_o(active27));

  always_comb begin : transition
    logic internal_redirect,internal_inclusive;logic[63:0] internal_pc,internal_token;
    logic unused_recovery_plan;
    int result_slot,valid_results,retire_number,removed,selected,physical;
    int idx,free_x,free_f,first_alu,port_id;
    int pair_first,pair_second,partner,cluster_load[2];
    int allocation_slot[WIDTH];
    logic recover,retire_flush,ready_sources,destination_needed,can_accept,replay_live,recovery_inclusive;
    logic[63:0] branch_token;
    entry_t fresh;
    head_d=head_q;tail_d=tail_q;count_d=count_q;
    token_d=token_q;order_d=order_q;counters_d=counters_q;
    fusion_request_d=fusion_request_q;fusion_issue_o=fusion_request_q;
    fusion_counters_d=fusion_counters_q;fusion_debug_o=fusion_counters_q;
    integer_busy_d=integer_busy_q;fp_busy_d=fp_busy_q;
    integer_free_d=integer_free_q;fp_free_d=fp_free_q;
    for(int i=0;i<ENTRIES;i++)queue_d[i]=queue_q[i];
    for(int i=0;i<INTEGER_REGS;i++)begin integer_owner_d[i]=integer_owner_q[i];integer_home_d[i]=integer_home_q[i];end
    for(int i=0;i<FP_REGS;i++)begin fp_owner_d[i]=fp_owner_q[i];fp_home_d[i]=fp_home_q[i];end
    for(int i=0;i<32;i++)begin
      integer_map_d[i]=integer_map_q[i];integer_commit_d[i]=integer_commit_q[i];
      fp_map_d[i]=fp_map_q[i];fp_commit_d[i]=fp_commit_q[i];
      x_o[i]=integer_data_q[int'(integer_commit_q[i])];f_o[i]=fp_data_q[int'(fp_commit_q[i])];
    end
    x_o[0]=0;
    for(int p=0;p<FU_COUNT;p++)request_d[p]=request_q[p];
    for(int lane=0;lane<WIDTH;lane++)begin allocation_o[lane]='0;allocation_slot[lane]=-1;end
    dispatch_ready_o=0;allocation_cluster_o=0;
    internal_redirect=0;internal_pc=0;internal_token=0;internal_inclusive=0;empty_o=count_q==0;
    replay_live=0;for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&queue_q[i].token==effective_replay_token)replay_live=effective_replay_valid;
    recover=flush_i||redirect_valid_o;recovery_inclusive=redirect_inclusive_o;retire_flush=0;branch_token=redirect_token_o;removed=0;retire_number=retire_plan;
    if(replay_live)begin internal_redirect=1;internal_pc=effective_replay_pc;end

    result_slot=-1;valid_results=0;selected=-1;physical=-1;
    idx=0;free_x=0;free_f=0;first_alu=HART_ID[0] ? FU_ALU1 : FU_ALU0;port_id=0;
    pair_first=-1;pair_second=-1;partner=-1;
    ready_sources=0;destination_needed=0;can_accept=0;
    fresh='0;cluster_load[0]=0;cluster_load[1]=0;
    counters_d.cycles=counters_q.cycles+1;
    if(count_q!=0&&!queue_q[head_q].done)counters_d.head_waits=counters_q.head_waits+1;

    // Retirement reads only previously completed state. A result accepted on
    // this edge becomes a candidate on the following edge.
    if(retire_plan!=0)begin
      for(int lane=0;lane<WIDTH;lane++)if(lane<retire_number)begin
        idx=age_slot(head_q,lane);
        if(!queue_q[idx].metadata.fault&&queue_q[idx].destination_valid)begin
          if(queue_q[idx].uop.destination_fp)fp_commit_d[queue_q[idx].uop.destination]=queue_q[idx].destination_physical;
          else integer_commit_d[queue_q[idx].uop.destination]=queue_q[idx].destination_physical;
        end
        if(queue_q[idx].metadata.fault||queue_q[idx].metadata.serial_flush)begin
          retire_flush=1;recover=1;internal_redirect=1;internal_pc=queue_q[idx].metadata.next_pc;
        end
        queue_d[idx].valid=0;
      end
      for(int lane=0;lane<WIDTH;lane++)if(lane<retire_number)head_d=next_slot(head_d);
      count_d=count_q-retire_number;order_d=order_q+64'(retire_number);
      counters_d.retired=counters_q.retired+64'(retire_number);
    end

    // Only durable accepted outputs complete owners and clear busy state.
    // The values themselves are written atomically into every home-bank replica
    // by the delivery fabric on this same edge; the ROB stores metadata only.
    valid_results=0;
    for(int p=0;p<RESULT_COUNT;p++)if(result_ports[p].valid)valid_results++;
    if(valid_results>int'(write_port_limit_i))counters_d.result_conflicts++;
    counters_d.stale_results=completion_debug_o.discarded;
    for(int p=0;p<WRITE_PORTS;p++)if(durable_accept_o[p])begin
      result_slot=-1;
      for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid&&queue_d[i].issued&&!queue_d[i].done&&
        queue_d[i].token==completion_offer[p].token)result_slot=i;
      if(result_slot>=0)begin
        if(queue_d[result_slot].fused_first||queue_d[result_slot].fused_second)fusion_counters_d.completed_members++;
        queue_d[result_slot].done=1;queue_d[result_slot].metadata=completion_offer[p];
        queue_d[result_slot].metadata.value=0;
        if(queue_d[result_slot].destination_valid&&!completion_offer[p].fault)begin
          physical=int'(queue_d[result_slot].destination_physical);
          if(queue_d[result_slot].uop.destination_fp)fp_busy_d[physical]=0;
          else integer_busy_d[physical]=0;
        end
        counters_d.completed++;
        if(result_slot!=int'(head_d))counters_d.out_of_order_completions++;
      end
    end
    if(selective_fire)begin
      for(int i=0;i<ENTRIES;i++)if(repair_mask[i]&&!repair_head[i])begin
        queue_d[i].issued=0;queue_d[i].reserved=0;queue_d[i].done=0;queue_d[i].metadata='0;
        if(queue_d[i].destination_valid)
          integer_busy_d[int'(queue_d[i].destination_physical)]=1;
      end
    end
    if(recover&&!flush_i&&!retire_flush)begin
      removed=0;
      for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid&&
        (queue_d[i].token>branch_token||(recovery_inclusive&&queue_d[i].token==branch_token)))begin
        queue_d[i].valid=0;removed++;
      end
      count_d=count_d-removed;tail_d=age_slot(head_d,count_d);
    end
    if(flush_i||retire_flush)begin
      for(int i=0;i<ENTRIES;i++)queue_d[i].valid=0;
      count_d=0;tail_d=head_d;
    end
    // This inherited fusion counter denotes stale producer ingress. Buffered
    // cancellations are counted separately by completion_debug.discarded.
    for(int p=FU_COUNT+1;p<RESULT_COUNT;p++)if(result_ports[p].valid&&result_accept[p])begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid&&queue_d[i].issued&&!queue_d[i].done&&
        queue_d[i].token==result_ports[p].token)selected=i;
      if(selected<0)fusion_counters_d.stale_members++;
    end
    if(recover)counters_d.recoveries=counters_q.recoveries+1;
    if(internal_redirect)begin internal_token=retire_flush?0:branch_token;internal_inclusive=retire_flush||recovery_inclusive;end

    // Existing stalled requests keep their payload. A squashed owner is the
    // sole reason (apart from joint reset) for withdrawing a blocked request.
    for(int p=0;p<FU_COUNT;p++)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)
        if(queue_d[i].valid&&queue_d[i].token==request_q[p].token)selected=i;
      if(request_q[p].valid)begin
        if(selected<0)begin request_d[p].valid=0;end
        else if(issue_ready_i[p])begin
          queue_d[selected].issued=1;request_d[p].valid=0;
          counters_d.issued=counters_d.issued+1;
        end
      end
    end

    // A fused request is owned by both ROB records. Recovery can remove the
    // second record while preserving the first; an unaccepted pair then
    // dissolves and its surviving instruction returns to ordinary scheduling.
    pair_first=-1;pair_second=-1;
    for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid)begin
      if(queue_d[i].token==fusion_request_q.first_token)pair_first=i;
      if(queue_d[i].token==fusion_request_q.second_token)pair_second=i;
    end
    if(fusion_request_q.valid)begin
      if(pair_first<0||pair_second<0)begin
        fusion_issue_o.valid=0;fusion_request_d.valid=0;
      end else if(fusion_issue_ready_i)begin
        queue_d[pair_first].issued=1;queue_d[pair_second].issued=1;
        fusion_request_d.valid=0;
        counters_d.issued=counters_d.issued+2;
        fusion_counters_d.issued_pairs=fusion_counters_d.issued_pairs+1;
      end
    end
    for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid&&!queue_d[i].issued&&
        (queue_d[i].fused_first||queue_d[i].fused_second))begin
      partner=-1;
      for(int j=0;j<ENTRIES;j++)if(queue_d[j].valid&&queue_d[j].token==queue_d[i].pair_token)partner=j;
      if(partner<0)begin
        if(queue_d[i].fused_first)fusion_counters_d.dissolved_pairs=fusion_counters_d.dissolved_pairs+1;
        queue_d[i].fused_first=0;queue_d[i].fused_second=0;queue_d[i].pair_token=0;queue_d[i].reserved=0;
      end
    end

    // Reconstruct current names from committed names and surviving age order.
    // An old physical value remains owned even after a newer speculative map
    // supersedes it: its writer or a committed mapping still protects it.
    integer_free_d='1;fp_free_d='1;
    for(int a=0;a<32;a++)begin
      integer_map_d[a]=integer_commit_d[a];fp_map_d[a]=fp_commit_d[a];
      integer_free_d[int'(integer_commit_d[a])]=0;fp_free_d[int'(fp_commit_d[a])]=0;
    end
    integer_free_d[0]=0;
    for(int age=0;age<ENTRIES;age++)if(age<int'(count_d))begin
      idx=age_slot(head_d,age);
      if(queue_d[idx].valid&&queue_d[idx].destination_valid)begin
        if(queue_d[idx].uop.destination_fp)begin
          fp_map_d[queue_d[idx].uop.destination]=queue_d[idx].destination_physical;
          fp_free_d[int'(queue_d[idx].destination_physical)]=0;
        end else begin
          integer_map_d[queue_d[idx].uop.destination]=queue_d[idx].destination_physical;
          integer_free_d[int'(queue_d[idx].destination_physical)]=0;
        end
      end
    end
    for(int p=0;p<INTEGER_REGS;p++)if(integer_free_d[p])begin
      integer_busy_d[p]=0;integer_owner_d[p]=0;integer_home_d[p]=0;
      if(!integer_free_q[p])counters_d.reclaimed=counters_d.reclaimed+1;
    end
    for(int p=0;p<FP_REGS;p++)if(fp_free_d[p])begin
      fp_busy_d[p]=0;fp_owner_d[p]=0;fp_home_d[p]=0;
      if(!fp_free_q[p])counters_d.reclaimed=counters_d.reclaimed+1;
    end

    // Capture ready operands into registered unit requests. Readiness is based
    // on captured PRF or validated predicted-result routes. Busy clear remains durable-only.
    if(!recover&&!selective_fire&&!selective_wait)begin
      // Select one complete unissued pair in age order. Its second source is
      // the immediate LUI producer inside this same execution operation, so
      // it does not wait for a separate first-member PRF writeback.
      if(!fusion_request_d.valid)begin
        pair_first=-1;pair_second=-1;
        for(int age=0;age<ENTRIES;age++)if(age<int'(count_d))begin
          idx=age_slot(head_d,age);
          if(queue_d[idx].valid&&queue_d[idx].fused_first&&!queue_d[idx].reserved&&
             !queue_d[idx].issued&&!queue_d[idx].done&&pair_first<0)begin
            partner=-1;
            for(int j=0;j<ENTRIES;j++)if(queue_d[j].valid&&queue_d[j].fused_second&&
              queue_d[j].token==queue_d[idx].pair_token&&queue_d[j].pair_token==queue_d[idx].token&&
              !queue_d[j].reserved&&!queue_d[j].issued&&!queue_d[j].done)partner=j;
            if(partner>=0)begin pair_first=idx;pair_second=partner;end
          end
        end
        if(pair_first>=0)begin
          fusion_request_d='0;fusion_request_d.valid=1;
          fusion_request_d.first_token=queue_d[pair_first].token;
          fusion_request_d.second_token=queue_d[pair_second].token;
          fusion_request_d.first_uop=queue_d[pair_first].uop;
          fusion_request_d.second_uop=queue_d[pair_second].uop;
          queue_d[pair_first].reserved=1;queue_d[pair_second].reserved=1;
        end
      end
      // Opposite default choices keep sparse sibling offers independent.
      // Prefer an idle accepting ALU over one whose old offer fires now. The
      // latter may become busy after this edge; parking a lone ready branch
      // behind it would waste an idle compatible ALU. Existing held requests
      // are never moved or changed by this placement preference.
      if(issue_ready_i[FU_ALU1]&&!issue_offer_valid[FU_ALU1]&&
         !(issue_ready_i[FU_ALU0]&&!issue_offer_valid[FU_ALU0]))first_alu=FU_ALU1;
      for(int visit=0;visit<FU_COUNT;visit++)begin
        port_id=visit<2?(first_alu^visit):visit;
        if(!request_d[port_id].valid)begin
        selected=-1;
        for(int age=0;age<ENTRIES;age++)if(age<int'(count_d))begin
          idx=age_slot(head_d,age);ready_sources=1;
          for(int source_id=0;source_id<3;source_id++)if(queue_d[idx].uop.source_used[source_id])
            ready_sources&=delivery_ready[idx][source_id]&&queue_q[idx].token==queue_d[idx].token;
          if(active27[idx] && queue_d[idx].valid&&!queue_d[idx].reserved&&!queue_d[idx].done&&
             !queue_d[idx].fused_first&&!queue_d[idx].fused_second&&
             compatible(queue_d[idx].uop.kind,port_id)&&
             (mode_i!=2||queue_d[idx].cluster==(port_id==FU_ALU1||port_id==FU_FP))&&!ordinary_memory(queue_d[idx].uop)&&ready_sources&&
             (port_id!=FU_SERIAL||age==0)&&selected<0)selected=idx;
        end
        if(selected>=0)begin
          request_d[port_id]='0;request_d[port_id].valid=1;request_d[port_id].token=queue_d[selected].token;
          request_d[port_id].uop=queue_d[selected].uop;request_d[port_id].source_token=queue_d[selected].source_token;
          for(int s=0;s<3;s++)if(queue_d[selected].uop.source_used[s])begin
            physical=int'(queue_d[selected].source_physical[s]);
            request_d[port_id].operand[s]=delivery_value[selected][s];
          end
          queue_d[selected].reserved=1;
        end
        end
      end
      // Allocate a prefix; every lane observes all older accepted lanes' maps.
      for(int lane=0;lane<WIDTH;lane++)if(lane==0||allocation_o[lane-1].valid)begin
        destination_needed=dispatch_i[lane].destination_valid&&
          (dispatch_i[lane].destination_fp||dispatch_i[lane].destination!=0);
        physical=-1;
        if(destination_needed)begin
          if(dispatch_i[lane].destination_fp)begin
            for(int p=0;p<FP_REGS;p++)if(fp_free_d[p]&&physical<0)physical=p;
          end else begin
            for(int p=1;p<INTEGER_REGS;p++)if(integer_free_d[p]&&physical<0)physical=p;
          end
        end
        can_accept=count_d<ENTRIES&&(!destination_needed||physical>=0);
        dispatch_ready_o[lane]=can_accept;
        if(dispatch_valid_i[lane]&&can_accept)begin
          fresh='0;fresh.valid=1;fresh.token=token_d;fresh.uop=dispatch_i[lane];
          fresh.destination_valid=destination_needed;
          for(int s=0;s<3;s++)if(fresh.uop.source_used[s])begin
            fresh.source_physical[s]=fresh.uop.source_fp[s]?fp_map_d[fresh.uop.source_reg[s]]:integer_map_d[fresh.uop.source_reg[s]];
            fresh.source_generation[s]=fresh.uop.source_fp[s]?fp_owner_d[int'(fresh.source_physical[s])]:integer_owner_d[int'(fresh.source_physical[s])];
            fresh.source_home[s]=fresh.uop.source_fp[s]?fp_home_d[int'(fresh.source_physical[s])]:integer_home_d[int'(fresh.source_physical[s])];
            for(int older=0;older<ENTRIES;older++)
              if(queue_d[older].valid&&queue_d[older].destination_valid&&
                 queue_d[older].uop.destination_fp==fresh.uop.source_fp[s]&&
                 queue_d[older].destination_physical==fresh.source_physical[s])fresh.source_token[s]=queue_d[older].token;
          end
          fresh.cluster=0;
          if(mode_i==2)begin
            if(ordinary_memory(fresh.uop)||fresh.uop.kind==OP_ALU||fresh.uop.kind==OP_CONTROL)begin
              cluster_load[0]=0;cluster_load[1]=0;
              for(int q=0;q<ENTRIES;q++)if(queue_d[q].valid&&!queue_d[q].issued&&!queue_d[q].done)
                cluster_load[int'(queue_d[q].cluster)]++;
              fresh.cluster=cluster_load[0]==cluster_load[1]?token_d[0]:(cluster_load[1]<cluster_load[0]);
              if(steering_i&&fresh.uop.source_used[0]&&(fresh.uop.source_fp[0]||fresh.uop.source_reg[0]!=0))
                fresh.cluster=fresh.source_home[0];
            end else if(fresh.uop.kind==OP_FP)fresh.cluster=1;
          end
          if(destination_needed)begin
            fresh.destination_physical=8'(physical);
            if(fresh.uop.destination_fp)begin
              fresh.stale_physical=fp_map_d[fresh.uop.destination];fp_map_d[fresh.uop.destination]=8'(physical);
              fp_free_d[physical]=0;fp_busy_d[physical]=1;fp_owner_d[physical]=token_d;fp_home_d[physical]=fresh.cluster;
              counters_d.fp_allocations=counters_d.fp_allocations+1;
            end else begin
              fresh.stale_physical=integer_map_d[fresh.uop.destination];integer_map_d[fresh.uop.destination]=8'(physical);
              integer_free_d[physical]=0;integer_busy_d[physical]=1;integer_owner_d[physical]=token_d;integer_home_d[physical]=fresh.cluster;
              counters_d.integer_allocations=counters_d.integer_allocations+1;
            end
          end
          if(fresh.uop.fault)begin fresh.done=1;fresh.metadata=fault_result(fresh.uop,token_d);fresh.metadata.value=0;end
          allocation_slot[lane]=int'(tail_d);
          queue_d[tail_d]=fresh;tail_d=next_slot(tail_d);count_d++;
          allocation_o[lane].valid=1;allocation_o[lane].token=token_d;allocation_o[lane].uop=fresh.uop;
          allocation_o[lane].source_token=fresh.source_token;allocation_cluster_o[lane]=fresh.cluster;
          allocation_o[lane].physical_destination=fresh.destination_physical;
          allocation_o[lane].stale_destination=fresh.stale_physical;
          token_d=token_d+1;counters_d.dispatched=counters_d.dispatched+1;
        end
      end
      // Pair only a fully accepted adjacent dispatch prefix. A lone LUI at a
      // group boundary or under resource pressure executes normally; no later
      // instruction may retroactively capture its dynamic ownership.
      for(int lane=1;lane<WIDTH;lane++)if(fusion_enable_i&&!single_step_i&&
          allocation_o[lane-1].valid&&allocation_o[lane].valid)begin
        pair_first=allocation_slot[lane-1];pair_second=allocation_slot[lane];
        if(!queue_d[pair_first].fused_second&&
           lui_addi_pair(queue_d[pair_first].uop,queue_d[pair_second].uop))begin
          queue_d[pair_first].fused_first=1;queue_d[pair_first].pair_token=queue_d[pair_second].token;
          queue_d[pair_second].fused_second=1;queue_d[pair_second].pair_token=queue_d[pair_first].token;
          fusion_counters_d.allocated_pairs=fusion_counters_d.allocated_pairs+1;
        end
      end
    end
    if(dispatch_valid_i[0]&&!dispatch_ready_o[0]&&!recover)counters_d.queue_full_stalls=counters_q.queue_full_stalls+1;
    ready_sources=1;
    for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&!queue_q[i].reserved&&!queue_q[i].done)
      for(int s=0;s<3;s++)if(queue_q[i].uop.source_used[s])begin
        physical=int'(queue_q[i].source_physical[s]);
        if(queue_q[i].uop.source_fp[s])ready_sources&=!fp_busy_q[physical];
        else ready_sources&=!integer_busy_q[physical];
      end
    if(!ready_sources)counters_d.raw_waits=counters_q.raw_waits+1;
    unused_recovery_plan=^{internal_redirect,internal_pc,internal_token,internal_inclusive};
    integer_owner_d[0]=0;integer_busy_d[0]=0;integer_free_d[0]=0;
    integer_map_d[0]=0;integer_commit_d[0]=0;
    counters_d.occupancy=16'(count_d);
    if(count_d>int'(counters_q.max_occupancy))counters_d.max_occupancy=16'(count_d);
    debug_o=counters_q;debug_o.stale_results=completion_debug_o.discarded;debug_o.occupancy=16'(count_q);debug_o.integer_busy=0;debug_o.fp_busy=0;
    for(int p=0;p<INTEGER_REGS;p++)if(integer_free_q[p])free_x++;
    for(int p=0;p<FP_REGS;p++)if(fp_free_q[p])free_f++;
    debug_o.free_integer=16'(free_x);debug_o.free_fp=16'(free_f);
    for(int a=0;a<32;a++)begin
      debug_o.integer_busy[a]=integer_busy_q[int'(integer_map_q[a])];
      debug_o.fp_busy[a]=fp_busy_q[int'(fp_map_q[a])];
    end
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      head_q<=0;tail_q<=0;count_q<=0;token_q<=1;order_q<=0;counters_q<='0;
      fusion_request_q<='0;fusion_counters_q<='0;
      placement_configuration_seen_q<=0;placement_configuration_q<=0;
      integer_busy_q<='0;fp_busy_q<='0;
      for(int i=0;i<ENTRIES;i++)queue_q[i]<='0;
      for(int p=0;p<FU_COUNT;p++)request_q[p]<='0;
      for(int p=0;p<INTEGER_REGS;p++)begin integer_home_q[p]<=0;integer_owner_q[p]<=0;integer_free_q[p]<=p>=32;end
      for(int p=0;p<FP_REGS;p++)begin fp_home_q[p]<=0;fp_owner_q[p]<=0;fp_free_q[p]<=p>=32;end
      for(int a=0;a<32;a++)begin integer_map_q[a]<=8'(a);integer_commit_q[a]<=8'(a);fp_map_q[a]<=8'(a);fp_commit_q[a]<=8'(a);end
    end else begin
      head_q<=head_d;tail_q<=tail_d;count_q<=count_d;
      token_q<=token_d;order_q<=order_d;counters_q<=counters_d;
      fusion_request_q<=fusion_request_d;fusion_counters_q<=fusion_counters_d;
      placement_configuration_seen_q<=1;placement_configuration_q<={steering_i,write_port_limit_i};
      integer_busy_q<=integer_busy_d;fp_busy_q<=fp_busy_d;integer_free_q<=integer_free_d;fp_free_q<=fp_free_d;
      for(int i=0;i<ENTRIES;i++)begin
        queue_q[i]<=queue_d[i];
        if(memory_issue_i&&queue_d[i].valid&&queue_d[i].token==memory_token_i)queue_q[i].issued<=1;
      end
      if(memory_issue_i)counters_q.issued<=counters_d.issued+1;
      for(int p=0;p<FU_COUNT;p++)request_q[p]<=request_d[p];
      for(int p=0;p<INTEGER_REGS;p++)begin integer_home_q[p]<=integer_home_d[p];integer_owner_q[p]<=integer_owner_d[p];end
      for(int p=0;p<FP_REGS;p++)begin fp_home_q[p]<=fp_home_d[p];fp_owner_q[p]<=fp_owner_d[p];end
      for(int a=0;a<32;a++)begin integer_map_q[a]<=integer_map_d[a];integer_commit_q[a]<=integer_commit_d[a];fp_map_q[a]<=fp_map_d[a];fp_commit_q[a]<=fp_commit_d[a];end
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert(WRITE_PORTS==2&&BANKS>=1&&BANKS<=16)else $fatal(1,"CPU14_SCALABLE_CONFIGURATION");
    assert(WIDTH>=1&&WIDTH<=6&&ENTRIES>=WIDTH&&ENTRIES<=32)else $fatal(1,"CPU14_ENTRIES_CONFIGURATION");
    assert(INTEGER_REGS>=33&&INTEGER_REGS<=256&&FP_REGS>=33&&FP_REGS<=256)else $fatal(1,"CPU14_PRF_CONFIGURATION");
  end
  always_ff @(posedge clk_i)if(rst_ni)begin : invariants
    int live;
    logic[INTEGER_REGS-1:0] used_x;
    logic[FP_REGS-1:0] used_f;
    assert(mode_i<=2&&read_port_limit_i>=1&&read_port_limit_i<=2&&write_port_limit_i>=1&&write_port_limit_i<=2)
      else $fatal(1,"CPU14_SCALABLE_RUNTIME_CONFIGURATION");
    if(placement_configuration_seen_q)assert(placement_configuration_q=={steering_i,write_port_limit_i})
      else $fatal(1,"CPU14_PLACEMENT_CONFIGURATION_CHANGED");
    live=0;used_x='0;used_f='0;
    assert(count_q<=ENTRIES&&head_q<ENTRIES&&tail_q<ENTRIES)else $fatal(1,"CPU14_QUEUE_BOUNDS");
    assert(token_d>=token_q&&token_d!=0)else $fatal(1,"CPU14_TOKEN_EXHAUSTED");
    assert(integer_map_q[0]==0&&integer_commit_q[0]==0&&integer_data_q[0]==0&&!integer_free_q[0]&&!integer_busy_q[0])else $fatal(1,"CPU14_ZERO_REGISTER");
    for(int a=0;a<32;a++)begin
      assert(int'(integer_commit_q[a])<INTEGER_REGS&&int'(fp_commit_q[a])<FP_REGS)else $fatal(1,"CPU14_COMMITTED_MAP_RANGE");
      assert(!used_x[int'(integer_commit_q[a])]&&!used_f[int'(fp_commit_q[a])])else $fatal(1,"CPU14_COMMITTED_ALIAS");
      used_x[int'(integer_commit_q[a])]=1;used_f[int'(fp_commit_q[a])]=1;
    end
    for(int age=0;age<ENTRIES;age++)begin
      assert(queue_q[age_slot(head_q,age)].valid==(age<int'(count_q)))else $fatal(1,"CPU14_QUEUE_PREFIX");
      if(queue_q[age].valid)begin
        live++;
        assert(queue_q[age].metadata.value==0)else $fatal(1,"CPU14_DATA_IN_ROB");
        if(queue_q[age].destination_valid)begin
          if(queue_q[age].uop.destination_fp)begin
            assert(!used_f[int'(queue_q[age].destination_physical)])else $fatal(1,"CPU14_DUPLICATE_FP_OWNER");
            used_f[int'(queue_q[age].destination_physical)]=1;
            assert(fp_owner_q[int'(queue_q[age].destination_physical)]==queue_q[age].token)else $fatal(1,"CPU14_FP_OWNER");
          end else begin
            assert(!used_x[int'(queue_q[age].destination_physical)])else $fatal(1,"CPU14_DUPLICATE_INTEGER_OWNER");
            used_x[int'(queue_q[age].destination_physical)]=1;
            assert(integer_owner_q[int'(queue_q[age].destination_physical)]==queue_q[age].token)else $fatal(1,"CPU14_INTEGER_OWNER");
          end
        end
        for(int s=0;s<3;s++)if(queue_q[age].uop.source_used[s])begin
          if(queue_q[age].uop.source_fp[s])begin
            assert(fp_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_generation[s]&&
                   fp_home_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_home[s])
              else $fatal(1,"CPU14_FP_DELIVERY_GENERATION");
            assert(!fp_free_q[int'(queue_q[age].source_physical[s])])else $fatal(1,"CPU14_FREED_FP_SOURCE");
            if(queue_q[age].source_token[s]!=0)assert(fp_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_token[s])else $fatal(1,"CPU14_FP_SOURCE_GENERATION");
          end else begin
            assert(integer_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_generation[s]&&
                   integer_home_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_home[s])
              else $fatal(1,"CPU14_INTEGER_DELIVERY_GENERATION");
            assert(!integer_free_q[int'(queue_q[age].source_physical[s])])else $fatal(1,"CPU14_FREED_INTEGER_SOURCE");
            if(queue_q[age].source_token[s]!=0)assert(integer_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_token[s])else $fatal(1,"CPU14_INTEGER_SOURCE_GENERATION");
          end
        end
      end
    end
    assert(live==int'(count_q)&&integer_free_q==~used_x&&fp_free_q==~used_f)else $fatal(1,"CPU14_PHYSICAL_CONSERVATION");
    for(int p=0;p<RESULT_COUNT;p++)if(result_ports[p].valid&&result_accept[p])begin
      for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&queue_q[i].issued&&!queue_q[i].done&&queue_q[i].token==result_ports[p].token&&queue_q[i].destination_valid)begin
        if(queue_q[i].uop.destination_fp)assert(fp_owner_q[int'(queue_q[i].destination_physical)]==result_ports[p].token)else $fatal(1,"CPU14_FP_WRITEBACK_GENERATION");
        else assert(integer_owner_q[int'(queue_q[i].destination_physical)]==result_ports[p].token)else $fatal(1,"CPU14_INTEGER_WRITEBACK_GENERATION");
      end
    end
    for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&!queue_q[i].issued&&queue_q[i].fused_first)begin
      logic partner_found;
      partner_found=0;
      for(int j=0;j<ENTRIES;j++)if(queue_q[j].valid&&queue_q[j].fused_second&&
          queue_q[j].token==queue_q[i].pair_token&&queue_q[j].pair_token==queue_q[i].token)begin
        partner_found=1;
        assert(queue_q[j].token==queue_q[i].token+1&&
          queue_q[j].source_token[0]==queue_q[i].token&&
          queue_q[j].source_physical[0]==queue_q[i].destination_physical&&
          lui_addi_pair(queue_q[i].uop,queue_q[j].uop))else $fatal(1,"CPU14_FUSION_RENAME_OWNER");
      end
      assert(partner_found)else $fatal(1,"CPU14_FUSION_ORPHAN_FIRST");
    end
    assert(!single_step_i||retire_plan<=1)else $fatal(1,"CPU14_SINGLE_STEP_BOUNDARY");
  end
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    fusion_issue_o.valid&&!fusion_issue_ready_i&&!redirect_valid_o&&!flush_i |=>
    redirect_valid_o||flush_i||(fusion_issue_o.valid&&$stable(fusion_issue_o)))
    else $fatal(1,"CPU14_HELD_FUSION_ISSUE");
  for(genvar p=0;p<FU_COUNT;p++)begin : held_request_assertions
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      issue_o[p].valid&&!issue_ready_i[p]&&!redirect_valid_o&&!flush_i |=>
      redirect_valid_o||flush_i||(issue_o[p].valid&&$stable(issue_o[p])))
      else $fatal(1,"CPU14_HELD_ISSUE");
  end
`endif
endmodule

/* verilator lint_off DECLFILENAME */
`timescale 1ns/1ps
module cpu15_policy_repair_operand_fabric #(
  parameter int ENTRIES=16,REGS=48,BANKS=4
)(
  input logic clk_i,rst_ni,
  output logic replica_bad_o,
  input logic restore_i,
  input logic restore_mask_i[2][REGS],
  input logic[63:0] restore_value_i[2][REGS],
  input logic predictive_enable_i,
  input cpu15_integration_pkg::speculative_value_t value_offer_i,
  output cpu15_integration_pkg::value_prediction_use_t value_use_o[ENTRIES][3],
  input cpu08_pkg::issue_t producer_i[cpu08_pkg::FU_COUNT],
  input logic[cpu08_pkg::FU_COUNT-1:0] producer_accept_i,
  input cpu08_pkg::result_t producer_result_i[cpu08_pkg::FU_COUNT],
  output cpu14_qualification_pkg::prediction_event_t prediction_o[ENTRIES][3],prediction_cancel_o[ENTRIES][3],
  output cpu14_qualification_pkg::prediction_debug_t prediction_debug_o,
  input logic[1:0] mode_i,read_port_limit_i,remote_port_limit_i,
  input logic[7:0] local_latency_i,remote_latency_i,
  input cpu14_scalable_pkg::scalable_owner_t owner_i[2][REGS],
  input cpu14_scalable_pkg::scalable_consumer_t consumer_i[ENTRIES],
  input cpu14_scalable_pkg::scalable_write_t write_i[2],
  input logic flush_i,recover_i,recover_inclusive_i,
  input logic[ENTRIES-1:0] refetch_i,
  input logic[63:0] recover_token_i,
  output logic[2:0] source_ready_o[ENTRIES],
  output logic[2:0][63:0] source_value_o[ENTRIES],
  output logic[63:0] snapshot_o[2][REGS],
  output cpu14_scalable_pkg::route_event_t launch_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t arrival_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t cancel_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_wait_event_t wait_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_write_event_t write_event_o[2],
  output cpu14_scalable_pkg::fabric_debug_t debug_o
);
  import cpu14_scalable_pkg::*;
  import cpu14_qualification_pkg::*;
  import cpu08_pkg::*;
  import cpu15_integration_pkg::*;
  logic unused_value_pc;
  assign unused_value_pc=^value_offer_i.pc;
  localparam int ROWS=(REGS+BANKS-1)/BANKS;
  localparam int REQUESTS=ENTRIES*SCALABLE_SOURCES;
  localparam int BANK_BITS=BANKS>1?$clog2(BANKS):1;
  localparam int ROW_BITS=ROWS>1?$clog2(ROWS):1;
  localparam int ENTRY_BITS=ENTRIES>1?$clog2(ENTRIES):1;

  // Replicas provide read ports inside each producing cluster. A consumer in
  // the other cluster still needs an explicitly admitted inter-cluster route.
  logic[63:0] value_q[2][2][2][BANKS][ROWS];
  logic[63:0] generation_q[2][2][2][BANKS][ROWS];
  // The PRF already writes two read replicas. Check both data and
  // generation before either can participate in architectural retirement.
  always_comb begin
    replica_bad_o=0;
    for(int h=0;h<2;h++) for(int n=0;n<2;n++)
      for(int b=0;b<BANKS;b++) for(int row=0;row<ROWS;row++)
        replica_bad_o|=(value_q[h][0][n][b][row]!=value_q[h][1][n][b][row]) ||
          (generation_q[h][0][n][b][row]!=generation_q[h][1][n][b][row]);
  end
  scalable_consumer_t consumer_q[ENTRIES],consumer_d[ENTRIES];
  logic[2:0] captured_q[ENTRIES],captured_d[ENTRIES];
  logic[2:0][63:0] operand_q[ENTRIES],operand_d[ENTRIES];
  route_event_t route_q[ENTRIES][3],route_d[ENTRIES][3];
  logic value_route_q[ENTRIES][3],value_route_d[ENTRIES][3];
  value_prediction_owner_t value_owner_q[ENTRIES][3],value_owner_d[ENTRIES][3];
  fabric_debug_t counters_q,counters_d;
  int unsigned priority_q;
  logic configuration_seen_q;
  logic[21:0] configuration_q,configuration;
  logic[1:0] write_ok;
  prediction_event_t prediction_q[ENTRIES][3],prediction_d[ENTRIES][3];
  prediction_debug_t prediction_counts_q,prediction_counts_d;
  // A reserved remote launch preempts ordinary traffic on the following edge.
  // Limit reservation epochs to REQUESTS+1 cycles: between epochs every normal
  // requester receives a complete rotating-priority sweep. Local reservations
  // do not consume the directed link and can be admitted every cycle.
  int unsigned prediction_epoch_q;

  assign configuration={mode_i,read_port_limit_i,remote_port_limit_i,
                        local_latency_i,remote_latency_i};

  function automatic logic killed(input logic[63:0] token);
    return flush_i||(recover_i&&(token>recover_token_i||
                                  (recover_inclusive_i&&token==recover_token_i)));
  endfunction

  function automatic route_event_t route_description(
    input scalable_consumer_t consumer,input int source_index,
    input route_kind_t kind,input logic[63:0] value,input logic[1:0] replica,
    input logic[63:0] due_cycle
  );
    route_event_t event_record;
    event_record='0;
    event_record.valid=consumer.valid;
    event_record.kind=kind;
    event_record.cycle=counters_q.cycles;
    event_record.due_cycle=due_cycle;
    event_record.consumer_token=consumer.token;
    event_record.source_index=2'(source_index);
    event_record.fp=consumer.source[source_index].fp;
    event_record.physical=consumer.source[source_index].physical;
    event_record.generation=consumer.source[source_index].generation;
    event_record.home=consumer.source[source_index].home;
    event_record.cluster=consumer.cluster;
    event_record.bank=8'(int'(consumer.source[source_index].physical)%BANKS);
    event_record.replica=replica;
    event_record.value=value;
    return event_record;
  endfunction

  function automatic fabric_wait_event_t wait_description(
    input scalable_consumer_t consumer,input int source_index,
    input fabric_wait_kind_t kind
  );
    fabric_wait_event_t event_record;
    event_record='0;
    event_record.valid=consumer.valid;
    event_record.kind=kind;
    event_record.cycle=counters_q.cycles;
    event_record.consumer_token=consumer.token;
    event_record.source_index=2'(source_index);
    event_record.fp=consumer.source[source_index].fp;
    event_record.physical=consumer.source[source_index].physical;
    event_record.generation=consumer.source[source_index].generation;
    event_record.home=consumer.source[source_index].home;
    event_record.cluster=consumer.cluster;
    event_record.bank=8'(int'(consumer.source[source_index].physical)%BANKS);
    return event_record;
  endfunction

  // Keep observation-only q paths in a separate process. In particular, an
  // LSQ replay can drive recover_i without feeding back through source_ready_o.
  always_comb begin : observations
    int pending_routes,captured_sources,pending_predictions;
    pending_routes=0;captured_sources=0;pending_predictions=0;
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)begin
      snapshot_o[n][p]=value_q[owner_i[n][p].cluster][0][n][p%BANKS][p/BANKS];
      if(n==0&&p==0)snapshot_o[n][p]=0;
    end
    for(int e=0;e<ENTRIES;e++)begin
      source_ready_o[e]='0;source_value_o[e]='0;
      if(consumer_q[e].valid&&consumer_i[e].valid&&consumer_q[e].token==consumer_i[e].token)begin
        source_ready_o[e]=captured_q[e];source_value_o[e]=operand_q[e];
      end
      for(int s=0;s<3;s++)if(consumer_q[e].valid)begin
        if(route_q[e][s].valid)pending_routes++;
        if(prediction_q[e][s].valid)pending_predictions++;
        if(consumer_q[e].source[s].used&&captured_q[e][s])captured_sources++;
      end
    end
    prediction_debug_o=prediction_counts_q;
    prediction_debug_o.pending=16'(pending_predictions);
    debug_o=counters_q;
    debug_o.pending_routes=16'(pending_routes);
    debug_o.captured_sources=16'(captured_sources);
  end

  always_comb begin : transition
    int physical,flat,source_index;
    logic ns,home;
    logic[1:0] replica;
    logic[BANK_BITS-1:0] bank;
    logic[ROW_BITS-1:0] row;
    logic[ENTRY_BITS-1:0] entry_index;
    int reads[2][2][BANKS],remote_launches[2],reserved_remote[2];
    int predicted_port;
    prediction_event_t promise;
    logic predicted_owner;
    logic active,same_owner,owner_match,remote;
    logic eligible[ENTRIES][3],bypass[ENTRIES][3],speculative[ENTRIES][3];
    logic value_launched;
    logic[63:0] candidate_value[ENTRIES][3];
    route_event_t selected;
    ns=0;physical=0;home=0;bank=0;row=0;flat=0;
    entry_index=0;source_index=0;replica=0;
    active=0;same_owner=0;owner_match=0;remote=0;selected='0;
    counters_d=counters_q;prediction_counts_d=prediction_counts_q;
    predicted_port=-1;promise='0;predicted_owner=0;value_launched=0;
    counters_d.cycles=counters_q.cycles+1;
    write_ok='0;

    for(int h=0;h<SCALABLE_CLUSTERS;h++)begin
      remote_launches[h]=0;reserved_remote[h]=0;
      for(int n=0;n<2;n++)for(int b=0;b<BANKS;b++)reads[h][n][b]=0;
    end

    for(int w=0;w<SCALABLE_WRITE_PORTS;w++)begin
      write_event_o[w]='0;
      if(rst_ni&&write_i[w].valid&&int'(write_i[w].physical)<REGS&&
         (write_i[w].fp||write_i[w].physical!=0))begin
        ns=write_i[w].fp;physical=int'(write_i[w].physical);
        write_ok[w]=owner_i[ns][physical].valid&&
                    owner_i[ns][physical].token==write_i[w].token&&
                    owner_i[ns][physical].cluster==write_i[w].cluster;
        if(write_ok[w])begin
          write_event_o[w].valid=1;
          write_event_o[w].fp=write_i[w].fp;
          write_event_o[w].cycle=counters_q.cycles;
          write_event_o[w].token=write_i[w].token;
          write_event_o[w].physical=write_i[w].physical;
          write_event_o[w].bank=8'(physical%BANKS);
          write_event_o[w].cluster=write_i[w].cluster;
          write_event_o[w].replicas='1;
          write_event_o[w].value=write_i[w].value;
          counters_d.durable_writes++;
          counters_d.replica_writes+=64'(SCALABLE_REPLICAS);
        end
      end
    end

    for(int e=0;e<ENTRIES;e++)begin
      consumer_d[e]=consumer_q[e];captured_d[e]=captured_q[e];
      operand_d[e]=operand_q[e];
      active=rst_ni&&consumer_i[e].valid&&!killed(consumer_i[e].token);
      same_owner=active&&!refetch_i[e]&&consumer_q[e].valid&&consumer_q[e].token==consumer_i[e].token;
      for(int s=0;s<3;s++)begin
        launch_event_o[e][s]='0;arrival_event_o[e][s]='0;
        cancel_event_o[e][s]='0;wait_event_o[e][s]='0;
        route_d[e][s]=route_q[e][s];prediction_d[e][s]=prediction_q[e][s];
        prediction_o[e][s]='0;prediction_cancel_o[e][s]='0;
        eligible[e][s]=0;bypass[e][s]=0;speculative[e][s]=0;candidate_value[e][s]=0;
        value_route_d[e][s]=value_route_q[e][s];value_owner_d[e][s]=value_owner_q[e][s];
        value_use_o[e][s]='0;
      end

      if(!same_owner)begin
        if(rst_ni&&consumer_q[e].valid)for(int s=0;s<3;s++)if(route_q[e][s].valid)begin
          cancel_event_o[e][s]=route_q[e][s];
          cancel_event_o[e][s].cycle=counters_q.cycles;
          counters_d.cancellations++;
        end
        for(int s=0;s<3;s++)if(prediction_q[e][s].valid)begin
          prediction_cancel_o[e][s]=prediction_q[e][s];
          prediction_cancel_o[e][s].route.cycle=counters_q.cycles;
          prediction_cancel_o[e][s].reason=PREDICT_KILLED;
          prediction_counts_d.cancelled++;
        end
        for(int s=0;s<3;s++)prediction_d[e][s]='0;
        consumer_d[e]='0;captured_d[e]='0;operand_d[e]='0;
        for(int s=0;s<3;s++)begin
          route_d[e][s]='0;value_route_d[e][s]=0;value_owner_d[e][s]='0;
        end
        if(active)begin
          consumer_d[e]=consumer_i[e];
          for(int s=0;s<3;s++)begin
            if(!consumer_i[e].source[s].used)captured_d[e][s]=1;
            else if(!consumer_i[e].source[s].fp&&consumer_i[e].source[s].physical==0)begin
              captured_d[e][s]=1;
              arrival_event_o[e][s]=route_description(consumer_i[e],s,ROUTE_CONSTANT,0,0,counters_q.cycles);
              counters_d.constant_captures++;
            end
          end
        end
      end else begin
        for(int s=0;s<3;s++)begin
          if(prediction_q[e][s].valid)begin
            promise=prediction_q[e][s];predicted_port=int'(promise.port_id);
            physical=int'(promise.route.physical);ns=promise.route.fp;
            predicted_owner=physical<REGS&&owner_i[ns][physical].valid&&
              owner_i[ns][physical].token==promise.route.generation&&
              owner_i[ns][physical].cluster==promise.route.home;
            if(counters_q.cycles==promise.result_cycle)begin
              prediction_d[e][s]='0;
              if(predicted_owner&&producer_result_i[predicted_port].valid&&
                 producer_result_i[predicted_port].token==promise.route.generation&&
                 !producer_result_i[predicted_port].fault)begin
                selected=promise.route;selected.cycle=counters_q.cycles;
                selected.value=producer_result_i[predicted_port].value;
                launch_event_o[e][s]=selected;route_d[e][s]=selected;
                prediction_counts_d.fulfilled++;counters_d.bypass_launches++;
                if(mode_i==MODE_CLUSTERED&&selected.home!=selected.cluster)begin
                  remote_launches[int'(selected.home)]++;counters_d.remote_launches++;
                end else counters_d.local_launches++;
              end else begin
                prediction_cancel_o[e][s]=promise;
                prediction_cancel_o[e][s].route.cycle=counters_q.cycles;
                prediction_cancel_o[e][s].reason=!predicted_owner?PREDICT_OWNER:
                  (producer_result_i[predicted_port].valid&&producer_result_i[predicted_port].token==promise.route.generation&&
                   producer_result_i[predicted_port].fault?PREDICT_FAULT:PREDICT_MISSING);
                prediction_counts_d.cancelled++;
              end
            end
          end else if(route_q[e][s].valid)begin
            if(route_q[e][s].due_cycle==counters_q.cycles)begin
              arrival_event_o[e][s]=route_q[e][s];
              arrival_event_o[e][s].cycle=counters_q.cycles;
              captured_d[e][s]=1;operand_d[e][s]=route_q[e][s].value;
              route_d[e][s]='0;counters_d.arrivals++;
              if(value_route_q[e][s])begin
                value_use_o[e][s].valid=1;value_use_o[e][s].owner=value_owner_q[e][s];
                value_use_o[e][s].consumer_token=consumer_q[e].token;
                value_use_o[e][s].source_index=2'(s);value_use_o[e][s].value=route_q[e][s].value;
              end
              value_route_d[e][s]=0;value_owner_d[e][s]='0;
            end
          end else if(!captured_q[e][s]&&consumer_q[e].source[s].used)begin
            ns=consumer_q[e].source[s].fp;
            physical=int'(consumer_q[e].source[s].physical);
            home=consumer_q[e].source[s].home;
            bank=BANK_BITS'(physical%BANKS);row=ROW_BITS'(physical/BANKS);
            owner_match=0;
            if(physical<REGS)owner_match=owner_i[ns][physical].valid&&
              owner_i[ns][physical].token==consumer_q[e].source[s].generation&&
              owner_i[ns][physical].cluster==consumer_q[e].source[s].home;
            if(owner_match)begin
              for(int w=0;w<2;w++)if(write_ok[w]&&write_i[w].fp==consumer_q[e].source[s].fp&&
                write_i[w].physical==consumer_q[e].source[s].physical&&
                write_i[w].token==consumer_q[e].source[s].generation)begin
                eligible[e][s]=1;bypass[e][s]=1;candidate_value[e][s]=write_i[w].value;
              end
              if(!bypass[e][s]&&!owner_i[ns][physical].busy&&
                 generation_q[home][0][ns][bank][row]==consumer_q[e].source[s].generation)begin
                eligible[e][s]=1;candidate_value[e][s]=value_q[home][0][ns][bank][row];
              end
              // CPU15_MUTATION_ANCHOR_SPECULATIVE_ROUTE: real source delivery,
              // never fabricated completion or durable register write.
              if(!eligible[e][s]&&value_offer_i.valid&&mode_i==MODE_CENTRAL&&!ns&&
                 owner_i[ns][physical].busy&&value_offer_i.owner.physical==8'(physical)&&
                 value_offer_i.owner.token==consumer_q[e].source[s].generation&&
                 value_offer_i.owner.generation==consumer_q[e].source[s].generation&&
                 consumer_q[e].token>value_offer_i.owner.token)begin
                eligible[e][s]=1;speculative[e][s]=1;candidate_value[e][s]=value_offer_i.value;
              end
            end
            if(!eligible[e][s])begin
              wait_event_o[e][s]=wait_description(consumer_q[e],s,WAIT_OWNER);
              counters_d.owner_waits++;
            end
          end
        end
      end
    end

    // Rotate the first requester every cycle, not only after a winning bank.
    // A persistent eligible requester is first within REQUESTS cycles. This
    // prevents a busy low-numbered bank from starving another remote bank.
    for(int offset=0;offset<REQUESTS;offset++)begin
      flat=(int'(priority_q)+offset)%REQUESTS;
      entry_index=ENTRY_BITS'(flat/3);source_index=flat%3;
      if(eligible[entry_index][source_index])begin
        ns=consumer_q[entry_index].source[source_index].fp;
        physical=int'(consumer_q[entry_index].source[source_index].physical);
        home=consumer_q[entry_index].source[source_index].home;
        bank=BANK_BITS'(physical%BANKS);row=ROW_BITS'(physical/BANKS);
        remote=mode_i==MODE_CLUSTERED&&consumer_q[entry_index].cluster!=consumer_q[entry_index].source[source_index].home;
        if(speculative[entry_index][source_index]&&value_launched)begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_BANK);
        end else if(remote&&remote_launches[home]>=int'(remote_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_REMOTE);
          counters_d.remote_waits++;
        end else if(!bypass[entry_index][source_index]&&!speculative[entry_index][source_index]&&mode_i!=MODE_CENTRAL&&
                    reads[home][ns][bank]>=int'(read_port_limit_i))begin
          wait_event_o[entry_index][source_index]=wait_description(consumer_q[entry_index],source_index,WAIT_BANK);
          counters_d.bank_waits++;
        end else begin
          replica=mode_i==MODE_CENTRAL?2'd0:2'(reads[home][ns][bank]);
          if(speculative[entry_index][source_index])begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_VALUE_PREDICTION,
              candidate_value[entry_index][source_index],0,counters_q.cycles+64'(local_latency_i));
            value_route_d[entry_index][source_index]=1;
            value_owner_d[entry_index][source_index]=value_offer_i.owner;value_launched=1;
          end else if(bypass[entry_index][source_index])begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_BYPASS,
                     candidate_value[entry_index][source_index],0,
                     counters_q.cycles+64'(remote?remote_latency_i:local_latency_i));
            counters_d.bypass_launches++;
          end else begin
            selected=route_description(consumer_q[entry_index],source_index,ROUTE_PRF,
                     value_q[home][replica[0]][ns][bank][row],replica,
                     counters_q.cycles+64'(remote?remote_latency_i:local_latency_i));
            reads[home][ns][bank]++;counters_d.prf_reads++;
          end
          if(remote)begin remote_launches[home]++;counters_d.remote_launches++;end
          else counters_d.local_launches++;
          launch_event_o[entry_index][source_index]=selected;
          route_d[entry_index][source_index]=selected;
        end
      end
    end
    // Predict only accepted single-cycle integer ALU producers. A load, MDU,
    // serial operation, unaccepted request or uncertain completion cannot wake
    // a source. Register busy state remains governed by durable writeback.
    for(int offset=0;offset<REQUESTS;offset++)begin
      flat=(int'(priority_q)+offset)%REQUESTS;
      entry_index=ENTRY_BITS'(flat/3);source_index=flat%3;
      if(predictive_enable_i&&rst_ni&&!refetch_i[entry_index]&&consumer_i[entry_index].valid&&
         consumer_q[entry_index].valid&&consumer_i[entry_index]==consumer_q[entry_index]&&
         !killed(consumer_q[entry_index].token)&&!captured_q[entry_index][source_index]&&
         consumer_q[entry_index].source[source_index].used&&
         !route_q[entry_index][source_index].valid&&!route_d[entry_index][source_index].valid&&
         !prediction_q[entry_index][source_index].valid)begin
        physical=int'(consumer_q[entry_index].source[source_index].physical);
        ns=consumer_q[entry_index].source[source_index].fp;
        home=consumer_q[entry_index].source[source_index].home;
        remote=mode_i==MODE_CLUSTERED&&home!=consumer_q[entry_index].cluster;
        predicted_port=-1;
        for(int p=0;p<2;p++)if(producer_accept_i[p]&&producer_i[p].valid&&
          producer_i[p].uop.kind==OP_ALU&&producer_i[p].token==consumer_q[entry_index].source[source_index].generation)
          predicted_port=p;
        if(predicted_port>=0&&physical<REGS&&owner_i[ns][physical].valid&&owner_i[ns][physical].busy&&
           owner_i[ns][physical].token==consumer_q[entry_index].source[source_index].generation&&
           owner_i[ns][physical].cluster==home&&
           (!remote||(prediction_epoch_q==0&&reserved_remote[home]<int'(remote_port_limit_i))))begin
          promise='0;promise.valid=1;promise.port_id=3'(predicted_port);
          promise.result_cycle=counters_q.cycles+1;
          promise.route=route_description(consumer_q[entry_index],source_index,ROUTE_BYPASS,0,0,
            counters_q.cycles+1+64'(remote?remote_latency_i:local_latency_i));
          prediction_o[entry_index][source_index]=promise;
          prediction_d[entry_index][source_index]=promise;
          prediction_counts_d.reserved++;
          if(remote)reserved_remote[home]++;
        end
      end
    end
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      counters_q<='0;priority_q<=0;configuration_seen_q<=0;configuration_q<='0;
      prediction_counts_q<='0;prediction_epoch_q<=0;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<='0;captured_q[e]<='0;operand_q[e]<='0;
        for(int s=0;s<3;s++)begin
          route_q[e][s]<='0;prediction_q[e][s]<='0;value_route_q[e][s]<=0;value_owner_q[e][s]<='0;
        end
      end
      for(int h=0;h<2;h++)for(int r=0;r<2;r++)for(int n=0;n<2;n++)
        for(int b=0;b<BANKS;b++)for(int row=0;row<ROWS;row++)begin
          value_q[h][r][n][b][row]<=0;generation_q[h][r][n][b][row]<=0;
        end
    end else begin
      counters_q<=counters_d;priority_q<=(priority_q+1)%REQUESTS;
      prediction_counts_q<=prediction_counts_d;
      prediction_epoch_q<=prediction_epoch_q==REQUESTS?0:prediction_epoch_q+1;
      configuration_seen_q<=1;configuration_q<=configuration;
      for(int e=0;e<ENTRIES;e++)begin
        consumer_q[e]<=consumer_d[e];captured_q[e]<=captured_d[e];operand_q[e]<=operand_d[e];
        for(int s=0;s<3;s++)begin
          route_q[e][s]<=route_d[e][s];prediction_q[e][s]<=prediction_d[e][s];
          value_route_q[e][s]<=value_route_d[e][s];value_owner_q[e][s]<=value_owner_d[e][s];
        end
      end
      for(int w=0;w<2;w++)if(write_ok[w])for(int replica=0;replica<2;replica++)begin
        value_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].value;
        generation_q[write_i[w].cluster][replica][write_i[w].fp][int'(write_i[w].physical)%BANKS][int'(write_i[w].physical)/BANKS]<=write_i[w].token;
      end
      // Restore the actual architectural image into both physical replicas.
      // The backend simultaneously flushes speculative names; owner generations
      // of committed physical registers remain unchanged.
      if(restore_i)for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)
        if(restore_mask_i[n][p])for(int h=0;h<2;h++)for(int r=0;r<2;r++)begin
          value_q[h][r][n][p%BANKS][p/BANKS]<=restore_value_i[n][p];
          generation_q[h][r][n][p%BANKS][p/BANKS]<=owner_i[n][p].token;
        end
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert(ENTRIES>=1&&ENTRIES<=32&&REGS>=1&&REGS<=256&&BANKS>=1&&BANKS<=256)
      else $fatal(1,"CPU14_FABRIC_PARAMETERS");
  end
  always_ff @(posedge clk_i)if(rst_ni)begin : invariants
    if(restore_i)assert(flush_i&&!write_i[0].valid&&!write_i[1].valid)
      else $fatal(1,"CPU15_RA_RESTORE_WRITE_BOUNDARY");
    assert(prediction_counts_q.reserved==prediction_counts_q.fulfilled+prediction_counts_q.cancelled+64'(prediction_debug_o.pending))
      else $fatal(1,"CPU14_PREDICTION_CONSERVATION");
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)if(prediction_q[e][s].valid)begin
      assert(!captured_q[e][s]&&!route_q[e][s].valid&&consumer_q[e].valid&&
             prediction_q[e][s].route.consumer_token==consumer_q[e].token&&
             prediction_q[e][s].result_cycle==counters_q.cycles&&prediction_q[e][s].port_id<2)
        else $fatal(1,"CPU14_PREDICTION_OWNERSHIP");
    end
    assert(mode_i<=MODE_CLUSTERED&&read_port_limit_i>=1&&read_port_limit_i<=2&&
           remote_port_limit_i>=1&&remote_port_limit_i<=2&&local_latency_i>=1&&remote_latency_i>=1)
      else $fatal(1,"CPU14_FABRIC_CONFIGURATION");
    if(configuration_seen_q)assert(configuration_q==configuration)
      else $fatal(1,"CPU14_FABRIC_CONFIGURATION_CHANGED");
    for(int w=0;w<2;w++)if(write_i[w].valid)begin
      assert(write_ok[w])else $fatal(1,"CPU14_FABRIC_WRITE_OWNER");
      if(mode_i!=MODE_CLUSTERED)assert(write_i[w].cluster==0)
        else $fatal(1,"CPU14_FABRIC_WRITE_HOME");
    end
    if(write_i[0].valid&&write_i[1].valid)
      assert(write_i[0].fp!=write_i[1].fp||write_i[0].physical!=write_i[1].physical)
        else $fatal(1,"CPU14_FABRIC_DUPLICATE_WRITE");
    for(int e=0;e<ENTRIES;e++)begin
      if(consumer_i[e].valid&&mode_i!=MODE_CLUSTERED)assert(consumer_i[e].cluster==0)
        else $fatal(1,"CPU14_FABRIC_CONSUMER_HOME");
      if(consumer_q[e].valid&&consumer_i[e].valid&&consumer_q[e].token==consumer_i[e].token)
        assert(consumer_q[e]==consumer_i[e])else $fatal(1,"CPU14_FABRIC_DESCRIPTOR_CHANGED");
      for(int s=0;s<3;s++)begin
        if(consumer_i[e].valid&&consumer_i[e].source[s].used)begin
          assert(int'(consumer_i[e].source[s].physical)<REGS)else $fatal(1,"CPU14_FABRIC_SOURCE_RANGE");
          if(mode_i!=MODE_CLUSTERED)assert(consumer_i[e].source[s].home==0)
            else $fatal(1,"CPU14_FABRIC_SOURCE_HOME");
        end
        if(value_route_q[e][s])begin
          assert(route_q[e][s].valid&&route_q[e][s].kind==ROUTE_VALUE_PREDICTION&&
            value_owner_q[e][s].generation==route_q[e][s].generation&&
            value_owner_q[e][s].physical==route_q[e][s].physical&&
            value_owner_q[e][s].token<consumer_q[e].token)
            else $fatal(1,"CPU15_SPECULATIVE_ROUTE_OWNER");
        end
        if(route_q[e][s].valid)begin
          assert(consumer_q[e].valid&&!captured_q[e][s]&&
                 route_q[e][s].consumer_token==consumer_q[e].token&&route_q[e][s].due_cycle>=counters_q.cycles)
            else $fatal(1,"CPU14_FABRIC_ROUTE_OWNERSHIP");
        end
      end
    end
    for(int h=0;h<2;h++)for(int n=0;n<2;n++)for(int b=0;b<BANKS;b++)for(int row=0;row<ROWS;row++)
      assert(value_q[h][0][n][b][row]==value_q[h][1][n][b][row]&&
             generation_q[h][0][n][b][row]==generation_q[h][1][n][b][row])
        else $fatal(1,"CPU14_FABRIC_REPLICA_DIVERGENCE");
  end
`endif
endmodule
/* verilator lint_on DECLFILENAME */

/* verilator lint_off DECLFILENAME */
`timescale 1ns/1ps
// Side-effect-free planning component. Does not alter live CPU15 state or
// handle the eventual reissue protocol; false means inclusive replay.
module cpu15_policy_repair_plan #(parameter int N=16)(
  input logic replay_i, root_value_mismatch_only_i, quiescent_i, competing_redirect_i,
  input logic [63:0] root_token_i,
  input logic [N-1:0] valid_i, head_i, pure_integer_i, unsafe_i,
  input logic [N-1:0][63:0] token_i,
  input logic [N-1:0][2:0] source_used_i,
  input logic [N-1:0][2:0][63:0] source_token_i,
  output logic selective_o,
  output logic [N-1:0] replay_mask_o, retain_mask_o
);
  logic [N-1:0] roots;
  logic [N-1:0][N-1:0] dependency;
  logic [N:0][N-1:0] scan;
  logic valid_window;
  logic [N-1:0][2:0] found;
  always_comb begin
    roots='0; dependency='0; scan='0;found='0;
    selective_o=0;replay_mask_o='0;retain_mask_o='0;
    valid_window=replay_i&&root_value_mismatch_only_i&&quiescent_i&&!competing_redirect_i&&root_token_i!=0;
    for(int entry=0;entry<N;entry++)begin
      if(head_i[entry]&&!valid_i[entry]) valid_window=0;
      if(valid_i[entry])begin
        if(token_i[entry]==root_token_i)roots[entry]=1;
        if(token_i[entry]==0||token_i[entry]<root_token_i||unsafe_i[entry])valid_window=0;
        if(token_i[entry]!=root_token_i&&!pure_integer_i[entry])valid_window=0;
        for(int x=entry+1;x<N;x++)
          if(valid_i[x]&&token_i[x]==token_i[entry])valid_window=0;
        for(int operand=0;operand<3;operand++)if(source_used_i[entry][operand])begin
          if(source_token_i[entry][operand]>=root_token_i)begin
            if(source_token_i[entry][operand]>=token_i[entry])valid_window=0;
            for(int x=0;x<N;x++)if(valid_i[x]&&source_token_i[entry][operand]==token_i[x])begin
              found[entry][operand]=1;dependency[entry][x]=1;
            end
            if(!found[entry][operand])valid_window=0;
          end
        end
      end
    end
    scan[0]=roots;
    // The owner graph is acyclic by token age; N expansions suffice even
    // when physical queue indices wrap or are not ordered by token age.
    for(int n=0;n<N;n++)begin
      scan[n+1]=scan[n];
      for(int entry=0;entry<N;entry++)
        if(|(dependency[entry]&scan[n]))scan[n+1][entry]=1;
    end
    selective_o=valid_window&&$onehot(roots)&&roots==head_i;
    replay_mask_o=selective_o?scan[N]:'0;
    retain_mask_o=selective_o?(valid_i&~scan[N]):'0;
  end
endmodule
/* verilator lint_on DECLFILENAME */
