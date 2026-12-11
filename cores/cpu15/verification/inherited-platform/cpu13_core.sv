// CPU15 inherited policy-core platform adapter; independent CPU14 fixtures are unchanged.
`timescale 1ns/1ps
module cpu13_core #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,HART_ID=0,
  parameter int WIDTH=6,ENTRIES=16,INTEGER_REGS=48,FP_REGS=48,CACHE_LINES=8,MSHRS=4,
  parameter int FTQ_ENTRIES=8,IC_WORDS=16,FETCH_SLOTS=4,BACKING_LATENCY=2,
  parameter int OPCACHE_SETS=4,OPCACHE_WAYS=2,
  parameter bit PREFETCH_ENABLE=1
)(
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  input logic fusion_enable_i,opcache_enable_i,single_step_i,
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
  int cpu14_profile=0;
  logic[1:0] cpu14_mode;
  logic cpu14_steering;
  assign cpu14_mode=cpu14_profile<2?2'(cpu14_profile):2'd2;
  assign cpu14_steering=cpu14_profile==3;
  initial begin
    void'($value$plusargs("CPU14_PROFILE=%d",cpu14_profile));
    assert(cpu14_profile inside {[0:3]})else $fatal(1,"CPU14_INHERITED_PROFILE_RANGE");
    $display("CPU15_INHERITED_PLATFORM_PROFILE profile=%0d width=%0d hart=%0d",cpu14_profile,WIDTH,HART_ID);
  end
  cpu15_policy_core #(.RESET_PC(RESET_PC),.HART_ID(HART_ID),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.CACHE_LINES(CACHE_LINES),.MSHRS(MSHRS),.FTQ_ENTRIES(FTQ_ENTRIES),.IC_WORDS(IC_WORDS),.FETCH_SLOTS(FETCH_SLOTS),.BACKING_LATENCY(BACKING_LATENCY),.OPCACHE_SETS(OPCACHE_SETS),.OPCACHE_WAYS(OPCACHE_WAYS),.PREFETCH_ENABLE(PREFETCH_ENABLE)) impl(
    .value_prediction_enable_i(1'b0),.runahead_enable_i(1'b0),.policy_debug_o(),.runahead_debug_o(),
    .runahead_pseudo_o(),.runahead_checkpoint_o(),.runahead_restore_o(),.runahead_architectural_o(),
    .runahead_admit_o(),.runahead_send_o(),.runahead_response_o(),.value_prediction_debug_o(),.value_prediction_use_o(),
    .predictive_enable_i(1'b1),.mode_i(cpu14_mode),.steering_i(cpu14_steering),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd2),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),
    .prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),.durable_result_o(),.durable_accept_o(),
    .completion_debug_o(),.launch_event_o(),.arrival_event_o(),.cancel_event_o(),.wait_event_o(),
    .write_event_o(),.fabric_debug_o(),.allocation_cluster_o(),.issue_cluster_o(),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(1'b1),.transport_recycle_ack_i(1'b0),
    .transport_recycle_request_o(),.transport_recycles_o(),.quiescent_o(),.warm_reset_done_o(),.core_reset_no(),
    .admission_stop_o(),.dispatch_blocked_o(),.dispatch_offer_o(),.occupied_o(),.reset_debug_o(),
    .agu_event_o(),.store_data_event_o(),.translation_enqueue_o(),.translation_accept_o(),.cache_accept_o(),.memory_capacity_o(),.*);
  // These aliases expose the same actual accepted transport boundary used by
  // the unchanged independent memory-effect scoreboards.
  wire data_valid=impl.data_valid,data_ready=impl.data_ready;
  wire lower_valid=impl.lower_valid,lower_ready=impl.lower_ready;
  wire lower_rsp_valid=impl.lower_rsp_valid,lower_rsp_ready=impl.lower_rsp_ready;
  cpu11_pkg::data_req_t data_req,lower_req;
  cpu11_pkg::data_rsp_t lower_rsp;
  assign data_req=impl.data_req;assign lower_req=impl.lower_req;assign lower_rsp=impl.lower_rsp;
endmodule
