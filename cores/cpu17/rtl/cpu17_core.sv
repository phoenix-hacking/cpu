`timescale 1ns/1ps
// Optional observation outputs are intentionally unconnected.
/* verilator lint_off PINCONNECTEMPTY */
// Static SMT profile. Both contexts share one fetch admission, one
// arithmetic cluster and one tagged memory port. Reset samples the mode
// and provider generation. Only the whole tile may be reset in this profile.
module cpu17_core #(
  parameter int WIDTH=4,ENTRIES=8,VLEN=256,LANES=2,
  parameter logic [63:0] RESET_PC=64'h8000_0000,
  parameter int TRANSPORT_MAX_TAGS=65536
)(
  input logic clk_i,rst_ni,smt_enable_i,input logic [31:0] epoch_i,
  input logic [11:0] irq_i[2],input logic [63:0] time_i,
  input logic [1:0] commit_ready_i,
  output logic req_valid_o,input logic req_ready_i,output cpu17_pkg::request_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu17_pkg::response_t rsp_i,
  output logic stale_o,exhausted_o,
  output cpu05_pkg::retire_t retire_o[2][WIDTH],
  output cpu05_pkg::csr_state_t csr_o[2],
  output logic [1:0] enabled_o,halted_o,fetch_o,mem_grant_o,
  output logic [cpu08_pkg::FU_COUNT-1:0] issued_o[2],
  output cpu17_pkg::stats_t stats_o[2]
);
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  logic smt_q;
  logic [31:0] epoch_q;
  always_ff @(posedge clk_i) if (!rst_ni) begin
    smt_q<=smt_enable_i;
    epoch_q<=epoch_i;
  end
  assign enabled_o={rst_ni && smt_q,rst_ni};

  logic [1:0] offer,serial_fire,serial_accept,local_valid,returned,take,occupied,recycle;
  cpu05_pkg::mem_req_t request[2];
  cpu05_pkg::mem_rsp_t response[2];
  issue_t issue[2][FU_COUNT];
  result_t completed[2][FU_COUNT],serial[2];
  logic [FU_COUNT-1:0] consume[2],accepted[2];
  logic [PORTS-1:0] grant[2];

  cpu17_rr frontend(.clk_i,.rst_ni,.available_i(1'b1),
    .eligible_i(offer & enabled_o),.grant_o(fetch_o));
  cpu17_execution execution(.clk_i,.rst_ni,.epoch_i(epoch_q),.issue_i(issue),
    .grant_o(grant),.serial_fire_i(serial_fire),.serial_i(serial),.serial_ready_o(serial_accept),
    .result_o(completed),.ready_i(consume),.owner_o(),.reserved_o());
  cpu17_memory memory(.clk_i,.rst_ni,.epoch_i(epoch_q),.valid_i(local_valid & enabled_o),
    .grant_o(mem_grant_o),.req_i(request),.returned_o(returned),.take_i(take),.rsp_o(response),
    .valid_o(req_valid_o),.ready_i(req_ready_i),.req_o,.rsp_valid_i,.rsp_ready_o,.rsp_i,
    .stale_o,.occupied_o(occupied),.exhausted_o);

  for (genvar h=0;h<2;h++) begin: hart_state
    // Rename, ROB, retirement, private vector service, privilege and
    // recovery have no cross-hart age comparison or global commit stall.
    cpu17_thread #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.VLEN(VLEN),.LANES(LANES),
      .HART_ID(64'(h)),.RESET_PC(RESET_PC),.TRANSPORT_MAX_TAGS(TRANSPORT_MAX_TAGS)) thread_state(
      .clk_i,.rst_ni(enabled_o[h]),.time_i,.irq_i(irq_i[h]),.boot_epoch_i(epoch_q),
      .fetch_offer_o(offer[h]),.fetch_grant_i(fetch_o[h]),.shared_ready_i(grant[h]),
      .completed_i(completed[h]),.serial_result_o(serial[h]),.serial_accept_i(serial_accept[h]),
      .issue_o(issue[h]),.issue_ready_o(accepted[h]),.result_ready_o(consume[h]),
      .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
      .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b0),.runahead_enable_i(1'b0),
      .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!occupied[h]),
      .transport_recycle_ack_i(recycle[h]),.transport_recycle_request_o(recycle[h]),
      .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
      .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
      .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
      .commit_ready_i(commit_ready_i[h]),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
      .snoop_valid_i(1'b0),.snoop_addr_i('0),.req_valid_o(local_valid[h]),
      .req_ready_i(mem_grant_o[h]),.req_o(request[h]),.rsp_valid_i(returned[h]),
      .rsp_ready_o(take[h]),.rsp_i(response[h]),.retire_o(retire_o[h]),
      .csr_state_o(csr_o[h]),.halted_o(halted_o[h]),
      // Unused private debug and policy outputs.
      .policy_debug_o(),.runahead_debug_o(),.runahead_pseudo_o(),
      .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_architectural_o(),
      .runahead_admit_o(),.runahead_send_o(),.runahead_response_o(),
      .value_prediction_debug_o(),.value_prediction_use_o(),.transport_recycles_o(),
      .quiescent_o(),.warm_reset_done_o(),.core_reset_no(),
      .admission_stop_o(),.dispatch_blocked_o(),.dispatch_offer_o(),
      .occupied_o(),.reset_debug_o(),.prediction_o(),
      .prediction_cancel_o(),.prediction_debug_o(),.durable_result_o(),
      .durable_accept_o(),.completion_debug_o(),.launch_event_o(),
      .arrival_event_o(),.cancel_event_o(),.wait_event_o(),
      .write_event_o(),.fabric_debug_o(),.allocation_cluster_o(),
      .issue_cluster_o(),.agu_event_o(),.store_data_event_o(),
      .translation_enqueue_o(),.translation_accept_o(),.cache_accept_o(),
      .memory_capacity_o(),.reservation_clear_o(),.retire_token_o(),
      .debug_o(),.allocation_o(),.live_o(),
      .result_o(),.memory_result_o(),.memory_result_ready_o(),
      .memory_issue_o(),.memory_token_o(),.memory_event_o(),
      .memory_completion_o(),.memory_replay_o(),.memory_translation_o(),
      .memory_debug_o(),.recover_valid_o(),.recover_pc_o(),
      .recover_token_o(),.recover_inclusive_o(),.predictor_debug_o(),
      .frontend_debug_o(),.front_event_o(),.fusion_issue_o(),
      .fusion_issue_ready_o(),.fusion_result_o(),.fusion_result_ready_o(),
      .fusion_debug_o(),.opcache_debug_o(),.opcache_events_o(),
      .fused_operations_o(),.fetches_o(),.dispatch_pairs_o(),
      .fetch_discards_o(),.service_requests_o(),.context_flushes_o());
    for (genvar p=0;p<FU_COUNT;p++) begin: port_events
      assign issued_o[h][p]=enabled_o[h] && issue[h][p].valid && accepted[h][p];
    end
    assign serial_fire[h]=issued_o[h][FU_SERIAL];
    always_ff @(posedge clk_i) begin: counters
      if (!enabled_o[h]) stats_o[h]<='0;
      else begin
        logic [63:0] count;
        count=0;
        for (int l=0;l<WIDTH;l++) count+=64'(retire_o[h][l].valid);
        stats_o[h].retired<=stats_o[h].retired+count;
        stats_o[h].memory<=stats_o[h].memory+64'(mem_grant_o[h]);
        stats_o[h].fetches<=stats_o[h].fetches+64'(fetch_o[h]);
        stats_o[h].coissue<=stats_o[h].coissue+64'((|grant[0]) && (|grant[1]));
        for (int p=0;p<FU_COUNT;p++)
          stats_o[h].issues[p]<=stats_o[h].issues[p]+64'(issued_o[h][p]);
      end
    end
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
