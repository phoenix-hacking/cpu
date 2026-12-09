`timescale 1ns/1ps
// Public-event history, keyed by abstract owners rather than DUT ledger slots.
module cpu15_formal_runahead_controller (
  input logic clk,
  input logic enable_i, request_entry_i, entry_at_head_i, entry_long_latency_i,
  input logic entry_restartable_i, entry_domain_ok_i,
  input logic [3:0] entry_pc_i,
  input logic cancel_i, warm_reset_i, budget_stop_i,
  input logic checkpoint_ready_i,
  input logic [7:0] committed_image_i,
  input logic checkpoint_ack_valid_i,
  input logic [2:0] checkpoint_ack_owner_i,
  input logic trigger_valid_i,
  input logic [2:0] trigger_owner_i,
  input logic response_allow_i, request_explore_i, response_valid_i,
  input logic [2:0] response_owner_i,
  input logic pseudo_valid_i, restore_ready_i,
  output logic [7:0] formal_seen=0
);
  logic [4:0] cycle=0;
  wire rst_n=cycle!=0;
  logic [3:0] next_entry=1, next_request=1;
  wire entry_valid=request_entry_i && next_entry<8;
  wire [2:0] entry_owner=next_entry[2:0];
  wire explore_valid=request_explore_i && next_request<8;
  wire [2:0] explore_owner=next_request[2:0];
  always_ff @(posedge clk) if(cycle!=31)cycle<=cycle+1'b1;

  logic entry_ready,warm_reset_done,checkpoint_valid,checkpoint_ack_ready;
  logic checkpoint_ack_accepted,checkpoint_ack_rejected,trigger_ready;
  logic trigger_accepted,trigger_rejected,explore_ready,response_ready;
  logic response_accepted,response_rejected,pseudo_ready,pseudo_accepted;
  logic restore_valid,normal_retire_allow,architectural_store_allow,epoch_clear;
  logic [2:0] checkpoint_owner,restore_owner,state,exit_reason;
  logic [3:0] restore_pc;
  logic [7:0] restore_image;
  logic [1:0] outstanding;
  cpu15_runahead_controller #(.OWNER_W(3),.PC_W(4),.IMAGE_W(8),.EXP_SLOTS(2)) dut(
    .clk,.rst_n,.enable_i,.entry_valid_i(entry_valid),.entry_at_head_i,
    .entry_long_latency_i,.entry_restartable_i,.entry_domain_ok_i,
    .entry_owner_i(entry_owner),.entry_pc_i,.entry_ready_o(entry_ready),
    .cancel_i,.warm_reset_i,.budget_stop_i,.warm_reset_done_o(warm_reset_done),
    .checkpoint_valid_o(checkpoint_valid),.checkpoint_ready_i,
    .checkpoint_owner_o(checkpoint_owner),.committed_image_i,
    .checkpoint_ack_valid_i,.checkpoint_ack_ready_o(checkpoint_ack_ready),
    .checkpoint_ack_owner_i,.checkpoint_ack_accepted_o(checkpoint_ack_accepted),
    .checkpoint_ack_rejected_o(checkpoint_ack_rejected),.trigger_valid_i,
    .trigger_ready_o(trigger_ready),.trigger_owner_i,
    .trigger_accepted_o(trigger_accepted),.trigger_rejected_o(trigger_rejected),
    .response_allow_i,.explore_valid_i(explore_valid),.explore_ready_o(explore_ready),
    .explore_owner_i(explore_owner),.response_valid_i,.response_ready_o(response_ready),
    .response_owner_i,.response_accepted_o(response_accepted),
    .response_rejected_o(response_rejected),.pseudo_valid_i,
    .pseudo_ready_o(pseudo_ready),.pseudo_accepted_o(pseudo_accepted),
    .restore_valid_o(restore_valid),.restore_ready_i,.restore_owner_o(restore_owner),
    .restore_pc_o(restore_pc),.restore_image_o(restore_image),
    .normal_retire_allow_o(normal_retire_allow),
    .architectural_store_allow_o(architectural_store_allow),
    .epoch_clear_o(epoch_clear),.state_o(state),.exit_reason_o(exit_reason),
    .outstanding_o(outstanding)
  );

  logic entry_live,captured,acknowledged,trigger_seen;
  logic [2:0] saved_owner;
  logic [3:0] saved_pc;
  logic [7:0] saved_image;
  logic [7:0] live,terminated;
  logic cancel_seen,warm_episode;
  logic restore_held=0;
  logic entry_fire,checkpoint_fire,explore_fire,restore_fire;
  logic expected_ack,expected_response,expected_trigger,stop_now,eligible;
  integer population;
  logic [7:0] goals;
  always_comb begin
    entry_fire=entry_valid&&entry_ready;
    checkpoint_fire=checkpoint_valid&&checkpoint_ready_i;
    explore_fire=explore_valid&&explore_ready;
    restore_fire=restore_valid&&restore_ready_i;
    eligible=enable_i&&entry_at_head_i&&entry_long_latency_i&&entry_restartable_i&&entry_domain_ok_i;
    population=0;
    for(int owner=0;owner<8;owner++)if(live[owner])population++;
    expected_ack=checkpoint_ack_valid_i&&response_allow_i&&state==1&&entry_live&&!acknowledged&&
      (captured||checkpoint_fire)&&checkpoint_ack_owner_i==saved_owner;
    expected_response=response_valid_i&&response_allow_i&&
      (live[response_owner_i]||(explore_fire&&response_owner_i==explore_owner));
    expected_trigger=trigger_valid_i&&response_allow_i&&
      ((entry_live&&!trigger_seen&&trigger_owner_i==saved_owner)||
       (!entry_live&&entry_valid&&eligible&&trigger_owner_i==entry_owner));
    stop_now=cancel_i||warm_reset_i||budget_stop_i||expected_trigger;
    goals[0]=pseudo_accepted&&acknowledged;
    goals[1]=restore_fire&&saved_image!=committed_image_i;
    goals[2]=state==3&&population!=0&&cancel_seen&&!response_allow_i;
    goals[3]=warm_reset_done&&warm_episode;
    goals[4]=checkpoint_fire&&checkpoint_ack_accepted;
    goals[5]=captured&&!acknowledged&&checkpoint_ack_valid_i&&response_allow_i&&
      checkpoint_ack_owner_i!=saved_owner&&checkpoint_ack_rejected;
    goals[6]=population!=0&&response_rejected&&terminated[response_owner_i];
    goals[7]=restore_valid&&!restore_ready_i&&restore_held;
  end
  always_ff @(posedge clk) begin
    restore_held<=rst_n&&restore_valid&&!restore_ready_i;
    if(entry_fire)next_entry<=next_entry+1'b1;
    if(explore_fire)next_request<=next_request+1'b1;
    if(!rst_n)begin
      entry_live<=0;captured<=0;acknowledged<=0;trigger_seen<=0;
      saved_owner<=0;saved_pc<=0;saved_image<=0;live<=0;terminated<=0;
      cancel_seen<=0;warm_episode<=0;
    end else begin
      if(entry_fire)begin
        entry_live<=1;captured<=0;acknowledged<=0;trigger_seen<=0;
        saved_owner<=entry_owner;saved_pc<=entry_pc_i;cancel_seen<=0;warm_episode<=0;
      end
      if(checkpoint_fire)begin captured<=1;saved_image<=committed_image_i;end
      if(expected_ack)acknowledged<=1;
      if(entry_live&&expected_trigger)trigger_seen<=1;
      if(entry_live&&cancel_i)cancel_seen<=1;
      if(entry_live&&warm_reset_i)warm_episode<=1;
      if(explore_fire)live[explore_owner]<=1;
      if(expected_response)begin live[response_owner_i]<=0;terminated[response_owner_i]<=1;end
      if(restore_fire)entry_live<=0;

      // This history is intentionally not the controller state machine.
      formal_checkpoint_gate: assert(state<2||(entry_live&&captured&&acknowledged));
      formal_permission: assert(normal_retire_allow==architectural_store_allow&&
        (!(entry_live||entry_fire)||(!normal_retire_allow&&!architectural_store_allow)));
      formal_entry_eligibility: assert(!entry_fire||(eligible&&!stop_now&&state==0));
      formal_checkpoint_identity: assert(!checkpoint_valid||
        (entry_live&&!captured&&checkpoint_owner==saved_owner));
      formal_ack_identity: assert(checkpoint_ack_ready==response_allow_i&&
        checkpoint_ack_accepted==expected_ack&&
        checkpoint_ack_rejected==(checkpoint_ack_valid_i&&response_allow_i&&!expected_ack));
      formal_population: assert(int'(outstanding)==population&&population<=2);
      formal_response_identity: assert(response_ready==response_allow_i&&
        response_accepted==expected_response&&
        response_rejected==(response_valid_i&&response_allow_i&&!expected_response));
      formal_trigger_identity: assert(trigger_ready==response_allow_i&&
        trigger_accepted==expected_trigger&&
        trigger_rejected==(trigger_valid_i&&response_allow_i&&!expected_trigger));
      formal_restore_snapshot: assert(!restore_valid||
        (entry_live&&captured&&acknowledged&&population==0&&
         {restore_owner,restore_pc,restore_image}=={saved_owner,saved_pc,saved_image}));
      formal_stop_gate: assert(!stop_now||(!explore_ready&&!pseudo_ready&&!pseudo_accepted));
      formal_warm_completion: assert(!warm_reset_done||(!entry_live&&population==0));
      if(cycle>1&&$past(checkpoint_valid&&!checkpoint_ready_i))
        formal_held_checkpoint: assert(checkpoint_valid&&checkpoint_owner==$past(checkpoint_owner));
      if(cycle>1&&$past(restore_valid&&!restore_ready_i))
        formal_held_restore: assert(restore_valid&&
          {restore_owner,restore_pc,restore_image}==$past({restore_owner,restore_pc,restore_image}));
      formal_seen<=formal_seen|goals;
      cover_exploration: cover(goals[0]);
      cover_snapshot_restore: cover(goals[1]);
      cover_cancel_draining: cover(goals[2]);
      cover_warm_restored: cover(goals[3]);
      cover_same_edge_checkpoint: cover(goals[4]);
      cover_wrong_checkpoint_owner: cover(goals[5]);
      cover_stale_response: cover(goals[6]);
      cover_held_restore: cover(goals[7]);
    end
  end
endmodule
