from pathlib import Path
import sys
r=Path('cores/cpu15/rtl/policy_integrated')
out=Path(sys.argv[1]).resolve()
def one(s,a,b):
 if s.count(a)!=1: raise ValueError(a)
 return s.replace(a,b,1)
pred=(r/'cpu15_policy_prediction_control.sv').read_text().replace('module cpu15_policy_prediction_control','module cpu15_selective_prediction_control',1)
pred=one(pred,'  input logic recover_valid_i,recover_inclusive_i,','  input logic recover_valid_i,recover_inclusive_i,repair_ack_i,\n  output logic repair_value_safe_o,\n  output logic[63:0] repair_actual_o,')
pred=one(pred,'assign tracker_replay_ready=replay_valid_o&&recover_valid_i&&recover_inclusive_i&&\n    recover_token_i==replay_owner.token&&recover_pc_i==tracker_replay_pc;', '''assign tracker_replay_ready=replay_valid_o&&(repair_ack_i||(recover_valid_i&&recover_inclusive_i&&
    recover_token_i==replay_owner.token&&recover_pc_i==tracker_replay_pc));
  assign repair_actual_o=actual_q;
  assign repair_value_safe_o=active_q&&replay_reason==2'd1&&actual_seen_q&&!actual_match_q&&!actual_fault_q&&
    !order_failure&&((order_seen_q&&order_legal_q)||(order_valid_i&&order_ok_i&&order_token_i==owner_q.token));''')
pred=one(pred,"active_q<=0;retry_pending_q<=1;retry_bound_q<=0;","active_q<=0;retry_pending_q<=!repair_ack_i;retry_bound_q<=0;")
(out/'cpu15_selective_prediction_control.sv').write_text(pred)
b=(r/'cpu15_policy_backend.sv').read_text().replace('module cpu15_policy_backend','module cpu15_selective_policy_backend',1).replace('  cpu15_policy_prediction_control #','  cpu15_selective_prediction_control #',1)
b=one(b,'  input logic predictive_enable_i,','  input logic predictive_enable_i,selective_context_ok_i,')
b=one(b,'  logic value_scope_enable,value_retirement_allow,value_replay_valid;','''  logic value_scope_enable,value_retirement_allow,value_replay_valid;
  logic selective_fire,selective_wait,selective_eligible,repair_value_safe,repair_root_ready,repair_settled,repair_plan;
  logic [2:0] repair_deferral_q;
  logic[63:0] repair_actual;
  logic [ENTRIES-1:0] repair_valid,repair_head,repair_pure,repair_unsafe,repair_mask,repair_retain;
  logic [ENTRIES-1:0][63:0] repair_token;
  logic [ENTRIES-1:0][2:0] repair_used;
  logic [ENTRIES-1:0][2:0][63:0] repair_sources;''')
b=one(b,'    .recover_valid_i(value_recover_valid_i),.recover_inclusive_i(value_recover_inclusive_i),',
'''    .recover_valid_i(value_recover_valid_i),.recover_inclusive_i(value_recover_inclusive_i),
    .repair_ack_i(selective_fire),.repair_value_safe_o(repair_value_safe),.repair_actual_o(repair_actual),''')
# Reacquire affected operands, not just issue state. A replay with the same
# consumer token would otherwise reuse captured (possibly predicted) values.
f=(r.parent/'runahead_integrated/cpu15_runahead_operand_fabric.sv').read_text().replace(
 'module cpu15_runahead_operand_fabric','module cpu15_selective_operand_fabric',1)
f=one(f,'  input logic flush_i,recover_i,recover_inclusive_i,',
 '  input logic flush_i,recover_i,recover_inclusive_i,\n  input logic[ENTRIES-1:0] refetch_i,')
f=one(f,'same_owner=active&&consumer_q[e].valid&&',
 'same_owner=active&&!refetch_i[e]&&consumer_q[e].valid&&')
f=one(f,'if(predictive_enable_i&&rst_ni&&consumer_i[entry_index].valid&&',
 'if(predictive_enable_i&&rst_ni&&!refetch_i[entry_index]&&consumer_i[entry_index].valid&&')
(out/'cpu15_selective_operand_fabric.sv').write_text(f)
b=one(b,'  cpu15_runahead_operand_fabric #','  cpu15_selective_operand_fabric #')
b=one(b,'    .source_ready_o(delivery_ready),.source_value_o(delivery_value),.snapshot_o(delivery_snapshot),',
 '    .refetch_i((repair_mask&~repair_head)&{ENTRIES{selective_fire}}),\n'
 '    .source_ready_o(delivery_ready),.source_value_o(delivery_value),.snapshot_o(delivery_snapshot),')
anchor='  always_comb begin : recovery_outputs'
src='''  always_comb begin : selective_inputs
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
  cpu15_selective_replay_plan #(.N(ENTRIES)) bounded_plan(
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
'''
b=one(b,anchor,src+anchor)
b=one(b,'if(replay_live)begin redirect_valid_o=1;redirect_pc_o=effective_replay_pc;','if(replay_live&&!selective_fire&&!selective_wait)begin redirect_valid_o=1;redirect_pc_o=effective_replay_pc;')
b=one(b,'    if(recover&&!flush_i&&!retire_flush)begin','''    if(selective_fire)begin
      for(int i=0;i<ENTRIES;i++)if(repair_mask[i]&&!repair_head[i])begin
        queue_d[i].issued=0;queue_d[i].reserved=0;queue_d[i].done=0;queue_d[i].metadata='0;
        if(queue_d[i].destination_valid)
          integer_busy_d[int'(queue_d[i].destination_physical)]=1;
      end
    end
    if(recover&&!flush_i&&!retire_flush)begin''')
b=one(b,'    if(!recover)begin\n      // Select one complete','    if(!recover&&!selective_fire&&!selective_wait)begin\n      // Select one complete')
(out/'cpu15_selective_policy_backend.sv').write_text(b)
c=(r/'cpu15_policy_core.sv').read_text().replace('module cpu15_policy_core','module cpu15_selective_policy_core',1).replace('  cpu15_policy_backend #','  cpu15_selective_policy_backend #',1)
c=one(c,'    .clk_i,.rst_ni(core_reset_no),.predictive_enable_i,.prediction_o,','    .clk_i,.rst_ni(core_reset_no),.predictive_enable_i,\n    .selective_context_ok_i(!irq_pending&&!ra_barrier&&!admission_stop_o),.prediction_o,')
(out/'cpu15_selective_policy_core.sv').write_text(c)
