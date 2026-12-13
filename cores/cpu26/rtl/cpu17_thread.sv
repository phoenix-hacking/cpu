`timescale 1ns/1ps
// Private CPU17 thread state based on the CPU16 host with real value prediction and a sequential runahead
// exploration engine. Explicit architectural checkpoint restoration, reserved
// tagged memory ownership and coherent cache fills define the new boundaries.
// Existing runtime configurations remain stable per run.
module cpu17_thread #(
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
  input logic [5:0] tile_id_i,
  output cpu21_smp_vm_pkg::port_in_t vm_o,input cpu21_smp_vm_pkg::port_out_t vm_i,
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  output cpu17_pkg::beat_t beat_o,input cpu17_pkg::beat_result_t beat_i,
  input logic beat_grant_i,output logic vector_busy_o,output logic [15:0] vstart_o,vl_o,
  input logic [WIDTH-1:0] admit_i,
  output cpu17_pkg::demand_t demand_o[WIDTH],
  output cpu17_pkg::event_t release_o[WIDTH],
  output cpu17_pkg::cut_t cut_o,
  output logic trap_wait_o,
  input logic [31:0] boot_epoch_i,
  output logic fetch_offer_o,input logic fetch_grant_i,
  input logic [cpu08_pkg::FU_COUNT-2:0] shared_ready_i,
  input cpu08_pkg::result_t completed_i[cpu08_pkg::FU_COUNT],
  output cpu08_pkg::result_t serial_result_o,input logic serial_accept_i,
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
  output logic ras_o,input logic [3:0] check_xor_i,
  input logic prediction_enable_i,gshare_i,commit_ready_i,input cpu11_pkg::memory_policy_t memory_policy_i,
  input logic [3:0][20:0] writes_i,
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
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  logic ra_barrier,ra_enter,ra_restore,ra_active,ra_redirect;
  cpu15_policy_pkg::policy_debug_t policy_state;
  logic[1:0] policy_effective_privilege;
  logic[15:0] policy_domain;
  logic policy_value_enable,policy_runahead_enable;
  assign policy_effective_privilege=csr_state_o.privilege==PRIV_M&&csr_state_o.mstatus[17]?
    csr_state_o.mstatus[12:11]:csr_state_o.privilege;
  assign policy_domain={2'b00,policy_effective_privilege,policy_state.label};
  assign policy_value_enable=value_prediction_enable_i&&policy_state.control[0];
  assign policy_runahead_enable=runahead_enable_i&&policy_state.control[1];
  always_comb begin
    policy_debug_o=policy_state;policy_debug_o.domain=policy_domain;
    policy_debug_o.effective_privilege=policy_effective_privilege;
    policy_debug_o.value_enable=policy_value_enable;policy_debug_o.runahead_enable=policy_runahead_enable;
  end

  logic[63:0] ra_redirect_pc,ra_redirect_token;
  uop_t dispatch[WIDTH];logic[WIDTH-1:0] dispatch_valid,dispatch_ready;
  logic[WIDTH-1:0] admitted_dispatch_valid,backend_dispatch_ready;
  assign admitted_dispatch_valid=(admission_stop_o||ra_barrier)?'0:(dispatch_valid & admit_i);
  assign dispatch_ready=(admission_stop_o||ra_barrier)?'0:(backend_dispatch_ready & admit_i);
  assign dispatch_blocked_o=admission_stop_o&&(|dispatch_valid);
  assign dispatch_offer_o=dispatch_valid;
  retire_t retired[WIDTH];logic[63:0] retired_token[WIDTH];logic[WIDTH-1:0] committed;
  for(genvar c=0;c<WIDTH;c++)begin: commit_observation
    assign committed[c]=retired[c].valid;
    assign release_o[c]='{retired[c].valid,retired_token[c]};
    assign demand_o[c]=cpu17_pkg::classify(dispatch[c]);
  end
  logic from_value;
  logic backend_redirect,backend_inclusive,empty,service_redirect,invalidate,cache_invalidate;
  logic[63:0] backend_pc,backend_token,service_pc,x_snapshot[32],f_snapshot[32];
  logic fetch_valid,fetch_ready,fetch_rsp_valid,fetch_rsp_ready;
  fetch_req_t fetch_req;fetch_rsp_t fetch_rsp;
  logic translate_valid,translate_ready,translate_rsp_valid,translate_rsp_ready;
  translate_req_t translate_req;translate_rsp_t translate_rsp;
  logic service_translate_valid,service_translate_ready,service_translate_rsp_valid,service_translate_rsp_ready;
  translate_req_t service_translate_req;translate_rsp_t service_translate_rsp;
  logic search_active;logic[LSQ_ENTRIES-1:0] search_mask;logic[15:0] search_cursor;
  logic[63:0] search_cycles,search_candidates,search_limited;
  logic dtlb_lookup,dtlb_fill,dtlb_denied,dtlb_walk;logic[1:0] dtlb_responses;
  logic[63:0] dtlb_accepted,dtlb_hits,dtlb_misses,dtlb_fills,dtlb_faults,dtlb_port_stalls,dtlb_walk_stalls,dtlb_under_walk,dtlb_flushes;
  logic[DATA_BANKS-1:0] demand_bank,refill_bank,denied_bank;
  logic[63:0] data_bank_conflicts,data_bank_reads,data_bank_writes;
  logic data_valid,data_ready,data_rsp_valid,data_rsp_ready,lower_valid,lower_ready,lower_rsp_valid,lower_rsp_ready;
  data_req_t data_req,lower_req;data_rsp_t data_rsp,lower_rsp;
  logic memory_issue,replay_valid;logic[63:0] memory_token,replay_token,replay_pc;
  logic irq_pending,wake;logic[63:0] irq_cause,translations,prefetch_drops;
  logic[63:0] cache_hits,cache_misses,cache_merges,cache_stale;logic[15:0] mshr_occupancy,max_mshr_occupancy;
  memory_debug_t lsq_debug;
  cpu15_integration_pkg::prediction_candidate_t value_prediction_candidate;
  logic value_prediction_query_valid,value_prediction_store_block,value_prediction_busy;
  logic value_prediction_order_valid,value_prediction_order_ok,value_table_flush;
  logic[63:0] value_prediction_query_token,value_prediction_order_token;
  // A plain FENCE orders the same fixed address domain; it does not discard
  // learned values. Traps, context/translation changes and FENCE.I do flush.
  assign value_table_flush=invalidate&&!(retired[0].valid&&!retired[0].trap&&
    retired[0].insn[6:0]==7'h0f&&retired[0].insn[14:12]==0);
  cpu13_fusion_pkg::fusion_request_t fused_owner;

  assign memory_issue_o=memory_issue;assign memory_token_o=memory_token;
  assign recover_valid_o=service_redirect||ra_redirect||backend_redirect;
  assign recover_pc_o=service_redirect?service_pc:(ra_redirect?ra_redirect_pc:backend_pc);
  assign recover_token_o=service_redirect?64'b0:(ra_redirect?ra_redirect_token:backend_token);
  assign recover_inclusive_o=service_redirect||ra_redirect||backend_inclusive;
  always_comb begin
    cut_o.valid=recover_valid_o;
    cut_o.token=recover_token_o;
    if (!recover_inclusive_o) cut_o.kind=cpu17_pkg::BRANCH;
    else if (recover_token_o==0) cut_o.kind=cpu17_pkg::FLUSH;
    else cut_o.kind=from_value ? cpu17_pkg::VALUE_REPLAY : cpu17_pkg::LOAD_REPLAY;
  end
  cpu15_replay_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.BANKS(BANKS),.HART_ID(HART_ID),
    .VALUE_PREDICTOR_ENTRIES(VALUE_PREDICTOR_ENTRIES),.VALUE_PREDICTOR_THRESHOLD(VALUE_PREDICTOR_THRESHOLD)) backend(
    .ras_o,.check_xor_i,
    .clk_i,.rst_ni(core_reset_no),.trap_wait_o,.from_value_o(from_value),.predictive_enable_i,
    .selective_context_ok_i(!irq_pending&&!ra_barrier&&!admission_stop_o),.prediction_o,.prediction_cancel_o,.prediction_debug_o,.fusion_enable_i,.single_step_i,
    .runahead_restore_i(ra_restore),.runahead_restore_x_i(ra_restore_x),.runahead_restore_f_i(ra_restore_f),
    .runahead_head_o(ra_head),.runahead_head_rd_o(ra_head_rd),.runahead_head_length_o(ra_head_length),.runahead_head_issued_o(ra_head_issued),
    .value_prediction_enable_i(policy_value_enable&&!ra_barrier),.value_domain_i(policy_domain),.value_table_flush_i(value_table_flush),.value_epoch_i(reset_debug_o.warm_resets),
    .value_prediction_debug_o,.value_prediction_use_o,
    .value_prediction_candidate_i(value_prediction_candidate),
    .value_prediction_query_valid_o(value_prediction_query_valid),.value_prediction_query_token_o(value_prediction_query_token),
    .value_prediction_store_block_o(value_prediction_store_block),.value_prediction_busy_o(value_prediction_busy),
    .value_prediction_order_valid_i(value_prediction_order_valid),.value_prediction_order_ok_i(value_prediction_order_ok),
    .value_prediction_order_token_i(value_prediction_order_token),
    .value_recover_valid_i(recover_valid_o),.value_recover_inclusive_i(recover_inclusive_o),
    .value_recover_token_i(recover_token_o),.value_recover_pc_i(recover_pc_o),
    .mode_i,.steering_i,.writeback_enable_i,.read_port_limit_i,.write_port_limit_i,.remote_port_limit_i,.local_latency_i,.remote_latency_i,
    .durable_result_o,.durable_accept_o,.completion_debug_o,
    .launch_event_o,.arrival_event_o,.cancel_event_o,.wait_event_o,.write_event_o,.fabric_debug_o,
    .allocation_cluster_o,.issue_cluster_o,
    .fusion_issue_o,.fusion_issue_ready_i(fusion_issue_ready_o),.fusion_result_i(fusion_result_o),.fusion_result_ready_o,.fusion_debug_o,
    .dispatch_valid_i(admitted_dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(backend_dispatch_ready),
    .issue_ready_i(issue_ready_o),.issue_o,.result_i(result_o),.result_ready_o,.commit_ready_i(commit_ready_i&&!ra_barrier),.flush_i(ra_enter||ra_restore),
    .memory_issue_i(memory_issue),.memory_token_i(memory_token),.memory_result_i(memory_result_o),.memory_result_ready_o,
    .replay_valid_i(replay_valid),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o,
    .retire_o(retired),.retire_token_o(retired_token),.redirect_valid_o(backend_redirect),.redirect_pc_o(backend_pc),
    .redirect_token_o(backend_token),.redirect_inclusive_o(backend_inclusive),.empty_o(empty),
    .x_o(x_snapshot),.f_o(f_snapshot),.allocation_o,.debug_o);
  cpu14_frontend #(.RESET_PC(RESET_PC),.WIDTH(WIDTH),.FTQ_ENTRIES(FTQ_ENTRIES),.IC_WORDS(IC_WORDS),.FETCH_SLOTS(FETCH_SLOTS),.BACKING_LATENCY(BACKING_LATENCY),.OPCACHE_SETS(OPCACHE_SETS),.OPCACHE_WAYS(OPCACHE_WAYS)) frontend(
    .clk_i,.rst_ni(core_reset_no),.opcache_enable_i,.opcache_debug_o,.opcache_events_o,.csr_state_i(csr_state_o),.irq_pending_i(irq_pending),.wake_i(wake),.sleep_i(halted_o||admission_stop_o||ra_barrier),.irq_cause_i(irq_cause),
    .prediction_enable_i,.gshare_i,.prefetch_enable_i(PREFETCH_ENABLE),.memory_pressure_i(8'(mshr_occupancy)),.fetch_valid_o(fetch_valid),.fetch_ready_i(fetch_ready),.fetch_req_o(fetch_req),
    .fetch_rsp_valid_i(fetch_rsp_valid),.fetch_rsp_ready_o(fetch_rsp_ready),.fetch_rsp_i(fetch_rsp),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready),.dispatch_o(dispatch),.retire_i(retire_o),.retire_token_i(retire_token_o),.commit_valid_i(committed),.commit_token_i(retired_token),.allocation_i(allocation_o),
    .issue_i(issue_o),.issue_ready_i(issue_ready_o),.result_i(result_o),.result_ready_i(result_ready_o),
    .redirect_valid_i(recover_valid_o),.redirect_pc_i(recover_pc_o),.recover_token_i(recover_token_o),.recover_inclusive_i(recover_inclusive_o),.invalidate_i(invalidate),.empty_i(empty),.backend_occupancy_i(debug_o.occupancy),
    .predictor_debug_o,.frontend_debug_o,.events_o(front_event_o),.fetches_o,.dispatch_pairs_o,.fetch_discards_o,.context_flushes_o);
  cpu13_fused_execute fused_execution(.clk_i,.rst_ni(core_reset_no),.request_i(fusion_issue_o),.ready_o(fusion_issue_ready_o),
    .result_o(fusion_result_o),.result_ready_i(fusion_result_ready_o),.accepted_operations_o(fused_operations_o),.owner_o(fused_owner));
  assign issue_ready_o[FU_COUNT-2:0]=shared_ready_i;
  assign result_o=completed_i;
  cpu15_memory_pipeline #(.ROB_ENTRIES(ENTRIES),.LSQ_ENTRIES(LSQ_ENTRIES),.AGU_PORTS(AGU_PORTS),
    .STORE_DATA_PORTS(STORE_DATA_PORTS),.XLATE_DEPTH(XLATE_DEPTH),.SEARCH_PORTS(LSQ_SEARCH_PORTS)) lsq(
    .clk_i,.rst_ni(core_reset_no),.policy_i(memory_policy_i),.live_i(live_o),.writes_i,.snoop_valid_i,.snoop_addr_i,
    .value_prediction_query_valid_i(value_prediction_query_valid),.value_prediction_query_token_i(value_prediction_query_token),
    .value_prediction_store_block_i(value_prediction_store_block||ra_barrier),.value_prediction_candidate_o(value_prediction_candidate),
    .value_prediction_order_valid_o(value_prediction_order_valid),.value_prediction_order_ok_o(value_prediction_order_ok),
    .value_prediction_order_token_o(value_prediction_order_token),
    .translate_valid_o(translate_valid),.translate_ready_i(translate_ready),.translate_req_o(translate_req),
    .translate_rsp_valid_i(translate_rsp_valid),.translate_rsp_ready_o(translate_rsp_ready),.translate_rsp_i(translate_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data_req),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(memory_result_o),.result_ready_i(memory_result_ready_o),.issue_o(memory_issue),.issue_token_o(memory_token),
    .replay_valid_o(replay_valid),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(memory_event_o),.completion_o(memory_completion_o),.replay_o(memory_replay_o),.translation_o(memory_translation_o),.debug_o(lsq_debug),
    .agu_event_o,.store_data_event_o,.translation_enqueue_o,.translation_accept_o,.cache_accept_o,.capacity_o(memory_capacity_o),
    .search_active_o(search_active),.search_mask_o(search_mask),.search_cursor_o(search_cursor),
    .search_cycles_o(search_cycles),.search_candidates_o(search_candidates),.search_limited_cycles_o(search_limited));
  cpu15_runahead_dcache #(.ENTRIES(ENTRIES),.LINES(CACHE_LINES),.MSHRS(MSHRS),.DATA_BANKS(DATA_BANKS),.DATA_PORTS(DATA_PORTS)) dcache(
    .clk_i,.rst_ni(core_reset_no),.live_i(live_o),.invalidate_i(cache_invalidate),.snoop_valid_i,.snoop_addr_i,
    .prefetch_fill_valid_i(ra_fill_valid),.prefetch_fill_address_i(ra_fill_address),
    .prefetch_fill_data_i(ra_fill_data),.prefetch_fill_version_i(ra_fill_version),
    .prefetch_fill_accepted_o(ra_fill_accepted),.prefetch_fill_rejected_o(ra_fill_rejected),
    .coherence_version_o(ra_coherence_version),
    .req_valid_i(data_valid),.req_ready_o(data_ready),.req_i(data_req),.rsp_valid_o(data_rsp_valid),.rsp_ready_i(data_rsp_ready),.rsp_o(data_rsp),
    .mem_valid_o(lower_valid),.mem_ready_i(lower_ready),.mem_req_o(lower_req),.mem_rsp_valid_i(lower_rsp_valid),.mem_rsp_ready_o(lower_rsp_ready),.mem_rsp_i(lower_rsp),
    .hits_o(cache_hits),.misses_o(cache_misses),.merges_o(cache_merges),.stale_o(cache_stale),.occupancy_o(mshr_occupancy),.max_occupancy_o(max_mshr_occupancy),
    .demand_bank_o(demand_bank),.refill_bank_o(refill_bank),.denied_bank_o(denied_bank),
    .bank_conflicts_o(data_bank_conflicts),.bank_reads_o(data_bank_reads),.bank_writes_o(data_bank_writes));
  cpu14_dtlb #(.PORTS(DTLB_PORTS)) dtlb(
    .clk_i,.rst_ni(core_reset_no),.csr_i(csr_state_o),.invalidate_i(invalidate),
    .req_valid_i(translate_valid),.req_ready_o(translate_ready),.req_i(translate_req),
    .rsp_valid_o(translate_rsp_valid),.rsp_ready_i(translate_rsp_ready),.rsp_o(translate_rsp),
    .lower_valid_o(service_translate_valid),.lower_ready_i(service_translate_ready),.lower_req_o(service_translate_req),
    .lower_rsp_valid_i(service_translate_rsp_valid),.lower_rsp_ready_o(service_translate_rsp_ready),.lower_rsp_i(service_translate_rsp),
    .lookup_o(dtlb_lookup),.fill_o(dtlb_fill),.port_denied_o(dtlb_denied),.walk_busy_o(dtlb_walk),.response_occupancy_o(dtlb_responses),
    .accepted_o(dtlb_accepted),.hits_o(dtlb_hits),.misses_o(dtlb_misses),.fills_o(dtlb_fills),.faults_o(dtlb_faults),
    .port_stalls_o(dtlb_port_stalls),.walk_stalls_o(dtlb_walk_stalls),.hits_under_walk_o(dtlb_under_walk),.context_flushes_o(dtlb_flushes));
  cpu17_service #(.VLEN(VLEN),.LANES(LANES),.WIDTH(WIDTH),.HART_ID(HART_ID)) service(.tile_id_i,.vm_o,.vm_i,
    .clk_i,.rst_ni(core_reset_no),.irq_i,.time_i,.beat_i,.beat_o,.beat_grant_i,.vector_busy_o,.vstart_o,.vl_o,.boot_epoch_i,.fetch_offer_o,.fetch_grant_i,.fetch_valid_i(fetch_valid),.fetch_ready_o(fetch_ready),.fetch_req_i(fetch_req),
    .fetch_rsp_valid_o(fetch_rsp_valid),.fetch_rsp_ready_i(fetch_rsp_ready),.fetch_rsp_o(fetch_rsp),
    .translate_valid_i(service_translate_valid),.translate_ready_o(service_translate_ready),.translate_req_i(service_translate_req),
    .translate_rsp_valid_o(service_translate_rsp_valid),.translate_rsp_ready_i(service_translate_rsp_ready),.translate_rsp_o(service_translate_rsp),
    .data_valid_i(lower_valid),.data_ready_o(lower_ready),.data_req_i(lower_req),.data_rsp_valid_o(lower_rsp_valid),.data_rsp_ready_i(lower_rsp_ready),.data_rsp_o(lower_rsp),
    .serial_issue_i(issue_o[FU_SERIAL]),.serial_ready_o(issue_ready_o[FU_SERIAL]),.serial_result_o,.serial_result_ready_i(serial_accept_i),
    .retire_i(retired),.retire_token_i(retired_token),.retire_o,.retire_token_o,.csr_state_o,.policy_debug_o(policy_state),.irq_pending_o(irq_pending),.wake_o(wake),.sleep_o(halted_o),.irq_cause_o(irq_cause),
    .redirect_valid_o(service_redirect),.redirect_pc_o(service_pc),.invalidate_o(invalidate),.cache_invalidate_o(cache_invalidate),.reservation_clear_o,
    .req_valid_o(core_req_valid),.req_ready_i(core_req_ready),.req_o(core_req),
    .rsp_valid_i(core_rsp_valid),.rsp_ready_o(core_rsp_ready),.rsp_i(core_rsp),.service_requests_o,.translations_o(translations),.prefetch_drops_o(prefetch_drops));
  always_comb begin
    memory_debug_o=lsq_debug;memory_debug_o.cache_hits=cache_hits;memory_debug_o.cache_misses=cache_misses;
    memory_debug_o.merged_misses=cache_merges;memory_debug_o.stale_returns=lsq_debug.stale_returns+cache_stale;
    memory_debug_o.mshr_occupancy=mshr_occupancy;memory_debug_o.max_mshr_occupancy=max_mshr_occupancy;
  end
  // The guard remains in the cold domain. Count accepted obligations at every
  // request/response boundary rather than inferring idle from request-valid.
  // Quiesce freezes unaccepted frontend work while already accepted work drains.
  logic core_req_valid,core_req_ready,core_rsp_valid,core_rsp_ready;
  mem_req_t core_req;mem_rsp_t core_rsp;
  typedef struct packed {logic valid,cancellable;logic[63:0] token;} cache_obligation_t;
  cache_obligation_t cache_obligation_q[ENTRIES],cache_obligation_d[ENTRIES];
  int unsigned obligation_q[5];
  int accepted_count[5],returned_count[5];
  always_comb begin : reset_obligations
    logic owner_live,response_owner;
    int free_cache_owner;
    owner_live=0;response_owner=0;free_cache_owner=-1;
    for(int k=0;k<5;k++)begin accepted_count[k]=0;returned_count[k]=0;end
    accepted_count[0]=int'(fetch_valid&&fetch_ready);
    returned_count[0]=int'(fetch_rsp_valid&&fetch_rsp_ready);
    accepted_count[1]=int'(translate_valid&&translate_ready);
    returned_count[1]=int'(translate_rsp_valid&&translate_rsp_ready);
    accepted_count[2]=int'(data_valid&&data_ready);
    // Cacheable killed load waiters can be discarded without an upper
    // response. Their MSHR and lower transport remain separate obligations.
    // A store/uncached transfer is never retired by this cancellation path.
    for(int q=0;q<ENTRIES;q++)begin
      cache_obligation_d[q]=cache_obligation_q[q];owner_live=0;
      for(int e=0;e<ENTRIES;e++)if(live_o[e].valid&&live_o[e].token==cache_obligation_q[q].token)owner_live=1;
      if(cache_obligation_q[q].valid)begin
        if(data_rsp_valid&&data_rsp.token==cache_obligation_q[q].token)begin
          response_owner=1;
          if(data_rsp_ready)begin cache_obligation_d[q].valid=0;returned_count[2]++;end
        end else if(cache_obligation_q[q].cancellable&&!owner_live)begin
          cache_obligation_d[q].valid=0;returned_count[2]++;
        end
      end
      if(!cache_obligation_d[q].valid&&free_cache_owner<0)free_cache_owner=q;
    end
    if(data_valid&&data_ready)begin
      if(free_cache_owner>=0)begin
        cache_obligation_d[free_cache_owner].valid=1;
        cache_obligation_d[free_cache_owner].token=data_req.token;
        cache_obligation_d[free_cache_owner].cancellable=data_req.request.kind==MEM_READ&&
          (data_req.request.addr&64'hffff_ffff_8000_0000)==64'h8000_0000;
      end
    end
`ifndef SYNTHESIS
    if(core_reset_no)begin
      assert(!(data_valid&&data_ready)||free_cache_owner>=0)else $fatal(1,"CPU14_RESET_CACHE_OWNER_FULL");
      assert(!(data_rsp_valid&&data_rsp_ready)||response_owner)else $fatal(1,"CPU14_RESET_CACHE_RESPONSE_OWNER");
    end
`endif
    accepted_count[3]=int'(lower_valid&&lower_ready);
    returned_count[3]=int'(lower_rsp_valid&&lower_rsp_ready);
    for(int p=0;p<FU_COUNT;p++)begin
      if(issue_o[p].valid&&issue_ready_o[p])accepted_count[4]++;
      if(result_o[p].valid&&result_ready_o[p])returned_count[4]++;
    end
    if(fusion_issue_o.valid&&fusion_issue_ready_o)accepted_count[4]+=2;
    for(int p=0;p<2;p++)if(fusion_result_o[p].valid&&fusion_result_ready_o[p])returned_count[4]++;
    occupied_o='0;
    occupied_o[0]=!empty;
    occupied_o[1]=fabric_debug_o.pending_routes!=0||fabric_debug_o.captured_sources!=0||prediction_debug_o.pending!=0||value_prediction_busy;
    occupied_o[2]=completion_debug_o.occupancy!=0||obligation_q[4]!=0||fusion_issue_o.valid;
    for(int p=0;p<FU_COUNT;p++)occupied_o[2]|=issue_o[p].valid||result_o[p].valid;
    for(int p=0;p<2;p++)occupied_o[2]|=fusion_result_o[p].valid;
    occupied_o[3]=obligation_q[0]!=0||fetch_valid||fetch_rsp_valid;
    occupied_o[4]=obligation_q[1]!=0||translate_valid||translate_rsp_valid||memory_capacity_o.translation_occupancy!=0;
    occupied_o[5]=obligation_q[2]!=0||data_valid||data_rsp_valid||memory_result_o.valid||lsq_debug.occupancy!=0;
    occupied_o[6]=obligation_q[3]!=0||lower_valid||lower_rsp_valid||mshr_occupancy!=0;
    occupied_o[7]=snoop_valid_i||ra_active||ra_adapter_occupancy!=0||ra_engine_busy;
  end
  always_ff @(posedge clk_i)begin
    if(!core_reset_no)begin
      for(int k=0;k<5;k++)obligation_q[k]<=0;
      for(int q=0;q<ENTRIES;q++)cache_obligation_q[q]<='0;
    end else begin
`ifndef SYNTHESIS
      if(admission_stop_o)for(int lane=0;lane<WIDTH;lane++)
        assert(!allocation_o[lane].valid)else $fatal(1,"CPU14_RESET_FRESH_ADMISSION");
`endif
      for(int q=0;q<ENTRIES;q++)cache_obligation_q[q]<=cache_obligation_d[q];
      for(int k=0;k<5;k++)begin
`ifndef SYNTHESIS
        assert(returned_count[k]<=int'(obligation_q[k])+accepted_count[k])
          else $fatal(1,"CPU14_RESET_RESPONSE_WITHOUT_OWNER");
`endif
        obligation_q[k]<=obligation_q[k]+32'(accepted_count[k])-32'(returned_count[k]);
`ifndef SYNTHESIS
        assert(obligation_q[k]<=64)else $fatal(1,"CPU14_RESET_OBLIGATION_OVERFLOW");
`endif
      end
    end
  end
  cpu15_policy_warm_epoch_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2)) guard(
    .clk_i,.cold_rst_ni(rst_ni),.quiesce_i,.warm_reset_i,.occupied_i(occupied_o),.external_coherent_idle_i,
    .admission_stop_o,.local_rst_no(core_reset_no),.quiescent_o,.reset_done_o(warm_reset_done_o),
    .core_req_valid_i(ra_bus_valid),.core_req_ready_o(ra_bus_ready),.core_req_i(ra_bus_request),
    .core_rsp_valid_o(ra_bus_response_valid),.core_rsp_ready_i(ra_bus_response_ready),.core_rsp_o(ra_bus_response),
    .req_valid_o,.req_ready_i,.req_o,.rsp_valid_i,.rsp_ready_o,.rsp_i,
    .recycle_ack_i(transport_recycle_ack_i),.recycle_request_o(transport_recycle_request_o),.recycles_o(transport_recycles_o),
    .outstanding_o(reset_debug_o.outstanding),.tag_exhausted_o(reset_debug_o.exhausted),
    .accepted_o(reset_debug_o.accepted),.completed_o(reset_debug_o.completed),.stale_o(reset_debug_o.stale),
    .warm_resets_o(reset_debug_o.warm_resets),.allocated_tags_o(reset_debug_o.allocated_tags));
  // Architectural runahead entry is tied to an actual translated, issued ROB
  // head LD and its currently outstanding physical data transaction. A new
  // exploration engine uses the committed image while the ordinary ROB is
  // flushed and retirement is held. All memory ownership survives that flush.
  prediction_head_t ra_head;
  logic[4:0] ra_head_rd,ra_trigger_rd_q;
  logic[2:0] ra_head_length;
  logic ra_head_issued,ra_candidate,ra_scope,ra_retry_q;
  logic[63:0] ra_wait_q,ra_wait_token_q,ra_pc_q,ra_pa_q,ra_retry_pc_q;
  value_prediction_owner_t ra_owner_q;
  request_owner_t ra_physical_owner_q,ra_pending_owner,ra_controller_owner,ra_entry_owner;
  logic ra_core_pending,ra_core_sent;
  mem_req_t ra_pending_request;
  logic[2:0] ra_state,ra_reason;
  logic ra_entry_valid,ra_entry_ready,ra_cancel,ra_trigger,ra_trigger_q,ra_trigger_ready,ra_trigger_accepted,ra_trigger_rejected;
  logic ra_checkpoint_valid,ra_ack_accepted,ra_ack_rejected,ra_ack_ready;
  request_owner_t ra_checkpoint_owner,ra_restore_owner,ra_engine_owner,ra_response_owner;
  logic[4095:0] ra_committed_image,ra_saved_image_q,ra_restore_image;
  logic[63:0] ra_restore_x[32],ra_restore_f[32],ra_restore_pc;
  logic ra_restore_valid,ra_normal_allow,ra_store_allow,ra_epoch_clear,ra_warm_done;
  logic ra_explore_ready,ra_response_ready,ra_response_accepted,ra_response_rejected;
  logic ra_pseudo_ready,ra_pseudo_accepted;
  logic[$clog2(EXP_SLOTS+2)-1:0] ra_outstanding;
  logic ra_engine_initialized,ra_engine_busy,ra_engine_stop,ra_engine_pseudo_valid;
  logic[2:0] ra_engine_stop_reason;
  logic[63:0] ra_engine_count,ra_engine_pc;
  logic ra_engine_valid,ra_engine_ready,ra_engine_instruction;
  logic[CONTEXT_W-1:0] ra_engine_context,ra_engine_response_context;
  logic[63:0] ra_engine_sequence,ra_engine_address,ra_engine_response_sequence,ra_engine_response_data;
  logic ra_engine_response_valid,ra_engine_response_ready,ra_engine_response_instruction,ra_engine_response_error;
  logic ra_fetch_accepted,ra_fetch_rejected;
  logic ra_bus_valid,ra_bus_ready,ra_bus_response_valid,ra_bus_response_ready;
  mem_req_t ra_bus_request;
  mem_rsp_t ra_bus_response;
  logic ra_fill_valid,ra_fill_accepted,ra_fill_rejected;
  logic[63:0] ra_fill_address,ra_fill_data,ra_fill_version,ra_coherence_version;
  logic[15:0] ra_adapter_occupancy,ra_exploration_occupancy;
  logic[63:0] ra_entries_q,ra_restores_q,ra_pseudos_q,ra_fills_q,ra_drops_q,ra_minstret_q;
  logic ra_controller_rst_q;
  // Match the core's synchronous reset boundary to the standalone components'
  // asynchronous resets. They are released one edge after the core is released.
  always_ff @(posedge clk_i)begin
    if(!core_reset_no)ra_controller_rst_q<=0;
    else ra_controller_rst_q<=1;
  end
  assign ra_scope=policy_runahead_enable&&mode_i==0&&!single_step_i&&
    csr_state_o.privilege==PRIV_M&&csr_state_o.satp==0&&!csr_state_o.mstatus[17]&&csr_state_o.pmpcfg=='0;
  assign ra_candidate=ra_controller_rst_q&&ra_scope&&ra_state==0&&!admission_stop_o&&!irq_pending&&
    !value_prediction_busy&&ra_head.valid&&ra_head.eligible&&!ra_head.done&&ra_head_issued&&
    ra_head_length==4&&ra_head.pc[1:0]==0&&
    value_prediction_candidate.valid&&value_prediction_candidate.token==ra_head.owner.token&&
    ra_core_pending&&ra_core_sent&&ra_pending_request.kind==MEM_READ&&!ra_pending_request.instruction&&
    ra_pending_request.addr[63:3]==value_prediction_candidate.pa[63:3]&&
    !(ra_retry_q&&ra_head.pc==ra_retry_pc_q)&&!core_rsp_valid;
  // The LSQ blocks formation under ra_barrier, but an already offered
  // write must hold valid until accepted. Wait even on its accepting edge.
  logic held_write;
  assign held_write = data_valid && data_req.request.kind != MEM_READ;
  assign ra_entry_valid=!held_write&&ra_candidate&&ra_wait_token_q==ra_head.owner.token&&ra_wait_q>=64'(RUNAHEAD_THRESHOLD);
  assign ra_enter=ra_entry_valid&&ra_entry_ready;
  assign ra_active=ra_state!=0;
  // Mutation anchor: no architectural dispatch or retirement is permitted
  // between accepted entry and accepted architectural image restoration.
  assign ra_barrier=ra_active||ra_enter;
  assign ra_restore=ra_restore_valid&&empty;
  assign ra_redirect=ra_enter||ra_restore;
  assign ra_redirect_pc=ra_enter?ra_head.pc:ra_restore_pc;
  assign ra_redirect_token=ra_enter?ra_head.owner.token:ra_owner_q.token;
  assign ra_cancel=admission_stop_o||irq_pending||!policy_runahead_enable;
  assign ra_entry_owner={ra_head.owner,64'b0};
  assign ra_controller_owner={ra_owner_q,64'b0};
  assign ra_engine_owner={ra_engine_context,ra_engine_sequence};
  assign ra_response_owner={ra_engine_response_context,ra_engine_response_sequence};
  // Retain the accepted physical return as a registered controller event. This
  // separates memory-service readiness from the architectural retirement gate.
  assign ra_trigger=ra_trigger_q&&ra_active;
  for(genvar a=0;a<32;a++)begin: runahead_image
    assign ra_committed_image[a*64+:64]=x_snapshot[a];
    assign ra_committed_image[2048+a*64+:64]=f_snapshot[a];
    assign ra_restore_x[a]=ra_restore_image[a*64+:64];
    assign ra_restore_f[a]=ra_restore_image[2048+a*64+:64];
  end
  assign runahead_checkpoint_o=ra_checkpoint_valid?ra_committed_image:ra_saved_image_q;
  assign runahead_restore_o=ra_restore_image;
  assign runahead_architectural_o=ra_committed_image;
  cpu15_runahead_controller #(.OWNER_W(REQUEST_OWNER_W),.PC_W(64),.IMAGE_W(4096),.EXP_SLOTS(EXP_SLOTS+1)) runahead_control(
    .clk(clk_i),.rst_n(ra_controller_rst_q),.enable_i(ra_scope),.entry_valid_i(ra_entry_valid),
    .entry_at_head_i(ra_candidate),.entry_long_latency_i(ra_entry_valid),.entry_restartable_i(ra_scope),.entry_domain_ok_i(ra_scope),
    .entry_owner_i(ra_entry_owner),.entry_pc_i(ra_head.pc),.entry_ready_o(ra_entry_ready),
    .cancel_i(ra_cancel),.warm_reset_i(warm_reset_i),.budget_stop_i(ra_active&&ra_engine_stop),.warm_reset_done_o(ra_warm_done),
    .checkpoint_valid_o(ra_checkpoint_valid),.checkpoint_ready_i(1'b1),.checkpoint_owner_o(ra_checkpoint_owner),
    .committed_image_i(ra_committed_image),.checkpoint_ack_valid_i(ra_state==1&&ra_engine_initialized),
    .checkpoint_ack_ready_o(ra_ack_ready),.checkpoint_ack_owner_i(ra_controller_owner),
    .checkpoint_ack_accepted_o(ra_ack_accepted),.checkpoint_ack_rejected_o(ra_ack_rejected),
    .trigger_valid_i(ra_trigger),.trigger_ready_o(ra_trigger_ready),.trigger_owner_i(ra_controller_owner),
    .trigger_accepted_o(ra_trigger_accepted),.trigger_rejected_o(ra_trigger_rejected),.response_allow_i(1'b1),
    .explore_valid_i(ra_engine_valid&&ra_engine_ready),.explore_ready_o(ra_explore_ready),
    .explore_owner_i(ra_engine_owner),
    .response_valid_i(ra_engine_response_valid&&ra_engine_response_ready),.response_ready_o(ra_response_ready),
    .response_owner_i(ra_response_owner),.response_accepted_o(ra_response_accepted),.response_rejected_o(ra_response_rejected),
    .pseudo_valid_i(ra_engine_pseudo_valid),.pseudo_ready_o(ra_pseudo_ready),.pseudo_accepted_o(ra_pseudo_accepted),
    .restore_valid_o(ra_restore_valid),.restore_ready_i(empty),.restore_owner_o(ra_restore_owner),
    .restore_pc_o(ra_restore_pc),.restore_image_o(ra_restore_image),
    .normal_retire_allow_o(ra_normal_allow),.architectural_store_allow_o(ra_store_allow),.epoch_clear_o(ra_epoch_clear),
    .state_o(ra_state),.exit_reason_o(ra_reason),.outstanding_o(ra_outstanding));
  cpu15_runahead_engine #(.OWNER_W(CONTEXT_W),.MAX_PSEUDO(MAX_PSEUDO)) runahead_engine(
    .clk_i,.rst_ni(ra_controller_rst_q),.start_i(ra_checkpoint_valid),.active_i(ra_pseudo_ready),.clear_i(ra_restore),
    .context_i(ra_owner_q),.snapshot_x_i(x_snapshot),.trigger_pc_i(ra_pc_q),.trigger_rd_i(ra_trigger_rd_q),
    .initialized_o(ra_engine_initialized),.busy_o(ra_engine_busy),.stop_o(ra_engine_stop),.stop_reason_o(ra_engine_stop_reason),
    .pseudo_count_o(ra_engine_count),.request_valid_o(ra_engine_valid),.request_ready_i(ra_engine_ready),
    .request_instruction_o(ra_engine_instruction),.request_context_o(ra_engine_context),
    .request_sequence_o(ra_engine_sequence),.request_address_o(ra_engine_address),.request_pc_o(ra_engine_pc),
    .response_valid_i(ra_engine_response_valid),.response_ready_o(ra_engine_response_ready),
    .response_instruction_i(ra_engine_response_instruction),.response_context_i(ra_engine_response_context),
    .response_sequence_i(ra_engine_response_sequence),.response_data_i(ra_engine_response_data),.response_error_i(ra_engine_response_error),
    .fetch_response_accepted_o(ra_fetch_accepted),.fetch_response_rejected_o(ra_fetch_rejected),
    .pseudo_valid_o(ra_engine_pseudo_valid),.pseudo_ready_i(ra_pseudo_ready),.pseudo_o(runahead_pseudo_o));
  cpu15_policy_adapter #(.EXP_SLOTS(EXP_SLOTS),.HART_ID(HART_ID)) runahead_memory(
    .policy_domain_i(policy_domain),
    .clk_i,.rst_ni(ra_controller_rst_q),.explore_enable_i(ra_pseudo_ready),.cancel_explore_i(ra_cancel),
    .epoch_i(reset_debug_o.warm_resets),.coherence_version_i(ra_coherence_version),
    .core_valid_i(core_req_valid),.core_ready_o(core_req_ready),.core_request_i(core_req),
    .core_response_valid_o(core_rsp_valid),.core_response_ready_i(core_rsp_ready),.core_response_o(core_rsp),
    .engine_valid_i(ra_engine_valid&&ra_explore_ready),.engine_ready_o(ra_engine_ready),
    .engine_instruction_i(ra_engine_instruction),.engine_context_i(ra_engine_context),
    .engine_sequence_i(ra_engine_sequence),.engine_address_i(ra_engine_address),
    .engine_response_valid_o(ra_engine_response_valid),.engine_response_ready_i(ra_engine_response_ready),
    .engine_response_instruction_o(ra_engine_response_instruction),.engine_response_context_o(ra_engine_response_context),
    .engine_response_sequence_o(ra_engine_response_sequence),.engine_response_data_o(ra_engine_response_data),.engine_response_error_o(ra_engine_response_error),
    .mem_valid_o(ra_bus_valid),.mem_ready_i(ra_bus_ready),.mem_request_o(ra_bus_request),
    .mem_response_valid_i(ra_bus_response_valid),.mem_response_ready_o(ra_bus_response_ready),.mem_response_i(ra_bus_response),
    .core_pending_o(ra_core_pending),.core_sent_o(ra_core_sent),.core_pending_request_o(ra_pending_request),.core_pending_owner_o(ra_pending_owner),
    .prefetch_fill_valid_o(ra_fill_valid),.prefetch_fill_address_o(ra_fill_address),.prefetch_fill_data_o(ra_fill_data),.prefetch_fill_version_o(ra_fill_version),
    .occupancy_o(ra_adapter_occupancy),.exploration_occupancy_o(ra_exploration_occupancy),
    .admission_o(runahead_admit_o),.send_o(runahead_send_o),.response_o(runahead_response_o));
  always_ff @(posedge clk_i)begin
    if(!core_reset_no)begin
      ra_wait_q<=0;ra_wait_token_q<=0;ra_owner_q<='0;ra_physical_owner_q<='0;
      ra_pc_q<=0;ra_pa_q<=0;ra_trigger_rd_q<=0;ra_saved_image_q<=0;
      ra_retry_q<=0;ra_retry_pc_q<=0;ra_entries_q<=0;ra_restores_q<=0;
      ra_pseudos_q<=0;ra_fills_q<=0;ra_drops_q<=0;ra_minstret_q<=0;ra_trigger_q<=0;
    end else begin
      ra_trigger_q<=ra_active&&!ra_restore&&runahead_response_o.valid&&runahead_response_o.class_id==0&&
        runahead_response_o.owner==ra_physical_owner_q;
      if(ra_candidate)begin
        ra_wait_token_q<=ra_head.owner.token;
        if(ra_wait_token_q==ra_head.owner.token)ra_wait_q<=ra_wait_q+1;
        else ra_wait_q<=1;
      end else begin ra_wait_q<=0;ra_wait_token_q<=0;end
      if(ra_enter)begin
        ra_owner_q<=ra_head.owner;ra_physical_owner_q<=ra_pending_owner;
        ra_pc_q<=ra_head.pc;ra_pa_q<=value_prediction_candidate.pa;ra_trigger_rd_q<=ra_head_rd;
        ra_retry_q<=1;ra_retry_pc_q<=ra_head.pc;ra_entries_q<=ra_entries_q+1;
      end
      if(ra_checkpoint_valid)begin ra_saved_image_q<=ra_committed_image;ra_minstret_q<=csr_state_o.minstret;end
      if(ra_restore)ra_restores_q<=ra_restores_q+1;
      if(ra_pseudo_accepted)ra_pseudos_q<=ra_pseudos_q+1;
      if(ra_fill_accepted)ra_fills_q<=ra_fills_q+1;
      if(ra_fill_rejected)ra_drops_q<=ra_drops_q+1;
      for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid&&retired[lane].pc==ra_retry_pc_q&&!retired[lane].trap)
        ra_retry_q<=0;
`ifndef SYNTHESIS
      assert(!(ra_barrier && held_write)) else $fatal(1,"CPU15_RA_STORE_OFFER");
      assert(!(ra_fill_valid && held_write)) else $fatal(1,"CPU15_RA_FILL_STORE_COLLISION");
      if(ra_active)begin
        for(int lane=0;lane<WIDTH;lane++)assert(!retired[lane].valid&&!allocation_o[lane].valid)
          else $fatal(1,"CPU15_RA_ARCHITECTURAL_BARRIER");
        if(ra_state!=1)assert(csr_state_o.minstret==ra_minstret_q)
          else $fatal(1,"CPU15_RA_PSEUDO_MINSTRET");
      end
      if(ra_restore)begin
        assert(ra_restore_owner==ra_controller_owner&&ra_restore_image==ra_saved_image_q&&ra_restore_pc==ra_pc_q)
          else $fatal(1,"CPU15_RA_RESTORE_IMAGE");
        assert(ra_outstanding==0&&ra_exploration_occupancy==0)
          else $fatal(1,"CPU15_RA_RESTORE_LIVE_EXPLORATION");
      end
      assert(!ra_response_rejected&&!ra_ack_rejected&&!ra_trigger_rejected)
        else $fatal(1,"CPU15_RA_CONTROLLER_OWNER");
      if(runahead_response_o.valid&&runahead_response_o.class_id!=0)
        assert(ra_response_accepted)else $fatal(1,"CPU15_RA_RESPONSE_ACCOUNTING");
      if(ra_pseudo_accepted)assert(runahead_pseudo_o.valid&&ra_state==2)
        else $fatal(1,"CPU15_RA_PSEUDO_ACCOUNTING");
`endif
    end
  end
  always_comb begin
    runahead_debug_o='0;
    runahead_debug_o.active=ra_active;runahead_debug_o.entry=ra_enter;
    runahead_debug_o.capture=ra_checkpoint_valid;runahead_debug_o.acknowledged=ra_ack_accepted;
    runahead_debug_o.trigger_return=ra_trigger_accepted;runahead_debug_o.restore=ra_restore;
    runahead_debug_o.state=ra_state;runahead_debug_o.exit_reason=ra_reason;
    runahead_debug_o.owner=ra_enter?ra_head.owner:ra_owner_q;
    runahead_debug_o.pc=ra_enter?ra_head.pc:ra_pc_q;
    runahead_debug_o.address=ra_enter?value_prediction_candidate.pa:ra_pa_q;
    runahead_debug_o.prediction_busy=value_prediction_busy;runahead_debug_o.barrier=ra_barrier;
    runahead_debug_o.fill_accepted=ra_fill_accepted;runahead_debug_o.fill_rejected=ra_fill_rejected;
    runahead_debug_o.entry_count=ra_entries_q;runahead_debug_o.restore_count=ra_restores_q;
    runahead_debug_o.pseudo_count=ra_pseudos_q;runahead_debug_o.fill_count=ra_fills_q;runahead_debug_o.drop_count=ra_drops_q;
    runahead_debug_o.adapter_occupancy=ra_adapter_occupancy;
    runahead_debug_o.exploration_occupancy=ra_exploration_occupancy;
  end
`ifndef SYNTHESIS
  initial assert(RUNAHEAD_THRESHOLD>=1&&EXP_SLOTS>=1&&EXP_SLOTS<=4&&MAX_PSEUDO>=1)
    else $fatal(1,"CPU15_RA_INTEGRATED_CONFIGURATION");
`endif
  logic unused_observations;
  always_comb begin
    unused_observations=^{translations,prefetch_drops,fused_owner,search_active,search_mask,search_cursor,search_cycles,search_candidates,search_limited,
      dtlb_lookup,dtlb_fill,dtlb_denied,dtlb_walk,dtlb_responses,dtlb_accepted,dtlb_hits,dtlb_misses,dtlb_fills,dtlb_faults,dtlb_port_stalls,dtlb_walk_stalls,dtlb_under_walk,dtlb_flushes,
      demand_bank,refill_bank,denied_bank,data_bank_conflicts,data_bank_reads,data_bank_writes,
      ra_normal_allow,ra_store_allow,ra_checkpoint_owner,ra_ack_ready,ra_trigger_ready,ra_response_ready,
      ra_epoch_clear,ra_warm_done,ra_engine_stop_reason,ra_engine_count,ra_engine_pc,ra_fetch_accepted,ra_fetch_rejected,ra_pending_request};

    for(int i=0;i<32;i++)unused_observations^=^{x_snapshot[i],f_snapshot[i]};
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk_i)if(rst_ni&&warm_reset_done_o)
    assert(reset_debug_o.warm_resets!=0)else $fatal(1,"CPU15_EPOCH_EXHAUSTED");
  initial assert(WIDTH==4||WIDTH==6)else $fatal(1,"CPU15_REQUIRES_FOUR_OR_SIX_LANES");
  // Legal policy writes retire alone through the inherited serializing service.
  // That edge invalidates the lookup stage/table and cannot overlap a live cohort.
  always_ff @(posedge clk_i)if(core_reset_no&&policy_state.write_commit)begin
    assert(csr_state_o.privilege==PRIV_M&&value_table_flush&&
      !value_prediction_busy&&!ra_active&&!ra_enter&&!value_prediction_debug_o.admitted&&
      !value_prediction_debug_o.trained)
      else $fatal(1,"CPU15_POLICY_COMMIT_BOUNDARY");
    assert(retired[0].valid&&!retired[0].trap&&retired[0].insn[6:0]==7'h73&&
      retired[0].insn[31:20]==policy_state.address)
      else $fatal(1,"CPU15_POLICY_COMMIT_OWNER");
  end
`endif
endmodule

/* verilator lint_off DECLFILENAME */
`timescale 1ns/1ps
// A warm reset is a drain protocol, not an asynchronous erasure of ownership.
// This module is in the cold-reset domain. Its external transport tags are not
// reused by warm reset; the old core-local ID is restored only on a matching
// response. Exhaustion is fail-closed until an explicit provider epoch barrier
// acknowledges that no old response can ever recur. Cold reset requires the
// whole external reset domain. Occupied core requests may wait through recycle.
module cpu15_policy_warm_epoch_guard #(
  parameter int OCCUPIED=8,IDLE_CYCLES=2,RESET_CYCLES=2,MAX_TAGS=65536,SLOTS=4
)(
  input logic clk_i,cold_rst_ni,
  input logic quiesce_i,warm_reset_i,
  input logic[OCCUPIED-1:0] occupied_i,
  input logic external_coherent_idle_i,
  // ACK closes every old provider/duplicate-response epoch. It is not merely
  // an indication that the local core currently has no requests.
  output logic recycle_request_o,input logic recycle_ack_i,
  output logic admission_stop_o,local_rst_no,quiescent_o,reset_done_o,
  input logic core_req_valid_i,output logic core_req_ready_o,
  input cpu05_pkg::mem_req_t core_req_i,
  output logic core_rsp_valid_o,input logic core_rsp_ready_i,
  output cpu05_pkg::mem_rsp_t core_rsp_o,
  output logic req_valid_o,input logic req_ready_i,
  output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,
  input cpu05_pkg::mem_rsp_t rsp_i,
  output logic outstanding_o,tag_exhausted_o,
  output logic[63:0] accepted_o,completed_o,stale_o,warm_resets_o,recycles_o,
  output logic[16:0] allocated_tags_o
);
  import cpu05_pkg::*;
  typedef enum logic[2:0] {RUN,DRAIN,QUIET,RESET_LOCAL,EPOCH_LOCKED} state_t;
  localparam logic[63:0] LAST_EPOCH = 64'hffffffffffffffff;
  state_t state_q;
  logic reset_pending_q,warm_seen_q,active_q,recycle_hold_q;
  logic live_q[SLOTS];
  logic[15:0] local_id_q[SLOTS],external_id_q[SLOTS];
  int free_slot,response_slot,live_count;
  always_comb begin
    free_slot=-1;response_slot=-1;live_count=0;
    for(int i=0;i<SLOTS;i++)begin
      if(live_q[i])begin
        live_count++;
        if(rsp_i.id==external_id_q[i])response_slot=i;
      end else if(free_slot<0)free_slot=i;
    end
    active_q=live_count!=0;
  end
  logic[16:0] next_tag_q;
  int unsigned quiet_count_q,reset_count_q;
  logic accepted,matched,returned,stale,all_idle,new_reset,new_response;
  assign new_reset=warm_reset_i&&!warm_seen_q;
  assign admission_stop_o=quiesce_i||warm_reset_i||state_q!=RUN||tag_exhausted_o||recycle_hold_q;
  assign local_rst_no=cold_rst_ni&&state_q!=RESET_LOCAL&&state_q!=EPOCH_LOCKED;
  assign outstanding_o=active_q;
  assign tag_exhausted_o=next_tag_q>=17'(MAX_TAGS);
  assign allocated_tags_o=next_tag_q;
  // A waiting core offer owns no external tag yet and may remain held while
  // this transport-only barrier runs. Requiring an empty ROB here would
  // deadlock the last requests already accepted into the core.
  assign recycle_request_o=cold_rst_ni&&tag_exhausted_o&&!active_q&&!rsp_valid_i&&
    external_coherent_idle_i&&!recycle_hold_q&&state_q!=RESET_LOCAL&&state_q!=EPOCH_LOCKED;
  assign req_valid_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;
  assign core_req_ready_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&req_ready_i;
  assign accepted=req_valid_o&&req_ready_i;
  // A provider may return a just-accepted request on that same edge. Existing
  // live ownership has priority; the fresh tag is eligible only when the
  // request handshake actually occurred. If the consumer stalls, allocation
  // retains the owner and the held response uses the normal lookup next cycle.
  assign new_response=response_slot<0&&accepted&&rsp_i.id==next_tag_q[15:0];
  assign matched=response_slot>=0||new_response;
  assign core_rsp_valid_o=local_rst_no&&rsp_valid_i&&matched;
  // Stale/duplicate responses are consumed at the cold-domain boundary. They
  // must not occupy a current core response slot, including under backpressure.
  assign rsp_ready_o=cold_rst_ni&&(!matched||local_rst_no&&core_rsp_ready_i);
  assign returned=core_rsp_valid_o&&core_rsp_ready_i;
  assign stale=rsp_valid_i&&rsp_ready_o&&!matched;
  always_comb begin
    req_o=core_req_i;req_o.id=next_tag_q[15:0];
    core_rsp_o=rsp_i;core_rsp_o.id=response_slot>=0?local_id_q[response_slot]:
      new_response?core_req_i.id:16'b0;
  end
  assign all_idle=!(|occupied_i)&&external_coherent_idle_i&&!active_q&&!core_req_valid_i&&!rsp_valid_i;
  assign quiescent_o=cold_rst_ni&&state_q==QUIET&&all_idle;
  always_ff @(posedge clk_i)begin
    if(!cold_rst_ni)begin
      state_q<=RUN;reset_pending_q<=0;warm_seen_q<=0;recycle_hold_q<=0;
      for(int i=0;i<SLOTS;i++)begin live_q[i]<=0;local_id_q[i]<=0;external_id_q[i]<=0;end
      next_tag_q<=0;quiet_count_q<=0;reset_count_q<=0;
      reset_done_o<=0;accepted_o<=0;completed_o<=0;stale_o<=0;warm_resets_o<=0;recycles_o<=0;
    end else begin
      reset_done_o<=0;
      if(recycle_hold_q&&!recycle_ack_i)recycle_hold_q<=0;
      if(recycle_ack_i&&!recycle_hold_q)begin
`ifndef SYNTHESIS
        assert(recycle_request_o)else $fatal(1,"CPU14_RESET_RECYCLE_ACK_WITHOUT_BARRIER");
`endif
        next_tag_q<=0;recycle_hold_q<=1;recycles_o<=recycles_o+1;
      end
      if(!warm_reset_i)warm_seen_q<=0;
      if(new_reset)begin warm_seen_q<=1;reset_pending_q<=1;end
      if(accepted)begin
        live_q[free_slot]<=1;local_id_q[free_slot]<=core_req_i.id;external_id_q[free_slot]<=next_tag_q[15:0];
        next_tag_q<=next_tag_q+1'b1;accepted_o<=accepted_o+1;
      end
      if(returned)begin
        if(response_slot>=0)live_q[response_slot]<=0;
        else live_q[free_slot]<=0;
        completed_o<=completed_o+1;
      end
      if(stale)stale_o<=stale_o+1;
      case(state_q)
        RUN:begin
          quiet_count_q<=0;
          if(quiesce_i||new_reset)state_q<=DRAIN;
        end
        DRAIN:begin
          if(all_idle)begin
            if(quiet_count_q==IDLE_CYCLES-1)begin
              quiet_count_q<=0;
              if(reset_pending_q||new_reset)begin state_q<=RESET_LOCAL;reset_count_q<=0;end
              else state_q<=QUIET;
            end else quiet_count_q<=quiet_count_q+1;
          end else quiet_count_q<=0;
          if(!quiesce_i&&!warm_reset_i&&!reset_pending_q&&!new_reset)begin state_q<=RUN;quiet_count_q<=0;end
        end
        QUIET:begin
          if(!all_idle)begin state_q<=DRAIN;quiet_count_q<=0;end
          else if(reset_pending_q||new_reset)begin state_q<=RESET_LOCAL;reset_count_q<=0;end
          else if(!quiesce_i&&!warm_reset_i)state_q<=RUN;
        end
        RESET_LOCAL:begin
`ifndef SYNTHESIS
          assert(!active_q&&!(|occupied_i)&&external_coherent_idle_i)
            else $fatal(1,"CPU14_RESET_LIVE_OBLIGATION");
`endif
          if(reset_count_q==RESET_CYCLES-1)begin
            reset_pending_q<=0;reset_count_q<=0;
            if(warm_resets_o==LAST_EPOCH)begin
              state_q<=EPOCH_LOCKED;
            end else begin
              reset_done_o<=1;
              warm_resets_o<=warm_resets_o+1;
              state_q<=QUIET;
            end
          end else reset_count_q<=reset_count_q+1;
        end
        EPOCH_LOCKED:begin
          // Only the cold domain reset can establish a new epoch namespace.
          reset_pending_q<=0;
        end
        default:state_q<=RUN;
      endcase
`ifndef SYNTHESIS
      assert(completed_o<=accepted_o&&accepted_o-completed_o==64'(live_count))
        else $fatal(1,"CPU14_RESET_TRANSPORT_LEDGER");
      assert(!accepted||free_slot>=0)else $fatal(1,"CPU14_RESET_DUPLICATE_TRANSPORT");
      for(int i=0;i<SLOTS;i++)for(int j=i+1;j<SLOTS;j++)
        if(live_q[i]&&live_q[j])assert(external_id_q[i]!=external_id_q[j]&&local_id_q[i]!=local_id_q[j])
          else $fatal(1,"CPU15_RA_GUARD_DUPLICATE_OWNER");
      assert(!returned||matched)else $fatal(1,"CPU14_RESET_RESPONSE_OWNER");
      assert(!tag_exhausted_o||!accepted)else $fatal(1,"CPU14_RESET_TAG_REUSE");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!cold_rst_ni)req_valid_o&&!req_ready_i|=>req_valid_o&&$stable(req_o));
  assert property(@(posedge clk_i)disable iff(!cold_rst_ni)core_rsp_valid_o&&!core_rsp_ready_i|=>core_rsp_valid_o&&$stable(core_rsp_o));
  initial begin
    assert(SLOTS>=2&&SLOTS<=16&&OCCUPIED>0&&IDLE_CYCLES>=2&&RESET_CYCLES>=1&&MAX_TAGS>=1&&MAX_TAGS<=65536)
      else $fatal(1,"CPU14_RESET_CONFIGURATION");
  end
`endif
endmodule
/* verilator lint_on DECLFILENAME */
