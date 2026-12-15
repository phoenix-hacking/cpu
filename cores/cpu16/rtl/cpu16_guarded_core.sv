`timescale 1ns/1ps
// Release top. Reserve space for a complete bundle before admitting any lane.
// TOKEN_LIMIT is the largest representable next token, never an allocation.
// An exhausted hart remains stopped until an externally requested reset.
module cpu16_guarded_core #(
  parameter logic [63:0] TOKEN_LIMIT=64'hffff_ffff_ffff_ffff,
  parameter int VLEN=256, LANES=2,
  parameter logic[63:0] RESET_PC=64'h8000_0000,HART_ID=0,
  parameter int WIDTH=6,ENTRIES=16,INTEGER_REGS=48,FP_REGS=48,CACHE_LINES=8,MSHRS=4,
  parameter int FTQ_ENTRIES=8,IC_WORDS=16,FETCH_SLOTS=4,BACKING_LATENCY=2,
  parameter int OPCACHE_SETS=4,OPCACHE_WAYS=2,
  parameter int BANKS=4,LSQ_ENTRIES=8,AGU_PORTS=2,STORE_DATA_PORTS=1,XLATE_DEPTH=4,
  parameter int LSQ_SEARCH_PORTS=2,DTLB_PORTS=1,DATA_BANKS=4,DATA_PORTS=1,TRANSPORT_MAX_TAGS=65536,
  parameter int RUNAHEAD_THRESHOLD=128,EXP_SLOTS=2,MAX_PSEUDO=64,
  parameter int VALUE_PREDICTOR_ENTRIES=16,VALUE_PREDICTOR_THRESHOLD=2,
  parameter bit PREFETCH_ENABLE=1
)(
  output logic token_exhausted_o,
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  input logic fusion_enable_i,opcache_enable_i,single_step_i,
  input logic predictive_enable_i,
  input logic value_prediction_enable_i,runahead_enable_i,
  output cpu15_policy_pkg::policy_debug_t policy_debug_o,
  output cpu15_runahead_system_pkg::runahead_debug_t runahead_debug_o,
  output cpu15_runahead_integration_pkg::pseudo_event_t runahead_pseudo_o,
  output logic[4095:0] runahead_checkpoint_o,runahead_restore_o,runahead_architectural_o,
  output cpu15_runahead_system_pkg::transport_event_t runahead_admit_o,runahead_send_o,runahead_response_o,
  output cpu15_integration_pkg::value_prediction_debug_t value_prediction_debug_o,
  output cpu15_integration_pkg::value_prediction_use_t value_prediction_use_o[ENTRIES][3],
  input logic quiesce_i,warm_reset_i,external_coherent_idle_i,
  input logic transport_recycle_ack_i,output logic transport_recycle_request_o,
  output logic[63:0] transport_recycles_o,
  output logic quiescent_o,warm_reset_done_o,core_reset_no,admission_stop_o,dispatch_blocked_o,
  output logic[WIDTH-1:0] dispatch_offer_o,
  output logic[7:0] occupied_o,
  output cpu14_qualification_pkg::reset_debug_t reset_debug_o,
  output cpu14_qualification_pkg::prediction_event_t prediction_o[ENTRIES][3],prediction_cancel_o[ENTRIES][3],
  output cpu14_qualification_pkg::prediction_debug_t prediction_debug_o,
  input logic[1:0] mode_i,
  input logic steering_i,writeback_enable_i,
  input logic[1:0] read_port_limit_i,write_port_limit_i,remote_port_limit_i,
  input logic[7:0] local_latency_i,remote_latency_i,
  output cpu08_pkg::result_t durable_result_o[2],
  output logic[1:0] durable_accept_o,
  output cpu14_completion_pkg::completion_debug_t completion_debug_o,
  output cpu14_scalable_pkg::route_event_t launch_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t arrival_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::route_event_t cancel_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_wait_event_t wait_event_o[ENTRIES][3],
  output cpu14_scalable_pkg::fabric_write_event_t write_event_o[2],
  output cpu14_scalable_pkg::fabric_debug_t fabric_debug_o,
  output logic[WIDTH-1:0] allocation_cluster_o,
  output logic[cpu08_pkg::FU_COUNT-1:0] issue_cluster_o,
  output cpu14_memory_pkg::stage_event_t agu_event_o[AGU_PORTS],
  output cpu14_memory_pkg::stage_event_t store_data_event_o[STORE_DATA_PORTS],
  output cpu14_memory_pkg::stage_event_t translation_enqueue_o,translation_accept_o,cache_accept_o,
  output cpu14_memory_pkg::capacity_debug_t memory_capacity_o,
  input logic prediction_enable_i,gshare_i,commit_ready_i,input cpu11_pkg::memory_policy_t memory_policy_i,
  input logic snoop_valid_i,input logic[63:0] snoop_addr_i,
  output logic req_valid_o,input logic req_ready_i,output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,
  output cpu05_pkg::retire_t retire_o[WIDTH],output logic[63:0] retire_token_o[WIDTH],
  output cpu05_pkg::csr_state_t csr_state_o,output logic halted_o,
  output cpu08_pkg::backend_debug_t debug_o,
  output cpu08_pkg::allocation_t allocation_o[WIDTH],output cpu11_pkg::live_t live_o[ENTRIES],
  output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT],output logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_o,
  output cpu08_pkg::result_t result_o[cpu08_pkg::FU_COUNT],output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o,
  output cpu08_pkg::result_t memory_result_o,output logic memory_result_ready_o,
  output logic memory_issue_o,output logic[63:0] memory_token_o,
  output cpu11_pkg::memory_event_t memory_event_o,memory_completion_o,memory_replay_o,memory_translation_o,
  output cpu11_pkg::memory_debug_t memory_debug_o,
  output logic recover_valid_o,output logic[63:0] recover_pc_o,recover_token_o,output logic recover_inclusive_o,
  output cpu07_pkg::predictor_debug_t predictor_debug_o,
  output cpu12_pkg::frontend_debug_t frontend_debug_o,
  output cpu12_pkg::front_event_t front_event_o[cpu12_pkg::FRONT_EVENTS],
  output cpu13_fusion_pkg::fusion_request_t fusion_issue_o,output logic fusion_issue_ready_o,
  output cpu08_pkg::result_t fusion_result_o[2],output logic[1:0] fusion_result_ready_o,
  output cpu13_fusion_pkg::fusion_debug_t fusion_debug_o,
  output cpu13_decode_pkg::opcache_debug_t opcache_debug_o,
  output cpu13_decode_pkg::opcache_event_t opcache_events_o[cpu13_decode_pkg::OPCACHE_EVENTS],
  output logic[63:0] fused_operations_o,
  output logic[63:0] fetches_o,dispatch_pairs_o,fetch_discards_o,service_requests_o,context_flushes_o
);
  // The adapter owns one architectural request slot (class 0). Save that
  // slot's transport identity independently of the architectural ROB owner.
  // A controller restore may precede its physical reply. Keep admission
  // inhibited through the accepting edge of that reply, even on IRQ.
  cpu15_runahead_system_pkg::request_owner_t demand_owner_q;
  logic pending_q, fence_q, returned;
  assign returned = runahead_response_o.valid && runahead_response_o.class_id == 0 &&
                    runahead_response_o.owner == demand_owner_q;
  always_ff @(posedge clk_i) begin
    if (!core_reset_no) begin
      demand_owner_q <= '0;
      pending_q <= 0;
      fence_q <= 0;
    end else begin
      if (runahead_admit_o.valid && runahead_admit_o.class_id == 0)
        demand_owner_q <= runahead_admit_o.owner;
      pending_q <= (pending_q || runahead_debug_o.entry) && !returned;
      fence_q <= (fence_q || (pending_q && runahead_debug_o.restore)) && !returned;
    end
  end

  logic [63:0] next_q;
  logic [63:0] accepted;
  localparam logic [63:0] BUNDLE = 64'(WIDTH);

  always_comb begin
    accepted = 0;
    for (int lane=0; lane<WIDTH; lane++)
      accepted += 64'(allocation_o[lane].valid);
  end
  assign token_exhausted_o = TOKEN_LIMIT <= BUNDLE || next_q > TOKEN_LIMIT - BUNDLE;
  always_ff @(posedge clk_i) begin
    if (!core_reset_no) next_q <= 64'd1;
    else next_q <= next_q + accepted;
  end

  cpu16_ooo #(
    .VLEN(VLEN),
    .LANES(LANES),
    .RESET_PC(RESET_PC),
    .HART_ID(HART_ID),
    .WIDTH(WIDTH),
    .ENTRIES(ENTRIES),
    .INTEGER_REGS(INTEGER_REGS),
    .FP_REGS(FP_REGS),
    .CACHE_LINES(CACHE_LINES),
    .MSHRS(MSHRS),
    .FTQ_ENTRIES(FTQ_ENTRIES),
    .IC_WORDS(IC_WORDS),
    .FETCH_SLOTS(FETCH_SLOTS),
    .BACKING_LATENCY(BACKING_LATENCY),
    .OPCACHE_SETS(OPCACHE_SETS),
    .OPCACHE_WAYS(OPCACHE_WAYS),
    .BANKS(BANKS),
    .LSQ_ENTRIES(LSQ_ENTRIES),
    .AGU_PORTS(AGU_PORTS),
    .STORE_DATA_PORTS(STORE_DATA_PORTS),
    .XLATE_DEPTH(XLATE_DEPTH),
    .LSQ_SEARCH_PORTS(LSQ_SEARCH_PORTS),
    .DTLB_PORTS(DTLB_PORTS),
    .DATA_BANKS(DATA_BANKS),
    .DATA_PORTS(DATA_PORTS),
    .TRANSPORT_MAX_TAGS(TRANSPORT_MAX_TAGS),
    .RUNAHEAD_THRESHOLD(RUNAHEAD_THRESHOLD),
    .EXP_SLOTS(EXP_SLOTS),
    .MAX_PSEUDO(MAX_PSEUDO),
    .VALUE_PREDICTOR_ENTRIES(VALUE_PREDICTOR_ENTRIES),
    .VALUE_PREDICTOR_THRESHOLD(VALUE_PREDICTOR_THRESHOLD),
    .PREFETCH_ENABLE(PREFETCH_ENABLE)
  ) core (
    .quiesce_i(quiesce_i || token_exhausted_o || fence_q),
    .*
  );

`ifndef SYNTHESIS
  always_ff @(posedge clk_i) if (core_reset_no) begin
    if (runahead_debug_o.entry)
      assert (!pending_q && !returned && core.ra_pending_owner == demand_owner_q)
        else $fatal(1,"TRIGGER_OWNER");
    if (pending_q) begin
      assert (runahead_debug_o.active || fence_q)
        else $fatal(1,"TRIGGER_GAP");
      assert (!core.service_redirect && !core.backend_redirect && !core.value_prediction_busy)
        else $fatal(1,"TRIGGER_COMPETING_REDIRECT");
      for (int lane=0; lane<WIDTH; lane++)
        assert (!allocation_o[lane].valid && !retire_o[lane].valid)
          else $fatal(1,"TRIGGER_ADMISSION");
    end
    assert (next_q == core.backend.token_q && next_q != 0)
      else $fatal(1,"TOKEN_COUNTER_DIVERGED");
    assert (!token_exhausted_o || (admission_stop_o && accepted == 0))
      else $fatal(1,"TOKEN_POST_LIMIT");
    assert (core.backend.token_d == next_q + accepted && core.backend.token_d >= next_q)
      else $fatal(1,"TOKEN_STEP");
  end
`endif
endmodule
