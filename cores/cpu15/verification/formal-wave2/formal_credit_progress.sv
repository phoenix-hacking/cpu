`timescale 1ns/1ps
// A bounded service experiment: two exploratory obligations, then a persistent
// demand and optional competing trigger. Every accepted owner must terminate
// within four subsequent edges, including response-consumer readiness.
module cpu15_formal_runahead_credit_progress(
  input logic clk,trigger_request_i,extra_explore_i,
  input logic response_valid_i,response_allow_i,
  input logic [2:0] response_owner_i,
  output logic [2:0] formal_seen=0
);
  logic [4:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle!=31)cycle<=cycle+1'b1;
  logic target_admitted=0,target_completed=0,trigger_admitted=0,extra_admitted=0;
  wire trigger_valid=cycle>=3&&trigger_request_i&&!trigger_admitted;
  wire demand_valid=cycle>=3&&!target_admitted;
  wire explore_valid=cycle==1||cycle==2||(cycle>=3&&extra_explore_i&&!extra_admitted);
  wire [2:0] explore_owner=cycle==1?3'd2:(cycle==2?3'd3:3'd5);
  logic trigger_ready,demand_ready,explore_ready,admission_valid;
  logic [1:0] admission_class,response_class;
  logic [2:0] admission_owner;
  logic response_ready,response_accepted,response_rejected,response_killed;
  logic [2:0] outstanding;
  logic [1:0] exploration_outstanding;
  logic trigger_credit_free,demand_credit_free;
  cpu15_runahead_credits #(.EXP_SLOTS(2),.OWNER_W(3)) dut(
    .clk,.rst_n,.explore_enable_i(1'b1),.cancel_explore_i(1'b0),.cancel_all_i(1'b0),
    .trigger_valid_i(trigger_valid),.demand_valid_i(demand_valid),.explore_valid_i(explore_valid),
    .trigger_owner_i(3'd4),.demand_owner_i(3'd1),.explore_owner_i(explore_owner),
    .trigger_ready_o(trigger_ready),.demand_ready_o(demand_ready),.explore_ready_o(explore_ready),
    .admission_valid_o(admission_valid),.admission_class_o(admission_class),
    .admission_owner_o(admission_owner),.response_valid_i,.response_allow_i,.response_owner_i,
    .response_ready_o(response_ready),.response_accepted_o(response_accepted),
    .response_rejected_o(response_rejected),.response_killed_o(response_killed),
    .response_class_o(response_class),.outstanding_o(outstanding),
    .exploration_outstanding_o(exploration_outstanding),
    .trigger_credit_free_o(trigger_credit_free),.demand_credit_free_o(demand_credit_free)
  );
  logic [7:0] pending=0;
  logic [2:0] age[8];
  logic had_full=0,had_delayed_target=0;
  wire target_grant=admission_valid&&admission_class==1&&admission_owner==1;
  wire target_return=response_accepted&&response_owner_i==1;
  logic [2:0] goals;
  always_comb begin
    goals[0]=cycle==3&&exploration_outstanding==2&&trigger_valid&&trigger_ready&&!demand_ready;
    goals[1]=target_grant&&exploration_outstanding==2;
    goals[2]=target_completed&&had_full&&had_delayed_target;
  end
  always_ff @(posedge clk)begin
    if(!rst_n)begin
      pending<=0;for(int label=0;label<8;label++)age[label]<=0;
    end else begin
      // Setup retains the two accepted exploratory obligations until the
      // critical requests start. It does not assume the DUT grants them.
      if(cycle<=2)assume(!response_valid_i);
      for(int label=0;label<8;label++)begin
        if(pending[label])begin
          age[label]<=age[label]+1'b1;
          if(age[label]>=3)assume(response_valid_i&&response_allow_i&&response_owner_i==3'(label));
        end
      end
      if(admission_valid)begin pending[admission_owner]<=1;age[admission_owner]<=0;end
      if(response_accepted)begin pending[response_owner_i]<=0;age[response_owner_i]<=0;end
      if(target_grant)begin target_admitted<=1;if(exploration_outstanding==2)had_full<=1;end
      if(target_return)target_completed<=1;
      if(admission_valid&&admission_class==0)trigger_admitted<=1;
      if(admission_valid&&admission_owner==5)extra_admitted<=1;
      if(pending[1]&&age[1]>=1&&!target_return)had_delayed_target<=1;
      formal_demand_admission_bound: assert(cycle<5||target_admitted);
      formal_demand_completion_bound: assert(cycle<9||target_completed);
      formal_demand_response_owner: assert(!target_return||target_admitted||target_grant);
      formal_seen<=formal_seen|goals;
      cover_competing_trigger_at_full: cover(goals[0]);
      cover_demand_admitted_at_full: cover(goals[1]);
      cover_fair_delayed_completion: cover(goals[2]);
    end
  end
endmodule
