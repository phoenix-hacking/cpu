`timescale 1ns/1ps
module cpu20_core(
  input logic clk_i,rst_ni,input logic [3:0] home_i,
  input cpu20_pkg::config_t cfg_i,input logic flush_i,service_i,
  // Ports 0, 1 and 2 serve demand, page-table and maintenance traffic.
  input logic [2:0] valid_i,output logic [2:0] grant_o,
  input cpu20_pkg::req_t [2:0] req_i,input cpu20_pkg::hint_t hint_i,
  output cpu20_pkg::event_t event_o,output cpu20_pkg::pmu_t pmu_o,
  output cpu20_pkg::ages_t ages_o,output cpu20_pkg::meta_t [3:0] meta_o,
  output logic [15:0][1:0] table_o,output logic [1:0] pending_o
);
  import cpu20_pkg::*;
  logic [1:0] head,selected;
  req_t active,fill_req;
  logic fill,busy;
  logic [15:0] resident;
  event_t feedback,access;
  always_comb begin
    selected=head;
    for(int i=2;i>=0;i--) begin
      if(valid_i[(int'(head)+i)%3]) selected=2'((int'(head)+i)%3);
    end
    busy=|valid_i && rst_ni;
    grant_o=busy ? 3'd1<<selected : 0;
    active=req_i[selected];
  end
  cpu20_prefetch manager(.clk_i,.rst_ni,.home_i,.cfg_i,.flush_i,.service_i,
    .busy_i(busy),.demand_i(grant_o[0]),.req_i(active),.hint_i,.resident_i(resident),
    .fill_o(fill),.fill_req_o(fill_req),.feedback_o(feedback),.pending_o);
  cpu20_cache cache(.clk_i,.rst_ni,.cfg_i,.valid_i(busy || fill),.prefetch_i(fill),
    .req_i(fill ? fill_req : active),.event_o(access),.ages_o,.meta_o,.table_o,.resident_o(resident));
  // Fields in the issue and access records are disjoint. One hint can
  // enter the queue on the same cycle as an older data-array operation.
  assign event_o=feedback | access;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin head<=0;pmu_o<='0; end
    else begin
      if(busy) head<=selected==2 ? 0 : selected+1'b1;
      if(busy && !active.invalidate) begin
        pmu_o.accesses<=pmu_o.accesses+1;
        if(access.hit) pmu_o.hits<=pmu_o.hits+1;
        if(!access.hit && !access.allocate) pmu_o.bypasses<=pmu_o.bypasses+1;
      end
      if(access.writeback) pmu_o.writebacks<=pmu_o.writebacks+1;
      if(access.training) pmu_o.trained<=pmu_o.trained+1;
      if(feedback.issued) pmu_o.issued<=pmu_o.issued+1;
      if(fill && access.allocate) pmu_o.installed<=pmu_o.installed+1;
      if(access.useful) pmu_o.useful<=pmu_o.useful+1;
      if(feedback.late) pmu_o.late<=pmu_o.late+1;
      if(access.unused) pmu_o.unused<=pmu_o.unused+1;
      if(access.pollution) pmu_o.pollution<=pmu_o.pollution+1;
      if(feedback.blocked) pmu_o.throttled<=pmu_o.throttled+1;
      if(feedback.duplicate) pmu_o.duplicates<=pmu_o.duplicates+1;
      if(feedback.unsafe_hint) pmu_o.unsafe_hints<=pmu_o.unsafe_hints+1;
      pmu_o.canceled<=pmu_o.canceled+32'(feedback.canceled);
    end
  end
endmodule
