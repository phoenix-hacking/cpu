`timescale 1ns/1ps
// Optional observation outputs are intentionally unconnected.
/* verilator lint_off PINCONNECTEMPTY */
// Reserved sharing profile. Both contexts share one fetch admission, one
// arithmetic cluster and one tagged memory port. Reset samples the mode
// and provider generation. Only the whole tile may be reset in this profile.
module cpu17_core #(
  parameter int WIDTH=4,ENTRIES=8,VLEN=256,LANES=2,
  parameter logic [63:0] RESET_PC=64'h8000_0000,
  parameter bit SPECULATE=0, SHARED=1, SYSTEM_RAM=0,
  parameter int RUNAHEAD_THRESHOLD=24,
  parameter int TRANSPORT_MAX_TAGS=65536
)(
  input logic clk_i,rst_ni,smt_enable_i,solo_hart_i,input logic [31:0] epoch_i,
  input cpu17_pkg::switch_t switch_i,
  // Cold-sampled options [2] runahead, [1] fixed partitions, [0] RR fetch.
  input logic [2:0] tuning_i,
  input logic peer_valid_i,output logic peer_ready_o,
  input logic [(SYSTEM_RAM ? 20 : 6):0] peer_word_i,input logic [63:0] peer_data_i,input logic [7:0] peer_mask_i,
  input logic [11:0] home_delay_i,
  output logic probe_o,output logic [63:0] probe_addr_o,
  output logic [3:0] home_occupancy_o,depth_o[2],
  output cpu15_runahead_system_pkg::runahead_debug_t runahead_o[2],
  output logic switch_ready_o,switch_done_o,switch_reject_o,draining_o,
  output logic [1:0][15:0] domain_o,output logic [31:0] epoch_o,
  output logic [1:0] trap_wait_o,vector_busy_o,
  output logic [15:0] vstart_o[2],vl_o[2],
  output cpu17_pkg::counts_t counts_o[2],
  output cpu07_pkg::predictor_debug_t predictor_o[2],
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
  logic smt_q,solo_q;
  logic [2:0] tuning_q;
  logic [1:0] reservation_clear;
  logic [31:0] epoch_q;
  typedef enum logic [1:0] {RUN,DRAIN,SCRUB} mode_t;
  mode_t state_q;
  switch_t pending_q;
  logic [1:0] quiet;
  wire tile_reset_n=rst_ni && state_q!=SCRUB;
  assign enabled_o={tile_reset_n && (smt_q || solo_q),tile_reset_n && (smt_q || !solo_q)};
  assign epoch_o=epoch_q;
  assign draining_o=state_q==DRAIN;
  assign switch_ready_o=rst_ni && state_q==RUN;

  logic [1:0] offer,serial_fire,serial_accept,local_valid,returned,take,occupied,recycle;
  cpu05_pkg::mem_req_t request[2];
  cpu05_pkg::mem_rsp_t response[2];
  issue_t issue[2][FU_COUNT];
  result_t completed[2][FU_COUNT],serial[2];
  logic [FU_COUNT-1:0] consume[2],accepted[2];
  logic [PORTS-1:0] grant[2];

  beat_t beat[2];
  beat_result_t beat_result;
  logic [1:0] beat_grant;
  logic [WIDTH-1:0] dispatch[2],admit[2];
  demand_t demand[2][WIDTH];
  cut_t cut[2];
  event_t allocated[2][WIDTH],retired[2][WIDTH];
  allocation_t allocation[2][WIDTH];
  logic [3:0] occupancy[2];
  // Domain changes are destructive context switches. First stop dispatch
  // and drain old work using the old domain. One scrub edge resets the
  // entire tile before a fresh epoch, mode and domains become observable.
  always_ff @(posedge clk_i) begin
    switch_done_o<=0;
    switch_reject_o<=0;
    if(!rst_ni) begin
      state_q<=RUN;
      smt_q<=smt_enable_i;
      solo_q<=solo_hart_i;
      tuning_q<=tuning_i;
      epoch_q<=epoch_i;
      domain_o<=0;
      pending_q<='0;
    end else case(state_q)
      RUN: if(switch_i.valid) begin
        if(switch_i.epoch<=epoch_q || (switch_i.smt && switch_i.domain[0]!=switch_i.domain[1]))
          switch_reject_o<=1;
        else begin pending_q<=switch_i;state_q<=DRAIN;end
      end
      DRAIN: if(&(quiet | ~enabled_o) && !req_valid_o && !(|occupied) &&
               occupancy[0]==0 && occupancy[1]==0) state_q<=SCRUB;
      SCRUB: begin
        smt_q<=pending_q.smt;
        solo_q<=0;
        epoch_q<=pending_q.epoch;
        domain_o<=pending_q.domain;
        state_q<=RUN;
        switch_done_o<=1;
      end
      default:state_q<=SCRUB;
    endcase
  end
  cpu17_pool #(.WIDTH(WIDTH)) pool(.static_i(tuning_q[1]),.clk_i,.rst_ni(tile_reset_n),.epoch_i(epoch_q),
    .enabled_i(enabled_o),.offer_i(dispatch),.need_i(demand),.admit_o(admit),
    .alloc_i(allocated),.retire_i(retired),.cut_i(cut),.slot_o(),.counts_o,.free_o(),.kill_o());
  cpu17_fetch frontend(.round_robin_i(tuning_q[0]),.clk_i,.rst_ni(tile_reset_n),.eligible_i(offer & enabled_o),
    .occupancy_i(occupancy),.grant_o(fetch_o));
  cpu17_lanes #(.LANES(LANES)) vector_cluster(.clk_i,.rst_ni(tile_reset_n),.beat_i(beat),
    .grant_o(beat_grant),.result_o(beat_result),.lane_conflict_o(),.bank_conflict_o());
  cpu17_execution execution(.clk_i,.rst_ni(tile_reset_n),.epoch_i(epoch_q),.issue_i(issue),
    .grant_o(grant),.serial_fire_i(serial_fire),.serial_i(serial),.serial_ready_o(serial_accept),
    .result_o(completed),.ready_i(consume),.owner_o(),.reserved_o());
  request_t outbound;
  response_t inbound;
  logic out_valid,out_ready,in_valid,in_ready;
  cpu17_memory #(.DEPTH(SHARED ? 4 : 1)) memory(
    .clk_i,.rst_ni(tile_reset_n),.epoch_i(epoch_q),.valid_i(local_valid & enabled_o),
    .grant_o(mem_grant_o),.req_i(request),.returned_o(returned),.take_i(take),.rsp_o(response),
    .valid_o(out_valid),.ready_i(out_ready),.req_o(outbound),.rsp_valid_i(in_valid),
    .rsp_ready_o(in_ready),.rsp_i(inbound),.stale_o,.occupied_o(occupied),.exhausted_o,.depth_o);
  assign req_o=outbound;
  if(SHARED) begin: shared_data
    // System RAM unifies instruction fetch, translation walks, demand,
    // runahead and vector accesses. Out-of-range requests go to the bus.
    wire local_access=SYSTEM_RAM ? outbound.payload.addr[63:24]==40'h80 :
                      !outbound.payload.instruction &&
                      outbound.payload.addr[63:10]==SHARED_BASE[63:10];
    logic home_ready,home_valid;
    logic [1:0] accept;
    response_t home_reply;
    assign req_valid_o=out_valid && !local_access;
    assign out_ready=local_access ? home_ready : req_ready_i;
    cpu17_home #(.SYSTEM_RAM(SYSTEM_RAM)) home(.clk_i,.rst_ni(tile_reset_n),.clear_i(reservation_clear),
      .valid_i(out_valid && local_access),.ready_o(home_ready),.req_i(outbound),
      .delay_i(home_delay_i),.valid_o(home_valid),.ready_i(accept[1]),.rsp_o(home_reply),
      .peer_valid_i,.peer_ready_o,.peer_word_i,.peer_data_i,.peer_mask_i,
      .probe_o,.probe_addr_o,.occupancy_o(home_occupancy_o));
    cpu17_rr returns(.clk_i,.rst_ni(tile_reset_n),.available_i(in_ready),
      .eligible_i({home_valid,rsp_valid_i}),.grant_o(accept));
    assign in_valid=|accept;
    assign inbound=accept[1] ? home_reply : rsp_i;
    assign rsp_ready_o=accept[0];
  end else begin: private_data
    assign req_valid_o=out_valid;
    assign out_ready=req_ready_i;
    assign in_valid=rsp_valid_i;
    assign inbound=rsp_i;
    assign rsp_ready_o=in_ready;
    assign peer_ready_o=0;
    assign probe_o=0;
    assign probe_addr_o=0;
    assign home_occupancy_o=0;
  end

  for (genvar h=0;h<2;h++) begin: hart_state
    assign occupancy[h]=counts_o[h][ROB];
    for(genvar l=0;l<WIDTH;l++) begin: events
      assign allocated[h][l]='{allocation[h][l].valid,allocation[h][l].token};
    end
    // Rename, ROB, retirement, private vector service, privilege and
    // recovery have no cross-hart age comparison or global commit stall.
    cpu17_thread #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.VLEN(VLEN),.LANES(LANES),
      .HART_ID(64'(h)),.RUNAHEAD_THRESHOLD(RUNAHEAD_THRESHOLD),.RESET_PC(RESET_PC),.TRANSPORT_MAX_TAGS(TRANSPORT_MAX_TAGS)) thread_state(
      .clk_i,.rst_ni(enabled_o[h]),.time_i,.irq_i(irq_i[h]),.boot_epoch_i(epoch_q),
      .beat_o(beat[h]),.beat_i(beat_result),.beat_grant_i(beat_grant[h]),
      .vstart_o(vstart_o[h]),.vl_o(vl_o[h]),.vector_busy_o(vector_busy_o[h]),
      .admit_i(admit[h]),.release_o(retired[h]),.demand_o(demand[h]),.cut_o(cut[h]),
      .trap_wait_o(trap_wait_o[h]),.fetch_offer_o(offer[h]),.fetch_grant_i(fetch_o[h]),.shared_ready_i(grant[h]),
      .completed_i(completed[h]),.serial_result_o(serial[h]),.serial_accept_i(serial_accept[h]),
      .issue_o(issue[h]),.issue_ready_o(accepted[h]),.result_ready_o(consume[h]),
      .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
      .predictive_enable_i(1'b0),.value_prediction_enable_i(SPECULATE),.runahead_enable_i(SHARED && tuning_q[2]),
      .quiesce_i(draining_o),.warm_reset_i(1'b0),.external_coherent_idle_i(!occupied[h]),
      .transport_recycle_ack_i(recycle[h]),.transport_recycle_request_o(recycle[h]),
      .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
      .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
      .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
      .commit_ready_i(commit_ready_i[h]),.memory_policy_i(SPECULATE ? cpu11_pkg::MEM_BLIND : cpu11_pkg::MEM_CONSERVATIVE),
      .snoop_valid_i(probe_o),.snoop_addr_i(probe_addr_o),.req_valid_o(local_valid[h]),
      .req_ready_i(mem_grant_o[h]),.req_o(request[h]),.rsp_valid_i(returned[h]),
      .rsp_ready_o(take[h]),.rsp_i(response[h]),.retire_o(retire_o[h]),
      .csr_state_o(csr_o[h]),.halted_o(halted_o[h]),
      // Unused private debug and policy outputs.
      .policy_debug_o(),.runahead_debug_o(runahead_o[h]),.runahead_pseudo_o(),
      .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_architectural_o(),
      .runahead_admit_o(),.runahead_send_o(),.runahead_response_o(),
      .value_prediction_debug_o(),.value_prediction_use_o(),.transport_recycles_o(),
      .quiescent_o(quiet[h]),.warm_reset_done_o(),.core_reset_no(),
      .admission_stop_o(),.dispatch_blocked_o(),.dispatch_offer_o(dispatch[h]),
      .occupied_o(),.reset_debug_o(),.prediction_o(),
      .prediction_cancel_o(),.prediction_debug_o(),.durable_result_o(),
      .durable_accept_o(),.completion_debug_o(),.launch_event_o(),
      .arrival_event_o(),.cancel_event_o(),.wait_event_o(),
      .write_event_o(),.fabric_debug_o(),.allocation_cluster_o(),
      .issue_cluster_o(),.agu_event_o(),.store_data_event_o(),
      .translation_enqueue_o(),.translation_accept_o(),.cache_accept_o(),
      .memory_capacity_o(),.reservation_clear_o(reservation_clear[h]),.retire_token_o(),
      .debug_o(),.allocation_o(allocation[h]),.live_o(),
      .result_o(),.memory_result_o(),.memory_result_ready_o(),
      .memory_issue_o(),.memory_token_o(),.memory_event_o(),
      .memory_completion_o(),.memory_replay_o(),.memory_translation_o(),
      .memory_debug_o(),.recover_valid_o(),.recover_pc_o(),
      .recover_token_o(),.recover_inclusive_o(),.predictor_debug_o(predictor_o[h]),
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
