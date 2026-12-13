`timescale 1ns/1ps
`default_nettype none
// Admission ledger: slot 0 trigger, slot 1 demand, remaining slots exploration.
// A grant transfers an obligation to the external memory adapter, not an AXI offer.
module cpu15_runahead_credits #(
  parameter int EXP_SLOTS=2, OWNER_W=128
) (
  input logic clk, rst_n, explore_enable_i, cancel_explore_i, cancel_all_i,
  input logic trigger_valid_i, demand_valid_i, explore_valid_i,
  input logic [OWNER_W-1:0] trigger_owner_i, demand_owner_i, explore_owner_i,
  output logic trigger_ready_o, demand_ready_o, explore_ready_o,
  output logic admission_valid_o,
  output logic [1:0] admission_class_o,
  output logic [OWNER_W-1:0] admission_owner_o,
  input logic response_valid_i, response_allow_i,
  input logic [OWNER_W-1:0] response_owner_i,
  output logic response_ready_o, response_accepted_o, response_rejected_o,
  output logic response_killed_o,
  output logic [1:0] response_class_o,
  output logic [$clog2(EXP_SLOTS+3)-1:0] outstanding_o,
  output logic [$clog2(EXP_SLOTS+1)-1:0] exploration_outstanding_o,
  output logic trigger_credit_free_o, demand_credit_free_o
);
  localparam int TOTAL=EXP_SLOTS+2;
  logic valid_q[TOTAL], killed_q[TOTAL];
  logic [OWNER_W-1:0] owner_q[TOTAL];
  logic prefer_demand_q,duplicate_trigger,duplicate_demand,duplicate_explore;
  logic eligible_trigger,eligible_demand,eligible_explore;
  logic response_new;
  int free_explore,chosen,response_index;
`ifndef SYNTHESIS
  initial if (EXP_SLOTS<1 || OWNER_W<1) $fatal(1,"CPU15_RA_CREDITS_PARAMETERS");
`endif
  always_comb begin
    outstanding_o='0; exploration_outstanding_o='0;
    duplicate_trigger=0; duplicate_demand=0; duplicate_explore=0;
    free_explore=-1; chosen=-1; response_index=-1;
    for (int i=0;i<TOTAL;i++) begin
      if (valid_q[i]) begin
        outstanding_o=outstanding_o+1'b1;
        if (i>=2) exploration_outstanding_o=exploration_outstanding_o+1'b1;
        if (owner_q[i]==trigger_owner_i) duplicate_trigger=1;
        if (owner_q[i]==demand_owner_i) duplicate_demand=1;
        if (owner_q[i]==explore_owner_i) duplicate_explore=1;
        if (owner_q[i]==response_owner_i) response_index=i;
      end
      // Mutation anchor: exploration cannot consume either reserved class slot.
      if (!valid_q[i] && (i >= 2) && free_explore<0) free_explore=i;
    end
    eligible_trigger=rst_n && !cancel_all_i && trigger_valid_i && !valid_q[0] && !duplicate_trigger;
    eligible_demand=rst_n && !cancel_all_i && demand_valid_i && !valid_q[1] && !duplicate_demand;
    eligible_explore=rst_n && !cancel_all_i && !cancel_explore_i && explore_enable_i &&
                     explore_valid_i && free_explore>=0 && !duplicate_explore;
    if (eligible_trigger && eligible_demand) chosen=prefer_demand_q?1:0;
    else if (eligible_trigger) chosen=0;
    else if (eligible_demand) chosen=1;
    else if (eligible_explore) chosen=free_explore;
    trigger_ready_o=chosen==0; demand_ready_o=chosen==1; explore_ready_o=chosen>=2;
    admission_valid_o=chosen>=0;
    admission_class_o=(chosen==0)?2'd0:((chosen==1)?2'd1:2'd2);
    admission_owner_o=(chosen==0)?trigger_owner_i:((chosen==1)?demand_owner_i:explore_owner_i);
    response_new=response_index<0 && admission_valid_o && response_owner_i==admission_owner_o;
    if (response_new) response_index=chosen;
    response_ready_o=rst_n && response_allow_i;
    response_accepted_o=response_valid_i && response_ready_o && response_index>=0;
    response_rejected_o=response_valid_i && response_ready_o && !response_accepted_o;
    response_class_o=(response_index==0)?2'd0:((response_index==1)?2'd1:2'd2);
    response_killed_o=0;
    if (response_accepted_o) response_killed_o=(!response_new && killed_q[response_index]) || cancel_all_i ||
                                             (cancel_explore_i && response_index>=2);
    trigger_credit_free_o=!valid_q[0]; demand_credit_free_o=!valid_q[1];
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      prefer_demand_q<=0;
      for (int i=0;i<TOTAL;i++) begin valid_q[i]<=0; killed_q[i]<=0; owner_q[i]<='0; end
    end else begin
      for (int i=0;i<TOTAL;i++)
        if (valid_q[i] && (cancel_all_i || (cancel_explore_i && i>=2))) killed_q[i]<=1;
      if (admission_valid_o) begin
        valid_q[chosen]<=1; killed_q[chosen]<=0; owner_q[chosen]<=admission_owner_o;
        if (chosen<2) prefer_demand_q<=chosen==0;
      end
      if (response_accepted_o) begin valid_q[response_index]<=0; killed_q[response_index]<=0; end
    end
  end
endmodule
`default_nettype wire
