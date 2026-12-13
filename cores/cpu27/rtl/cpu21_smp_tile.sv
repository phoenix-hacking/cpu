`timescale 1ns/1ps
// Optional observation outputs are intentionally unconnected.
/* verilator lint_off PINCONNECTEMPTY */
// Reserved sharing profile. Both contexts share one fetch admission, one
// arithmetic cluster and one tagged memory port. Reset samples the mode
// and provider generation. Only the whole tile may be reset in this profile.
module cpu21_smp_tile #(
  parameter int WIDTH=4,ENTRIES=8,VLEN=256,LANES=2,
  parameter logic [63:0] RESET_PC=64'h8000_0000,
  parameter bit SPECULATE=0,COMPACT=0,
  parameter int RUNAHEAD_THRESHOLD=24,
  parameter int TRANSPORT_MAX_TAGS=65536
)(
  input logic clk_i,rst_ni,fetch_enable_i,smt_enable_i,solo_hart_i,input logic [31:0] epoch_i,
  input cpu17_pkg::switch_t switch_i,
  // Cold-sampled options [2] runahead, [1] fixed partitions, [0] RR fetch.
  input logic [2:0] tuning_i,
  input logic [5:0] tile_id_i,input logic flush_i,freeze_i,output logic quiet_o,
  input logic [3:0][20:0] writes_i,
  input logic snoop_i,input logic [63:0] snoop_addr_i,
  output logic [3:0] depth_o[2],
  output cpu15_runahead_system_pkg::runahead_debug_t runahead_o[2],
  output logic switch_ready_o,switch_done_o,switch_reject_o,draining_o,
  output logic [1:0][15:0] domain_o,output logic [31:0] epoch_o,
  output logic [1:0] trap_wait_o,vector_busy_o,
  output logic [15:0] vstart_o[2],vl_o[2],
  output cpu17_pkg::counts_t counts_o[2],
  output cpu07_pkg::predictor_debug_t predictor_o[2],
  input logic [11:0] irq_i[2],input logic [63:0] time_i,
  output logic [1:0] ras_o,input logic [1:0][3:0] check_xor_i,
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
  assign quiet_o=&(quiet | ~enabled_o) && !req_valid_o && !(|occupied) &&
                   occupancy[0]==0 && occupancy[1]==0;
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
  cpu17_fetch frontend(.round_robin_i(tuning_q[0]),.clk_i,.rst_ni(tile_reset_n),.eligible_i(offer & enabled_o & {2{fetch_enable_i}}),
    .occupancy_i(occupancy),.grant_o(fetch_o));
  cpu17_lanes #(.LANES(LANES)) vector_cluster(.clk_i,.rst_ni(tile_reset_n),.beat_i(beat),
    .grant_o(beat_grant),.result_o(beat_result),.lane_conflict_o(),.bank_conflict_o());
  cpu17_execution execution(.clk_i,.rst_ni(tile_reset_n),.epoch_i(epoch_q),.issue_i(issue),
    .grant_o(grant),.serial_fire_i(serial_fire),.serial_i(serial),.serial_ready_o(serial_accept),
    .result_o(completed),.ready_i(consume),.owner_o(),.reserved_o());
  request_t outbound;
  response_t inbound;
  logic out_valid,out_ready,in_valid,in_ready;
  cpu17_memory #(.DEPTH(4)) memory(
    .clk_i,.rst_ni(tile_reset_n),.epoch_i(epoch_q),.valid_i(local_valid & enabled_o),
    .grant_o(mem_grant_o),.req_i(request),.returned_o(returned),.take_i(take),.rsp_o(response),
    .valid_o(out_valid),.ready_i(out_ready),.req_o(outbound),.rsp_valid_i(in_valid),
    .rsp_ready_o(in_ready),.rsp_i(inbound),.stale_o,.occupied_o(occupied),.exhausted_o,.depth_o);
  assign req_o=outbound;
  assign req_valid_o=out_valid;
  assign out_ready=req_ready_i;
  assign in_valid=rsp_valid_i;
  assign inbound=rsp_i;
  assign rsp_ready_o=in_ready;

  // PMP writes are serializing. Separate the contexts whenever the
  // protection maps differ, even when root and ASID happen to agree.
  cpu21_smp_vm_pkg::port_in_t [1:0] vm_local,vm_request;
  cpu21_smp_vm_pkg::port_out_t [1:0] vm_reply;
  wire separate=csr_o[0].pmpcfg!=csr_o[1].pmpcfg || csr_o[0].pmpaddr!=csr_o[1].pmpaddr;
  cpu21_smp_ptw_cluster translation(.clk_i,.rst_ni(tile_reset_n),.warm_i(1'b0),.cancel_i('0),
    .in_i(vm_request),.out_o(vm_reply),.idle_o(),.canceled_o());
  for (genvar h=0;h<2;h++) begin: hart_state
    always_comb begin
      vm_request[h]=vm_local[h];
      vm_request[h].fence=vm_local[h].fence || flush_i;
      // Use disjoint namespaces for shared, private-0 and private-1.
      // A sibling can change its PMP while a restarted walk still holds
      // the old shared key. A domain switch always scrubs the whole tile.
      vm_request[h].q.domain=separate ? {1'b1,15'b0,1'(h)} : {1'b0,domain_o[h]};
      vm_request[h].valid=vm_local[h].valid && enabled_o[h];
    end
    assign occupancy[h]=counts_o[h][ROB];
    for(genvar l=0;l<WIDTH;l++) begin: events
      assign allocated[h][l]='{allocation[h][l].valid,allocation[h][l].token};
    end
    // Rename, ROB, retirement, private vector service, privilege and
    // recovery have no cross-hart age comparison or global commit stall.
    cpu17_thread #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),
      .OPCACHE_SETS(COMPACT ? 2 : 4),.OPCACHE_WAYS(COMPACT ? 1 : 2),
      .VLEN(VLEN),.LANES(LANES),
      .HART_ID(64'(h)),.RUNAHEAD_THRESHOLD(RUNAHEAD_THRESHOLD),.RESET_PC(RESET_PC),.TRANSPORT_MAX_TAGS(TRANSPORT_MAX_TAGS)) thread_state(
      .ras_o(ras_o[h]),.check_xor_i(check_xor_i[h]),
      .vm_o(vm_local[h]),.vm_i(vm_reply[h]),
      .tile_id_i,.clk_i,.rst_ni(enabled_o[h]),.time_i,.irq_i(irq_i[h]),.boot_epoch_i(epoch_q),
      .beat_o(beat[h]),.beat_i(beat_result),.beat_grant_i(beat_grant[h]),
      .vstart_o(vstart_o[h]),.vl_o(vl_o[h]),.vector_busy_o(vector_busy_o[h]),
      .admit_i(admit[h]),.release_o(retired[h]),.demand_o(demand[h]),.cut_o(cut[h]),
      .trap_wait_o(trap_wait_o[h]),.fetch_offer_o(offer[h]),.fetch_grant_i(fetch_o[h]),.shared_ready_i(grant[h]),
      .completed_i(completed[h]),.serial_result_o(serial[h]),.serial_accept_i(serial_accept[h]),
      .issue_o(issue[h]),.issue_ready_o(accepted[h]),.result_ready_o(consume[h]),
      .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
      .predictive_enable_i(1'b0),.value_prediction_enable_i(SPECULATE),.runahead_enable_i(tuning_q[2]),
      .quiesce_i(draining_o || freeze_i),.warm_reset_i(1'b0),.external_coherent_idle_i(!occupied[h]),
      .transport_recycle_ack_i(recycle[h]),.transport_recycle_request_o(recycle[h]),
      .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
      .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
      .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
      .commit_ready_i(commit_ready_i[h]),.memory_policy_i(SPECULATE ? cpu11_pkg::MEM_BLIND : cpu11_pkg::MEM_CONSERVATIVE),
      .writes_i,.snoop_valid_i(snoop_i),.snoop_addr_i(snoop_addr_i),.req_valid_o(local_valid[h]),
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
