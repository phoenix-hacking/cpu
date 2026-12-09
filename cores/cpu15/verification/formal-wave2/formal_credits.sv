`timescale 1ns/1ps
// An owner/class obligation map; no physical DUT ledger slot is observed.
module cpu15_formal_runahead_credits(
  input logic clk,explore_enable_i,cancel_explore_i,cancel_all_i,
  input logic trigger_valid_i,demand_valid_i,explore_valid_i,
  input logic [1:0] trigger_owner_i,demand_owner_i,explore_owner_i,
  input logic response_valid_i,response_allow_i,
  input logic [1:0] response_owner_i,
  output logic [7:0] formal_seen=0
);
  logic [4:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle!=31)cycle<=cycle+1'b1;
  logic trigger_ready,demand_ready,explore_ready,admission_valid;
  logic [1:0] admission_class,response_class;
  logic [1:0] admission_owner;
  logic response_ready,response_accepted,response_rejected,response_killed;
  logic [2:0] outstanding;
  logic [1:0] exploration_outstanding;
  logic trigger_credit_free,demand_credit_free;
  cpu15_runahead_credits #(.EXP_SLOTS(2),.OWNER_W(2)) dut(
    .clk,.rst_n,.explore_enable_i,.cancel_explore_i,.cancel_all_i,
    .trigger_valid_i,.demand_valid_i,.explore_valid_i,
    .trigger_owner_i,.demand_owner_i,.explore_owner_i,
    .trigger_ready_o(trigger_ready),.demand_ready_o(demand_ready),.explore_ready_o(explore_ready),
    .admission_valid_o(admission_valid),.admission_class_o(admission_class),
    .admission_owner_o(admission_owner),.response_valid_i,.response_allow_i,.response_owner_i,
    .response_ready_o(response_ready),.response_accepted_o(response_accepted),
    .response_rejected_o(response_rejected),.response_killed_o(response_killed),
    .response_class_o(response_class),.outstanding_o(outstanding),
    .exploration_outstanding_o(exploration_outstanding),
    .trigger_credit_free_o(trigger_credit_free),.demand_credit_free_o(demand_credit_free)
  );
  logic [3:0] live,killed,ever_used;
  logic [1:0] category[4];
  logic prefer_demand;
  integer population,exploration,trigger_population,demand_population;
  logic eligible_trigger,eligible_demand,eligible_explore;
  logic expected_admission,expected_response,expected_killed;
  logic [1:0] expected_class,expected_response_class;
  logic [1:0] expected_owner;
  logic alias_stale;
  logic previous_competing_trigger=0;
  logic [7:0] goals;
  always_comb begin
    population=0;exploration=0;trigger_population=0;demand_population=0;alias_stale=0;
    for(int label=0;label<4;label++)if(live[label])begin
      population++;
      if(category[label]==0)trigger_population++;
      if(category[label]==1)demand_population++;
      if(category[label]==2)exploration++;
      if(2'(label)==(response_owner_i^2'b10))alias_stale=1;
    end
    eligible_trigger=trigger_valid_i&&!cancel_all_i&&trigger_population==0&&!live[trigger_owner_i];
    eligible_demand=demand_valid_i&&!cancel_all_i&&demand_population==0&&!live[demand_owner_i];
    eligible_explore=explore_valid_i&&explore_enable_i&&!cancel_all_i&&!cancel_explore_i&&
      exploration<2&&!live[explore_owner_i];
    expected_admission=eligible_trigger||eligible_demand||eligible_explore;
    expected_class=2;expected_owner=explore_owner_i;
    if(eligible_demand&&(!eligible_trigger||prefer_demand))begin expected_class=1;expected_owner=demand_owner_i;end
    else if(eligible_trigger)begin expected_class=0;expected_owner=trigger_owner_i;end
    expected_response=response_valid_i&&response_allow_i&&
      (live[response_owner_i]||(expected_admission&&response_owner_i==expected_owner));
    expected_response_class=live[response_owner_i]?category[response_owner_i]:expected_class;
    expected_killed=expected_response&&
      ((live[response_owner_i]&&killed[response_owner_i])||cancel_all_i||
       (cancel_explore_i&&expected_response_class==2));
    goals[0]=exploration==2&&trigger_credit_free&&demand_credit_free;
    goals[1]=exploration==2&&trigger_ready;
    goals[2]=exploration==2&&demand_ready;
    goals[3]=response_accepted&&response_class==2&&response_killed;
    goals[4]=cancel_all_i&&population!=0&&!response_allow_i&&outstanding!=0;
    goals[5]=response_rejected&&alias_stale;
    goals[6]=admission_valid&&admission_class<2&&response_accepted&&response_owner_i==admission_owner;
    goals[7]=previous_competing_trigger&&eligible_demand&&demand_ready;
  end
  always_ff @(posedge clk)begin
    previous_competing_trigger<=rst_n&&eligible_trigger&&eligible_demand&&trigger_ready;
    if(!rst_n)begin
      live<=0;killed<=0;ever_used<=0;prefer_demand<=0;
      for(int label=0;label<4;label++)category[label]<=0;
    end else begin
      // The complete owner may repeat while live (a duplicate offer), never
      // after termination. Old and arbitrary response owners remain symbolic.
      assume(!trigger_valid_i||!ever_used[trigger_owner_i]||live[trigger_owner_i]);
      assume(!demand_valid_i||!ever_used[demand_owner_i]||live[demand_owner_i]);
      assume(!explore_valid_i||!ever_used[explore_owner_i]||live[explore_owner_i]);
      for(int label=0;label<4;label++)if(live[label]&&
        (cancel_all_i||(cancel_explore_i&&category[label]==2)))killed[label]<=1;
      if(expected_admission)begin
        live[expected_owner]<=1;killed[expected_owner]<=0;ever_used[expected_owner]<=1;
        category[expected_owner]<=expected_class;
        if(expected_class<2)prefer_demand<=expected_class==0;
      end
      if(expected_response)begin live[response_owner_i]<=0;killed[response_owner_i]<=0;end
      formal_credit_population: assert(int'(outstanding)==population&&
        int'(exploration_outstanding)==exploration&&population<=4&&exploration<=2&&
        trigger_population<=1&&demand_population<=1&&
        trigger_credit_free==(trigger_population==0)&&demand_credit_free==(demand_population==0));
      formal_credit_admission: assert(admission_valid==expected_admission&&
        trigger_ready==(expected_admission&&expected_class==0)&&
        demand_ready==(expected_admission&&expected_class==1)&&
        explore_ready==(expected_admission&&expected_class==2)&&
        (!admission_valid||{admission_class,admission_owner}=={expected_class,expected_owner}));
      formal_credit_response: assert(response_ready==response_allow_i&&
        response_accepted==expected_response&&
        response_rejected==(response_valid_i&&response_allow_i&&!expected_response)&&
        response_killed==expected_killed&&
        (!response_accepted||response_class==expected_response_class));
      formal_critical_reservation: assert(!(eligible_trigger||eligible_demand)||
        (admission_valid&&admission_class<2));
      if(cycle>1&&$past(cancel_all_i&&population!=0&&!expected_response))
        formal_cancel_retains_credit: assert(population==$past(population));
      if(cycle>1)
        formal_critical_two_opportunities: assert(
          (!($past(eligible_demand&&!demand_ready)&&eligible_demand)||demand_ready)&&
          (!($past(eligible_trigger&&!trigger_ready)&&eligible_trigger)||trigger_ready));
      formal_seen<=formal_seen|goals;
      cover_reserved_at_full: cover(goals[0]);
      cover_trigger_at_full: cover(goals[1]);
      cover_demand_at_full: cover(goals[2]);
      cover_killed_drain: cover(goals[3]);
      cover_cancel_retained: cover(goals[4]);
      cover_high_owner_bit_rejected: cover(goals[5]);
      cover_zero_latency_critical: cover(goals[6]);
      cover_critical_fair_turn: cover(goals[7]);
    end
  end
endmodule
