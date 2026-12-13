`timescale 1ns/1ps
// One real ROB-head LD prediction. Completion, retirement and a revocable LSQ
// verdict remain separate events. The mirror below breaks ready/recovery loops.
module cpu15_replay_control #(
  parameter logic [63:0] HART_ID=0,
  parameter int WIDTH=6,PREDICTOR_ENTRIES=16,PREDICTOR_THRESHOLD=2
)(
  input logic clk_i,rst_ni,enable_i,table_flush_i,
  input logic[15:0] domain_i,
  input cpu15_integration_pkg::prediction_head_t head_i,
  input cpu15_integration_pkg::prediction_candidate_t memory_candidate_i,
  input cpu08_pkg::result_t memory_result_i,
  input logic memory_result_accepted_i,
  input logic order_valid_i,order_ok_i,input logic[63:0] order_token_i,
  input logic recover_valid_i,recover_inclusive_i,repair_ack_i,
  output logic repair_value_safe_o,
  output logic[63:0] repair_actual_o,
  input logic[63:0] recover_token_i,recover_pc_i,
  input cpu05_pkg::retire_t retire_i[WIDTH],input logic[63:0] retire_token_i[WIDTH],
  input cpu15_integration_pkg::training_observation_t training_i,
  input logic[31:0] use_count_i,
  output cpu15_integration_pkg::speculative_value_t value_offer_o,
  output logic query_valid_o,output logic[63:0] query_token_o,
  output logic retirement_allow_o,store_block_o,busy_o,
  output logic replay_valid_o,output logic[63:0] replay_token_o,replay_pc_o,
  output cpu15_integration_pkg::value_prediction_debug_t debug_o
);
  import cpu15_integration_pkg::*;
  logic active_q,actual_seen_q,actual_match_q,actual_fault_q;
  logic order_seen_q,order_legal_q,cancel_pending_q;
  value_prediction_owner_t owner_q;
  logic[63:0] pc_q,prediction_q,actual_q;
  logic retry_pending_q,retry_bound_q;
  logic[63:0] retry_pc_q,retry_token_q;
  logic[63:0] predictions_q,uses_q,validations_q,matches_q,mismatches_q;
  logic[63:0] order_failures_q,replays_q,trains_q;
  // The core reset is synchronous; the standalone tracker has an asynchronous
  // reset. Register that boundary so every required reset clock clears both,
  // and the tracker stays unavailable for one edge after core reset releases.
  logic tracker_reset_no;
  always_ff @(posedge clk_i)tracker_reset_no<=rst_ni;
  logic predictor_hit,predictor_valid,predictor_train_accepted;
  logic[63:0] predictor_value;logic[1:0] predictor_confidence;
  // Tag the extra lookup stage with the complete current head identity. This
  // also separates predictor training and tracker allocation combinationally.
  logic lookup_valid_q;
  value_prediction_owner_t lookup_owner_q;
  logic[63:0] lookup_value_q;
  logic[1:0] lookup_confidence_q;
  always_ff @(posedge clk_i)begin
    if(!rst_ni||table_flush_i)begin
      lookup_valid_q<=0;lookup_owner_q<='0;lookup_value_q<=0;lookup_confidence_q<=0;
    end else begin
      lookup_valid_q<=predictor_valid&&enable_i&&head_i.valid&&head_i.eligible;
      lookup_owner_q<=head_i.owner;lookup_value_q<=predictor_value;lookup_confidence_q<=predictor_confidence;
    end
  end
  logic alloc_valid,alloc_ready,admitted;
  logic value_valid,value_ready,value_accepted,value_rejected;
  logic order_valid,order_ready,order_accepted,order_rejected;
  logic commit_valid,commit_ready,tracker_store_allow;
  logic tracker_replay_valid,tracker_replay_ready,tracker_train_valid;
  value_prediction_owner_t replay_owner,replay_failed_owner,train_owner;
  logic[63:0] replay_age,tracker_replay_pc,train_pc,train_value;
  logic[15:0] train_domain;logic[1:0] replay_reason;logic tracker_live;
  logic offered_failure,order_failure,retiring_owner,recover_kills;
  logic retry_block,retry_bind,training_valid;

  // Visibility uses registered validation and raw negative offers, never
  // completion-ready or recovery-filtered live state.
  assign offered_failure=active_q&&!actual_seen_q&&memory_result_i.valid&&
    memory_result_i.token==owner_q.token&&
    (memory_result_i.fault||memory_result_i.value!=prediction_q);
  assign order_failure=active_q&&order_valid_i&&order_token_i==owner_q.token&&!order_ok_i;
  assign retirement_allow_o=!cancel_pending_q&&(!active_q||
    (actual_seen_q&&actual_match_q&&!actual_fault_q&&order_seen_q&&order_legal_q&&
     !offered_failure&&!order_failure));
  // New stores also stop on the admission edge. Already-held transport requests
  // are not withdrawn by this barrier.
  assign store_block_o=active_q||cancel_pending_q||admitted;
  assign busy_o=active_q||cancel_pending_q||tracker_live;
  assign query_valid_o=active_q;assign query_token_o=owner_q.token;
  assign recover_kills=active_q&&recover_valid_i&&
    (owner_q.token>recover_token_i||(recover_inclusive_i&&owner_q.token==recover_token_i));
  assign retry_block=retry_pending_q&&head_i.valid&&head_i.pc==retry_pc_q;
  assign retry_bind=retry_block&&!retry_bound_q;
  assign alloc_valid=enable_i&&head_i.valid&&head_i.eligible&&!head_i.done&&
    memory_candidate_i.valid&&memory_candidate_i.token==head_i.owner.token&&
    memory_candidate_i.pc==head_i.pc&&lookup_valid_q&&lookup_owner_q==head_i.owner&&
    !table_flush_i&&!active_q&&!cancel_pending_q&&
    !recover_valid_i&&!retry_block&&
    !(memory_result_i.valid&&memory_result_i.token==head_i.owner.token);
  assign admitted=alloc_valid&&alloc_ready;
  assign value_valid=active_q&&memory_result_accepted_i&&memory_result_i.valid&&
    memory_result_i.token==owner_q.token;
  assign order_valid=active_q&&order_valid_i&&order_token_i==owner_q.token&&
    (!order_seen_q||!order_ok_i);
  always_comb begin
    retiring_owner=0;
    for(int lane=0;lane<WIDTH;lane++)
      if(retire_i[lane].valid&&active_q&&retire_token_i[lane]==owner_q.token)retiring_owner=1;
  end
  assign commit_valid=retiring_owner;
  assign training_valid=training_i.valid&&
    (!active_q||training_i.token!=owner_q.token||tracker_train_valid);
  // Acknowledge only the actual accepted matching inclusive redirect.
  assign replay_valid_o=active_q&&tracker_replay_valid;
  assign replay_token_o=replay_owner.token;assign replay_pc_o=tracker_replay_pc;
  assign tracker_replay_ready=replay_valid_o&&(repair_ack_i||(recover_valid_i&&recover_inclusive_i&&
    recover_token_i==replay_owner.token&&recover_pc_i==tracker_replay_pc));
  assign repair_actual_o=actual_q;
  assign repair_value_safe_o=active_q&&replay_reason==2'd1&&actual_seen_q&&!actual_match_q&&!actual_fault_q&&
    !order_failure&&((order_seen_q&&order_legal_q)||(order_valid_i&&order_ok_i&&order_token_i==owner_q.token));
  always_comb begin
    value_offer_o='0;
    value_offer_o.valid=active_q&&enable_i&&!cancel_pending_q&&
      !offered_failure&&!order_failure&&(!actual_seen_q||actual_match_q)&&
      (!order_seen_q||order_legal_q)&&!actual_fault_q;
    value_offer_o.owner=owner_q;value_offer_o.pc=pc_q;value_offer_o.value=prediction_q;
  end
  cpu15_value_predictor #(.ENTRIES(PREDICTOR_ENTRIES),.CONF_BITS(2),.THRESHOLD(PREDICTOR_THRESHOLD)) predictor(
    .clk(clk_i),.rst_n(rst_ni),.enable_i,
    .lookup_valid_i(head_i.valid&&head_i.eligible),.lookup_pc_i(head_i.pc),
    .lookup_domain_i(head_i.owner.domain),.lookup_hit_o(predictor_hit),
    .predict_valid_o(predictor_valid),.predict_value_o(predictor_value),.confidence_o(predictor_confidence),
    .train_valid_i(training_valid),.train_committed_i(training_i.valid),
    .train_value_valid_i(training_i.valid),.train_order_valid_i(training_i.valid),
    .train_squashed_i(1'b0),.train_pc_i(training_i.pc),.train_domain_i(domain_i),
    .train_value_i(training_i.value),.train_accepted_o(predictor_train_accepted),
    .flush_all_i(table_flush_i),.flush_domain_valid_i(1'b0),.flush_domain_i(16'b0));
  cpu15_value_tracker #(.ENTRIES(1),.OWNER_W(PREDICTION_OWNER_W),.AGE_W(64)) tracker(
    .clk(clk_i),.rst_n(tracker_reset_no),.flush_i(cancel_pending_q),
    .alloc_valid_i(alloc_valid),.alloc_ready_o(alloc_ready),.alloc_owner_i(head_i.owner),
    .alloc_age_i(head_i.owner.token),.alloc_pc_i(head_i.pc),.alloc_domain_i(head_i.owner.domain),
    .alloc_prediction_i(lookup_value_q),
    .value_valid_i(value_valid),.value_ready_o(value_ready),.value_owner_i(owner_q),
    .value_data_i(memory_result_i.value),.value_fault_i(memory_result_i.fault),
    .value_accepted_o(value_accepted),.value_rejected_o(value_rejected),
    .order_valid_i(order_valid),.order_ready_o(order_ready),.order_owner_i(owner_q),
    .order_ok_i(order_ok_i),.order_accepted_o(order_accepted),.order_rejected_o(order_rejected),
    .commit_valid_i(commit_valid),.commit_ready_o(commit_ready),.commit_owner_i(owner_q),
    .store_age_i(64'hffff_ffff_ffff_ffff),.store_allow_o(tracker_store_allow),
    .replay_valid_o(tracker_replay_valid),.replay_ready_i(tracker_replay_ready),
    .replay_restart_owner_o(replay_owner),.replay_restart_age_o(replay_age),
    .replay_restart_pc_o(tracker_replay_pc),.replay_failed_owner_o(replay_failed_owner),
    .replay_reason_o(replay_reason),.train_valid_o(tracker_train_valid),
    .train_owner_o(train_owner),.train_pc_o(train_pc),.train_domain_o(train_domain),
    .train_value_o(train_value),.live_count_o(tracker_live));
  always_comb begin
    debug_o='0;debug_o.active=active_q;debug_o.admitted=admitted;
    debug_o.lookup_hit=predictor_hit;debug_o.prediction_eligible=predictor_valid;
    debug_o.owner=active_q?owner_q:head_i.owner;debug_o.pc=active_q?pc_q:head_i.pc;
    debug_o.predicted_value=active_q?prediction_q:(admitted?lookup_value_q:predictor_value);
    debug_o.actual_value=value_accepted?memory_result_i.value:actual_q;
    debug_o.actual_validated=value_accepted;
    debug_o.actual_match=value_accepted?(memory_result_i.value==prediction_q&&!memory_result_i.fault):actual_match_q;
    debug_o.actual_fault=value_accepted?memory_result_i.fault:actual_fault_q;
    debug_o.order_validated=order_accepted&&order_ok_i;debug_o.order_revoked=order_accepted&&!order_ok_i;
    debug_o.replay_requested=replay_valid_o;debug_o.replay_accepted=tracker_replay_ready;
    debug_o.retirement_blocked=active_q&&head_i.done&&!retirement_allow_o;
    debug_o.store_blocked=store_block_o;debug_o.trained=predictor_train_accepted;
    debug_o.train_token=training_i.token;debug_o.train_pc=training_i.pc;debug_o.train_value=training_i.value;
    debug_o.retry_suppressed=retry_bind;
    debug_o.tracker_commit=commit_valid&&commit_ready;debug_o.tracker_train=tracker_train_valid;
    debug_o.confidence=admitted?lookup_confidence_q:predictor_confidence;debug_o.replay_reason=replay_reason;
    debug_o.predictions=predictions_q;debug_o.uses=uses_q;debug_o.validations=validations_q;
    debug_o.matched_values=matches_q;debug_o.mismatches=mismatches_q;debug_o.order_failures=order_failures_q;
    debug_o.replays=replays_q;debug_o.trains=trains_q;
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      active_q<=0;actual_seen_q<=0;actual_match_q<=0;actual_fault_q<=0;
      order_seen_q<=0;order_legal_q<=0;cancel_pending_q<=0;
      owner_q<='0;pc_q<=0;prediction_q<=0;actual_q<=0;
      retry_pending_q<=0;retry_bound_q<=0;retry_pc_q<=0;retry_token_q<=0;
      predictions_q<=0;uses_q<=0;validations_q<=0;matches_q<=0;mismatches_q<=0;
      order_failures_q<=0;replays_q<=0;trains_q<=0;
    end else begin
      cancel_pending_q<=0;uses_q<=uses_q+64'(use_count_i);
      if(predictor_train_accepted)trains_q<=trains_q+1;
      if(admitted)begin
        active_q<=1;owner_q<=head_i.owner;pc_q<=head_i.pc;prediction_q<=lookup_value_q;
        actual_seen_q<=0;actual_match_q<=0;actual_fault_q<=0;actual_q<=0;
        order_seen_q<=0;order_legal_q<=0;predictions_q<=predictions_q+1;
      end
      if(value_accepted)begin
        actual_seen_q<=1;actual_q<=memory_result_i.value;actual_fault_q<=memory_result_i.fault;
        actual_match_q<=memory_result_i.value==prediction_q&&!memory_result_i.fault;
        validations_q<=validations_q+1;
        if(memory_result_i.value==prediction_q&&!memory_result_i.fault)matches_q<=matches_q+1;
        else mismatches_q<=mismatches_q+1;
      end
      if(order_accepted)begin
        order_seen_q<=1;order_legal_q<=order_ok_i;
        if(!order_ok_i)order_failures_q<=order_failures_q+1;
      end
      if(commit_valid&&commit_ready)active_q<=0;
      if(recover_kills)begin
        active_q<=0;
        // Registered cancellation avoids replay/recovery/flush feedback.
        if(!tracker_replay_ready)cancel_pending_q<=1;
      end
      if(tracker_replay_ready)begin
        active_q<=0;retry_pending_q<=!repair_ack_i;retry_bound_q<=0;
        retry_pc_q<=pc_q;retry_token_q<=0;replays_q<=replays_q+1;
      end
      if(retry_bind)begin retry_bound_q<=1;retry_token_q<=head_i.owner.token;end
      if(retry_bound_q&&recover_valid_i&&
         (retry_token_q>recover_token_i||(recover_inclusive_i&&retry_token_q==recover_token_i)))
        retry_bound_q<=0;
      for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid&&retry_pending_q&&
          ((retry_bound_q&&retire_token_i[lane]==retry_token_q)||
           (retry_bind&&retire_token_i[lane]==head_i.owner.token)))begin
        retry_pending_q<=0;retry_bound_q<=0;
      end
`ifndef SYNTHESIS
      assert(!commit_valid||commit_ready)else $fatal(1,"CPU15_REAL_RETIRE_WITHOUT_VALIDATION");
      assert(!tracker_train_valid||(training_i.valid&&training_i.token==owner_q.token&&
        train_owner==owner_q&&train_pc==training_i.pc&&train_domain==owner_q.domain&&
        train_value==training_i.value))else $fatal(1,"CPU15_REAL_TRAIN_BINDING");
      assert(!admitted||(head_i.owner.generation==head_i.owner.token&&
        head_i.owner.hart==HART_ID&&head_i.owner.domain==domain_i))else $fatal(1,"CPU15_OWNER_SCOPE");
      assert(!(value_valid&&value_accepted)||value_ready)else $fatal(1,"CPU15_ACTUAL_HANDSHAKE");
      assert(!(order_valid&&order_accepted)||order_ready)else $fatal(1,"CPU15_ORDER_HANDSHAKE");
      assert(!active_q||!tracker_store_allow)else $fatal(1,"CPU15_STORE_BARRIER");
      assert(!tracker_replay_ready||(replay_owner==owner_q&&replay_failed_owner==owner_q&&
        replay_age==owner_q.token))else $fatal(1,"CPU15_REPLAY_OWNER_BINDING");
`endif
    end
  end
  logic unused_observation;
  assign unused_observation=^{value_rejected,order_rejected,memory_candidate_i.pa,memory_result_i};
endmodule
