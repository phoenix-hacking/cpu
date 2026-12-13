`timescale 1ns/1ps
`default_nettype none
// Standalone runahead epoch/checkpoint control. See verification/runahead/contract.md.
module cpu15_runahead_controller #(
  parameter int OWNER_W = 128,
  parameter int PC_W = 64,
  parameter int IMAGE_W = 256,
  parameter int EXP_SLOTS = 2
) (
  input logic clk, rst_n,
  input logic enable_i, entry_valid_i,
  input logic entry_at_head_i, entry_long_latency_i,
  input logic entry_restartable_i, entry_domain_ok_i,
  input logic [OWNER_W-1:0] entry_owner_i,
  input logic [PC_W-1:0] entry_pc_i,
  output logic entry_ready_o,
  input logic cancel_i, warm_reset_i, budget_stop_i,
  output logic warm_reset_done_o,
  output logic checkpoint_valid_o,
  input logic checkpoint_ready_i,
  output logic [OWNER_W-1:0] checkpoint_owner_o,
  input logic [IMAGE_W-1:0] committed_image_i,
  input logic checkpoint_ack_valid_i,
  output logic checkpoint_ack_ready_o,
  input logic [OWNER_W-1:0] checkpoint_ack_owner_i,
  output logic checkpoint_ack_accepted_o, checkpoint_ack_rejected_o,
  input logic trigger_valid_i,
  output logic trigger_ready_o,
  input logic [OWNER_W-1:0] trigger_owner_i,
  output logic trigger_accepted_o, trigger_rejected_o,
  input logic response_allow_i,
  input logic explore_valid_i,
  output logic explore_ready_o,
  input logic [OWNER_W-1:0] explore_owner_i,
  input logic response_valid_i,
  output logic response_ready_o,
  input logic [OWNER_W-1:0] response_owner_i,
  output logic response_accepted_o, response_rejected_o,
  input logic pseudo_valid_i,
  output logic pseudo_ready_o, pseudo_accepted_o,
  output logic restore_valid_o,
  input logic restore_ready_i,
  output logic [OWNER_W-1:0] restore_owner_o,
  output logic [PC_W-1:0] restore_pc_o,
  output logic [IMAGE_W-1:0] restore_image_o,
  output logic normal_retire_allow_o, architectural_store_allow_o,
  output logic epoch_clear_o,
  output logic [2:0] state_o, exit_reason_o,
  output logic [$clog2(EXP_SLOTS+1)-1:0] outstanding_o
);
  localparam logic [2:0] NORMAL=0, ENTRY=1, EXPLORE=2, DRAIN=3, RESTORE=4;
  localparam logic [2:0] NONE=0, TRIGGER=1, BUDGET=2, CANCEL=3, RESET=4;
  logic [2:0] state_q, reason_q, reason_now;
  logic [OWNER_W-1:0] owner_q;
  logic [PC_W-1:0] pc_q;
  logic [IMAGE_W-1:0] image_q;
  logic checkpoint_sent_q, trigger_seen_q, reset_pending_q;
  logic live_q [EXP_SLOTS];
  logic [OWNER_W-1:0] request_owner_q [EXP_SLOTS];
  logic eligible, candidate_return, stop_now, duplicate, response_new;
  int free_index, response_index;

`ifndef SYNTHESIS
  initial begin
    if (OWNER_W<1 || PC_W<1 || IMAGE_W<1 || EXP_SLOTS<1)
      $fatal(1,"CPU15_RA_CONTROLLER_PARAMETERS");
  end
`endif

  always_comb begin
    state_o=state_q; exit_reason_o=reason_q;
    outstanding_o='0; free_index=-1; response_index=-1; duplicate=0;
    for (int i=0;i<EXP_SLOTS;i++) begin
      if (live_q[i]) begin
        outstanding_o=outstanding_o+1'b1;
        if (request_owner_q[i]==response_owner_i) response_index=i;
        if (request_owner_q[i]==explore_owner_i) duplicate=1;
      end else if (free_index<0) free_index=i;
    end
    eligible=enable_i && entry_at_head_i && entry_long_latency_i &&
             entry_restartable_i && entry_domain_ok_i;
    trigger_ready_o=rst_n && response_allow_i;
    candidate_return=state_q==NORMAL && entry_valid_i && eligible &&
                     trigger_owner_i==entry_owner_i;
    trigger_accepted_o=trigger_valid_i && trigger_ready_o &&
      (candidate_return || (state_q!=NORMAL && !trigger_seen_q && trigger_owner_i==owner_q));
    trigger_rejected_o=trigger_valid_i && trigger_ready_o && !trigger_accepted_o;
    reason_now=NONE;
    if (trigger_accepted_o) reason_now=TRIGGER;
    if (budget_stop_i) reason_now=BUDGET;
    if (cancel_i) reason_now=CANCEL;
    if (warm_reset_i) reason_now=RESET;
    stop_now=reason_now!=NONE;
    entry_ready_o=rst_n && state_q==NORMAL && eligible && !cancel_i &&
                  !warm_reset_i && !budget_stop_i && !trigger_accepted_o;
    checkpoint_valid_o=rst_n && state_q==ENTRY && !checkpoint_sent_q;
    checkpoint_owner_o=owner_q;
    checkpoint_ack_ready_o=rst_n && response_allow_i;
    checkpoint_ack_accepted_o=checkpoint_ack_valid_i && checkpoint_ack_ready_o &&
      state_q==ENTRY && (checkpoint_sent_q || (checkpoint_valid_o && checkpoint_ready_i)) &&
      checkpoint_ack_owner_i==owner_q;
    checkpoint_ack_rejected_o=checkpoint_ack_valid_i && checkpoint_ack_ready_o &&
                              !checkpoint_ack_accepted_o;
    explore_ready_o=rst_n && state_q==EXPLORE && !stop_now && free_index>=0 && !duplicate;
    response_new=response_index<0 && explore_valid_i && explore_ready_o &&
                 response_owner_i==explore_owner_i;
    if (response_new) response_index=free_index;
    response_ready_o=rst_n && response_allow_i;
    response_accepted_o=response_valid_i && response_ready_o && response_index>=0;
    response_rejected_o=response_valid_i && response_ready_o && !response_accepted_o;
    pseudo_ready_o=rst_n && state_q==EXPLORE && !stop_now;
    pseudo_accepted_o=pseudo_valid_i && pseudo_ready_o;
    restore_valid_o=rst_n && state_q==RESTORE;
    restore_owner_o=owner_q; restore_pc_o=pc_q; restore_image_o=image_q;
    normal_retire_allow_o=rst_n && state_q==NORMAL && !warm_reset_i && !cancel_i &&
                          !(entry_valid_i && entry_ready_o);
    architectural_store_allow_o=normal_retire_allow_o;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q<=NORMAL; reason_q<=NONE; owner_q<='0; pc_q<='0; image_q<='0;
      checkpoint_sent_q<=0; trigger_seen_q<=0; reset_pending_q<=0;
      epoch_clear_o<=0; warm_reset_done_o<=0;
      for (int i=0;i<EXP_SLOTS;i++) begin live_q[i]<=0; request_owner_q[i]<='0; end
    end else begin
      epoch_clear_o<=0; warm_reset_done_o<=0;
      if (explore_valid_i && explore_ready_o) begin
        live_q[free_index]<=1; request_owner_q[free_index]<=explore_owner_i;
      end
      // A zero-latency completion may terminate a newly admitted request.
      if (response_accepted_o) live_q[response_index]<=0;
      if (state_q!=NORMAL) begin
        if (trigger_accepted_o) trigger_seen_q<=1;
        if (warm_reset_i) reset_pending_q<=1;
        if (state_q!=RESTORE && reason_now>reason_q) reason_q<=reason_now;
      end
      case (state_q)
        NORMAL: begin
          if (warm_reset_i) begin warm_reset_done_o<=1; epoch_clear_o<=1; end
          if (entry_valid_i && entry_ready_o) begin
            state_q<=ENTRY; owner_q<=entry_owner_i; pc_q<=entry_pc_i;
            checkpoint_sent_q<=0; trigger_seen_q<=0; reset_pending_q<=0;
            reason_q<=NONE; epoch_clear_o<=1;
          end
        end
        ENTRY: begin
          if (checkpoint_valid_o && checkpoint_ready_i) begin
            checkpoint_sent_q<=1; image_q<=committed_image_i;
          end
          // Mutation anchor: exploration requires an accepted tagged checkpoint acknowledgement.
          if (checkpoint_ack_accepted_o) begin
            if (stop_now || reason_q!=NONE) state_q<=DRAIN;
            else state_q<=EXPLORE;
          end
        end
        EXPLORE: if (stop_now) state_q<=DRAIN;
        DRAIN: if (outstanding_o=='0) state_q<=RESTORE;
        RESTORE: if (restore_valid_o && restore_ready_i) begin
          state_q<=NORMAL; checkpoint_sent_q<=0; epoch_clear_o<=1;
          warm_reset_done_o<=reset_pending_q || warm_reset_i;
          reset_pending_q<=0; trigger_seen_q<=0;
        end
        default: state_q<=NORMAL;
      endcase
    end
  end
endmodule
`default_nettype wire
