`timescale 1ns/1ps
// CPU15-local derivative of the qualified CPU14 core. One checked ROB-head
// integer LD may supply a guessed operand; real completion and retirement are
// unchanged authorities. Existing runtime configurations stay stable per run.
module cpu15_core #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,HART_ID=0,
  parameter int WIDTH=6,ENTRIES=16,INTEGER_REGS=48,FP_REGS=48,CACHE_LINES=8,MSHRS=4,
  parameter int FTQ_ENTRIES=8,IC_WORDS=16,FETCH_SLOTS=4,BACKING_LATENCY=2,
  parameter int OPCACHE_SETS=4,OPCACHE_WAYS=2,
  parameter int BANKS=4,LSQ_ENTRIES=8,AGU_PORTS=2,STORE_DATA_PORTS=1,XLATE_DEPTH=4,
  parameter int LSQ_SEARCH_PORTS=2,DTLB_PORTS=1,DATA_BANKS=4,DATA_PORTS=1,TRANSPORT_MAX_TAGS=65536,
  parameter bit PREFETCH_ENABLE=1
)(
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  input logic fusion_enable_i,opcache_enable_i,single_step_i,
  input logic predictive_enable_i,
  input logic value_prediction_enable_i,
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
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  uop_t dispatch[WIDTH];logic[WIDTH-1:0] dispatch_valid,dispatch_ready;
  logic[WIDTH-1:0] admitted_dispatch_valid,backend_dispatch_ready;
  assign admitted_dispatch_valid=admission_stop_o?'0:dispatch_valid;
  assign dispatch_ready=admission_stop_o?'0:backend_dispatch_ready;
  assign dispatch_blocked_o=admission_stop_o&&(|dispatch_valid);
  assign dispatch_offer_o=dispatch_valid;
  retire_t retired[WIDTH];logic[63:0] retired_token[WIDTH];logic[WIDTH-1:0] committed;
  for(genvar c=0;c<WIDTH;c++)begin: commit_observation
    assign committed[c]=retired[c].valid;
  end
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
  issue_t unit_owner[FU_COUNT-1];result_t unit_result[FU_COUNT-1];logic[FU_COUNT-2:0] unit_ready;
  assign memory_issue_o=memory_issue;assign memory_token_o=memory_token;
  assign recover_valid_o=service_redirect||backend_redirect;
  assign recover_pc_o=service_redirect?service_pc:backend_pc;
  assign recover_token_o=service_redirect?64'b0:backend_token;
  assign recover_inclusive_o=service_redirect||backend_inclusive;
  cpu15_backend #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.BANKS(BANKS),.HART_ID(HART_ID)) backend(
    .clk_i,.rst_ni(core_reset_no),.predictive_enable_i,.prediction_o,.prediction_cancel_o,.prediction_debug_o,.fusion_enable_i,.single_step_i,
    .value_prediction_enable_i,.value_table_flush_i(value_table_flush),.value_epoch_i(reset_debug_o.warm_resets),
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
    .issue_ready_i(issue_ready_o),.issue_o,.result_i(result_o),.result_ready_o,.commit_ready_i,.flush_i(1'b0),
    .memory_issue_i(memory_issue),.memory_token_i(memory_token),.memory_result_i(memory_result_o),.memory_result_ready_o,
    .replay_valid_i(replay_valid),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o,
    .retire_o(retired),.retire_token_o(retired_token),.redirect_valid_o(backend_redirect),.redirect_pc_o(backend_pc),
    .redirect_token_o(backend_token),.redirect_inclusive_o(backend_inclusive),.empty_o(empty),
    .x_o(x_snapshot),.f_o(f_snapshot),.allocation_o,.debug_o);
  cpu14_frontend #(.RESET_PC(RESET_PC),.WIDTH(WIDTH),.FTQ_ENTRIES(FTQ_ENTRIES),.IC_WORDS(IC_WORDS),.FETCH_SLOTS(FETCH_SLOTS),.BACKING_LATENCY(BACKING_LATENCY),.OPCACHE_SETS(OPCACHE_SETS),.OPCACHE_WAYS(OPCACHE_WAYS)) frontend(
    .clk_i,.rst_ni(core_reset_no),.opcache_enable_i,.opcache_debug_o,.opcache_events_o,.csr_state_i(csr_state_o),.irq_pending_i(irq_pending),.wake_i(wake),.sleep_i(halted_o||admission_stop_o),.irq_cause_i(irq_cause),
    .prediction_enable_i,.gshare_i,.prefetch_enable_i(PREFETCH_ENABLE),.memory_pressure_i(8'(mshr_occupancy)),.fetch_valid_o(fetch_valid),.fetch_ready_i(fetch_ready),.fetch_req_o(fetch_req),
    .fetch_rsp_valid_i(fetch_rsp_valid),.fetch_rsp_ready_o(fetch_rsp_ready),.fetch_rsp_i(fetch_rsp),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready),.dispatch_o(dispatch),.retire_i(retire_o),.retire_token_i(retire_token_o),.commit_valid_i(committed),.commit_token_i(retired_token),.allocation_i(allocation_o),
    .issue_i(issue_o),.issue_ready_i(issue_ready_o),.result_i(result_o),.result_ready_i(result_ready_o),
    .redirect_valid_i(recover_valid_o),.redirect_pc_i(recover_pc_o),.recover_token_i(recover_token_o),.recover_inclusive_i(recover_inclusive_o),.invalidate_i(invalidate),.empty_i(empty),.backend_occupancy_i(debug_o.occupancy),
    .predictor_debug_o,.frontend_debug_o,.events_o(front_event_o),.fetches_o,.dispatch_pairs_o,.fetch_discards_o,.context_flushes_o);
  cpu13_fused_execute fused_execution(.clk_i,.rst_ni(core_reset_no),.request_i(fusion_issue_o),.ready_o(fusion_issue_ready_o),
    .result_o(fusion_result_o),.result_ready_i(fusion_result_ready_o),.accepted_operations_o(fused_operations_o),.owner_o(fused_owner));
  cpu08_execute_units execution(.clk_i,.rst_ni(core_reset_no),.issue_i(issue_o),.ready_o(unit_ready),.result_o(unit_result),
    .result_ready_i(result_ready_o[FU_COUNT-2:0]),.owner_o(unit_owner));
  for(genvar p=0;p<FU_COUNT-1;p++)begin: unit_routing
    assign issue_ready_o[p]=unit_ready[p];assign result_o[p]=unit_result[p];
  end
  cpu15_memory_pipeline #(.ROB_ENTRIES(ENTRIES),.LSQ_ENTRIES(LSQ_ENTRIES),.AGU_PORTS(AGU_PORTS),
    .STORE_DATA_PORTS(STORE_DATA_PORTS),.XLATE_DEPTH(XLATE_DEPTH),.SEARCH_PORTS(LSQ_SEARCH_PORTS)) lsq(
    .clk_i,.rst_ni(core_reset_no),.policy_i(memory_policy_i),.live_i(live_o),.snoop_valid_i,.snoop_addr_i,
    .value_prediction_query_valid_i(value_prediction_query_valid),.value_prediction_query_token_i(value_prediction_query_token),
    .value_prediction_store_block_i(value_prediction_store_block),.value_prediction_candidate_o(value_prediction_candidate),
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
  cpu14_banked_dcache #(.ENTRIES(ENTRIES),.LINES(CACHE_LINES),.MSHRS(MSHRS),.DATA_BANKS(DATA_BANKS),.DATA_PORTS(DATA_PORTS)) dcache(
    .clk_i,.rst_ni(core_reset_no),.live_i(live_o),.invalidate_i(cache_invalidate),.snoop_valid_i,.snoop_addr_i,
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
  cpu11_service #(.WIDTH(WIDTH),.HART_ID(HART_ID)) service(
    .clk_i,.rst_ni(core_reset_no),.irq_i,.time_i,.fetch_valid_i(fetch_valid),.fetch_ready_o(fetch_ready),.fetch_req_i(fetch_req),
    .fetch_rsp_valid_o(fetch_rsp_valid),.fetch_rsp_ready_i(fetch_rsp_ready),.fetch_rsp_o(fetch_rsp),
    .translate_valid_i(service_translate_valid),.translate_ready_o(service_translate_ready),.translate_req_i(service_translate_req),
    .translate_rsp_valid_o(service_translate_rsp_valid),.translate_rsp_ready_i(service_translate_rsp_ready),.translate_rsp_o(service_translate_rsp),
    .data_valid_i(lower_valid),.data_ready_o(lower_ready),.data_req_i(lower_req),.data_rsp_valid_o(lower_rsp_valid),.data_rsp_ready_i(lower_rsp_ready),.data_rsp_o(lower_rsp),
    .serial_issue_i(issue_o[FU_SERIAL]),.serial_ready_o(issue_ready_o[FU_SERIAL]),.serial_result_o(result_o[FU_SERIAL]),.serial_result_ready_i(result_ready_o[FU_SERIAL]),
    .retire_i(retired),.retire_token_i(retired_token),.retire_o,.retire_token_o,.csr_state_o,.irq_pending_o(irq_pending),.wake_o(wake),.sleep_o(halted_o),.irq_cause_o(irq_cause),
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
    if(core_reset_no)begin
      assert(!(data_valid&&data_ready)||free_cache_owner>=0)else $fatal(1,"CPU14_RESET_CACHE_OWNER_FULL");
      assert(!(data_rsp_valid&&data_rsp_ready)||response_owner)else $fatal(1,"CPU14_RESET_CACHE_RESPONSE_OWNER");
    end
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
    occupied_o[7]=snoop_valid_i;
  end
  always_ff @(posedge clk_i)begin
    if(!core_reset_no)begin
      for(int k=0;k<5;k++)obligation_q[k]<=0;
      for(int q=0;q<ENTRIES;q++)cache_obligation_q[q]<='0;
    end else begin
      if(admission_stop_o)for(int lane=0;lane<WIDTH;lane++)
        assert(!allocation_o[lane].valid)else $fatal(1,"CPU14_RESET_FRESH_ADMISSION");
      for(int q=0;q<ENTRIES;q++)cache_obligation_q[q]<=cache_obligation_d[q];
      for(int k=0;k<5;k++)begin
        assert(returned_count[k]<=int'(obligation_q[k])+accepted_count[k])
          else $fatal(1,"CPU14_RESET_RESPONSE_WITHOUT_OWNER");
        obligation_q[k]<=obligation_q[k]+32'(accepted_count[k])-32'(returned_count[k]);
        assert(obligation_q[k]<=64)else $fatal(1,"CPU14_RESET_OBLIGATION_OVERFLOW");
      end
    end
  end
  cpu14_reset_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS)) guard(
    .clk_i,.cold_rst_ni(rst_ni),.quiesce_i,.warm_reset_i,.occupied_i(occupied_o),.external_coherent_idle_i,
    .admission_stop_o,.local_rst_no(core_reset_no),.quiescent_o,.reset_done_o(warm_reset_done_o),
    .core_req_valid_i(core_req_valid),.core_req_ready_o(core_req_ready),.core_req_i(core_req),
    .core_rsp_valid_o(core_rsp_valid),.core_rsp_ready_i(core_rsp_ready),.core_rsp_o(core_rsp),
    .req_valid_o,.req_ready_i,.req_o,.rsp_valid_i,.rsp_ready_o,.rsp_i,
    .recycle_ack_i(transport_recycle_ack_i),.recycle_request_o(transport_recycle_request_o),.recycles_o(transport_recycles_o),
    .outstanding_o(reset_debug_o.outstanding),.tag_exhausted_o(reset_debug_o.exhausted),
    .accepted_o(reset_debug_o.accepted),.completed_o(reset_debug_o.completed),.stale_o(reset_debug_o.stale),
    .warm_resets_o(reset_debug_o.warm_resets),.allocated_tags_o(reset_debug_o.allocated_tags));
  logic unused_observations;
  always_comb begin
    unused_observations=^{translations,prefetch_drops,fused_owner,search_active,search_mask,search_cursor,search_cycles,search_candidates,search_limited,
      dtlb_lookup,dtlb_fill,dtlb_denied,dtlb_walk,dtlb_responses,dtlb_accepted,dtlb_hits,dtlb_misses,dtlb_fills,dtlb_faults,dtlb_port_stalls,dtlb_walk_stalls,dtlb_under_walk,dtlb_flushes,
      demand_bank,refill_bank,denied_bank,data_bank_conflicts,data_bank_reads,data_bank_writes};
    for(int p=0;p<FU_COUNT-1;p++)unused_observations^=^unit_owner[p];
    for(int i=0;i<32;i++)unused_observations^=^{x_snapshot[i],f_snapshot[i]};
  end
  always_ff @(posedge clk_i)if(rst_ni&&warm_reset_done_o)
    assert(reset_debug_o.warm_resets!=0)else $fatal(1,"CPU15_EPOCH_EXHAUSTED");
  initial assert(WIDTH==4||WIDTH==6)else $fatal(1,"CPU15_REQUIRES_FOUR_OR_SIX_LANES");
endmodule
