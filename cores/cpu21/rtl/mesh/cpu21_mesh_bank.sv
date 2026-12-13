`timescale 1ns/1ps
// The bank is reserved from selection through installation. Victim tag
// and data cannot change during either of the two DRAM round trips.
module cpu21_mesh_bank import cpu21_mesh_pkg::*; (
  input logic clk_i,rst_ni, input logic [3:0] home_i,input config_t cfg_i,
  input logic valid_i,output logic ready_o,input req_t req_i,
  output event_t event_o, output pmu_t pmu_o,
  output logic done_o,idle_o,fault_o,
  output logic mem_valid_o,input logic mem_ready_i,output cpu21_pkg::req_t mem_req_o,
  input logic mem_reply_i,input cpu21_pkg::rsp_t mem_rsp_i
);
  typedef enum logic [2:0] {EMPTY,LOOKUP,EVICT,WAIT_WB,REFILL,WAIT_RD,INSTALL} phase_t;
  phase_t phase;
  req_t held,hint;
  logic speculative,select_hint,dirty;
  logic [1:0] pending;
  logic [15:0] resident;
  logic [23:0] number;
  event_t feedback;
  line_t victim,fetched;
  assign ready_o=phase==EMPTY;
  assign idle_o=ready_o && pending==0;
  assign done_o=phase==INSTALL && !speculative;
  cpu21_mesh_prefetch manager(.clk_i,.rst_ni,.home_i,.cfg_i,.flush_i(1'b0),
    .service_i(ready_o),.busy_i(valid_i),.demand_i(valid_i),.req_i,.hint_i('0),
    .resident_i(resident),.fill_o(select_hint),.fill_req_o(hint),
    .feedback_o(feedback),.pending_o(pending));
  /* verilator lint_off PINCONNECTEMPTY */
  cpu21_mesh_cache cache(.clk_i,.rst_ni,.cfg_i,.valid_i(phase==INSTALL),
    .prefetch_i(speculative),.fetched_i(fetched),.victim_data_o(victim),.victim_dirty_o(dirty),
    .req_i(held),.event_o,.ages_o(),.meta_o(),.table_o(),.resident_o(resident));
  /* verilator lint_on PINCONNECTEMPTY */
  always_comb begin
    mem_valid_o=phase==EVICT || phase==REFILL;
    mem_req_o='0;
    mem_req_o.write=phase==EVICT || phase==WAIT_WB;
    mem_req_o.addr={20'h80001,mem_req_o.write ? event_o.victim : held.tag,home_i,4'b0};
    mem_req_o.key.hart={2'b0,home_i};
    mem_req_o.key.domain=mem_req_o.write ? 2'd2 : (speculative ? 2'd1 : 2'd0);
    mem_req_o.key.generation=number[23:8];
    mem_req_o.key.tid=number[7:0];
    mem_req_o.len=16;
    mem_req_o.mask='1;
    mem_req_o.data=mem_req_o.write ? victim : '0;
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      phase<=EMPTY; held<='0; speculative<=0; number<=0;
      pmu_o<='0; fault_o<=0; fetched<='0;
    end else begin
      if(feedback.issued) pmu_o.issued<=pmu_o.issued+1;
      if(feedback.late) pmu_o.late<=pmu_o.late+1;
      if(feedback.blocked) pmu_o.throttled<=pmu_o.throttled+1;
      if(feedback.duplicate) pmu_o.duplicates<=pmu_o.duplicates+1;
      if(feedback.unsafe_hint) pmu_o.unsafe_hints<=pmu_o.unsafe_hints+1;
      pmu_o.canceled<=pmu_o.canceled+32'(feedback.canceled);
      if(mem_reply_i) begin
        if(!(phase inside {WAIT_WB,WAIT_RD}) || mem_rsp_i.error ||
           mem_rsp_i.key!=mem_req_o.key || &number) fault_o<=1;
        number<=number+1'b1;
      end
      case(phase)
        EMPTY: if(valid_i || select_hint) begin
          held<=valid_i ? req_i : hint;
          speculative<=!valid_i;
          phase<=LOOKUP;
        end
        LOOKUP: if(event_o.hit) phase<=INSTALL;
                else phase<=dirty ? EVICT : REFILL;
        EVICT: if(mem_ready_i) phase<=WAIT_WB;
        WAIT_WB: if(mem_reply_i) phase<=REFILL;
        REFILL: if(mem_ready_i) phase<=WAIT_RD;
        WAIT_RD: if(mem_reply_i) begin fetched<=mem_rsp_i.data; phase<=INSTALL; end
        INSTALL: begin
          if(!event_o.hit && !event_o.allocate) fault_o<=1;
          if(speculative) pmu_o.installed<=pmu_o.installed+1;
          else begin
            pmu_o.accesses<=pmu_o.accesses+1;
            if(event_o.hit) pmu_o.hits<=pmu_o.hits+1;
          end
          if(event_o.training) pmu_o.trained<=pmu_o.trained+1;
          if(event_o.writeback) pmu_o.writebacks<=pmu_o.writebacks+1;
          if(event_o.useful) pmu_o.useful<=pmu_o.useful+1;
          if(event_o.unused) pmu_o.unused<=pmu_o.unused+1;
          if(event_o.pollution) pmu_o.pollution<=pmu_o.pollution+1;
          phase<=EMPTY;
        end
        default: fault_o<=1;
      endcase
    end
  end
endmodule
