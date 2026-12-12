`timescale 1ns/1ps
// Wave-three integration campaign: one actual runtime-configured CPU14, with
// independent instruction/byte-memory and accepted-transfer observations.
// The architectural oracle is inherited unchanged; mode comparison alone is
// never used as a correctness oracle. Full-stage closure remains wave three.
module cpu14_closure_core_tb #(
  parameter int WIDTH=6, ENTRIES=16, RECYCLE=0
);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  localparam logic[63:0] BASE=64'h80000000, DATA=BASE+64'h4000;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready;
  mem_req_t request,pending;
  mem_rsp_t response;
  retire_t retired[WIDTH],baseline_trace[$];
  logic[63:0] retired_token[WIDTH];
  cpu08_pkg::allocation_t allocated[WIDTH];
  cpu08_pkg::backend_debug_t backend;
  cpu12_pkg::frontend_debug_t frontend_metrics;
  csr_state_t csrs;
  logic fusion_enable,opcache_enable,fusion_ready;
  cpu13_fusion_pkg::fusion_request_t fusion_request;
  cpu13_decode_pkg::opcache_debug_t opcache;
  logic[63:0] time_value;
  rv64_memory image,physical;
  rv64_model model;
  logic[63:0] cursor,finish_pc;
  bit active,done,memory_busy,recording,mutate_arch,mutation_fired,initial_pressure_released,initial_pressure_armed;
  int seed=1,mutation_arg=0,delay_count,case_mode,case_steering,case_stall,trace_index;
  logic[1:0] delivery_mode,read_port_limit,write_port_limit,remote_port_limit;
  logic steering;logic[7:0] local_latency,remote_latency;
  int tests,comparisons,csr_checks,modes,policies,stalls,pressure_cases;
  int workload=0,workloads;
  longint unsigned total_predictions,total_prediction_cancel,total_prediction_validated;
  cpu08_pkg::result_t producer_results[cpu08_pkg::FU_COUNT];
  cpu14_qualification_pkg::prediction_event_t predictions[ENTRIES][3],prediction_cancels[ENTRIES][3];
  cpu14_qualification_pkg::prediction_debug_t prediction_state;
  logic core_reset,quiesce=0,warm_reset=0,external_coherent_idle,quiescent,warm_done,admission_stop;
  logic[7:0] occupied;
  logic dispatch_blocked;logic[11:0] irq_lines=0;
  logic[WIDTH-1:0] frontend_offer;
  int irq_blocked_checks;
  cpu14_qualification_pkg::reset_debug_t reset_state;
  bit reset_campaign=0,hold_writeback=0,hold_commit=0,inject_stale=0;
  bit presented_stale;
  logic[15:0] stale_id;
  int reset_cases,warm_cases,pause_cases,stale_checks,reset_edges;
  logic[7:0] observed_occupied=0;
  int case_peak_dispatch,case_peak_retire;
  longint unsigned total_events,bus_checks,store_checks,total_fused,total_hits;
  longint unsigned wide_dispatch,wide_retire,held_cycles,load_events,branch_events;
  longint unsigned cycles,case_fused,case_wide_dispatch,case_wide_retire;
  longint unsigned fp_events,mdu_events;
  cpu11_pkg::live_t live[ENTRIES];
  cpu08_pkg::issue_t issues[cpu08_pkg::FU_COUNT];logic[cpu08_pkg::FU_COUNT-1:0] issue_ready,issue_cluster;
  logic[WIDTH-1:0] allocation_cluster;
  logic recover_valid,recover_inclusive;logic[63:0] recover_token;
  cpu14_scalable_pkg::route_event_t launch_events[ENTRIES][3],arrival_events[ENTRIES][3],cancel_events[ENTRIES][3];
  cpu14_scalable_pkg::fabric_wait_event_t wait_events[ENTRIES][3];
  cpu14_scalable_pkg::fabric_write_event_t write_events[2];
  cpu14_scalable_pkg::fabric_debug_t fabric_state;
  cpu14_completion_pkg::completion_debug_t completion_state;
  cpu14_memory_pkg::stage_event_t agu_events[2],store_data_events[1],translation_enqueue,translation_accept,cache_accept;
  cpu14_memory_pkg::capacity_debug_t capacity,expected_capacity;
  logic[63:0] fabric_checks;logic[15:0] tracked_routes;logic[1:0] replica_reads;
  longint unsigned total_local_routes,total_remote_routes;
  longint unsigned total_reads,total_routes,total_cancellations,total_bank_waits,total_remote_waits,total_writes,total_replica_writes;
  longint unsigned stage_checks,total_agu,total_store_data,total_translations,total_cache,partial_stores,cluster_checks;
  bit token_cluster[longint unsigned];

  logic closure_snoop,recycle_ack,recycle_request;
  logic[63:0] transport_recycles;
  int provider_phase,provider_age,provider_hold;
  longint unsigned provider_events,provider_epoch_expected,provider_requests;
  logic[15:0] last_response_id;
  logic[7:0] provider_seen;
  bit prior_provider_ack;
  cpu14_qualified_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.TRANSPORT_MAX_TAGS(RECYCLE!=0?8:65536)) dut(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1'b1),
    .prediction_o(predictions),.prediction_cancel_o(prediction_cancels),.prediction_debug_o(prediction_state),
    .transport_recycle_ack_i(recycle_ack),.transport_recycle_request_o(recycle_request),.transport_recycles_o(transport_recycles),
    .quiesce_i(quiesce),.warm_reset_i(warm_reset),.external_coherent_idle_i(external_coherent_idle),
    .quiescent_o(quiescent),.warm_reset_done_o(warm_done),.core_reset_no(core_reset),.admission_stop_o(admission_stop),.dispatch_blocked_o(dispatch_blocked),.dispatch_offer_o(frontend_offer),.occupied_o(occupied),.reset_debug_o(reset_state),.irq_i(irq_lines),.time_i(time_value),
    .mode_i(delivery_mode),.steering_i(steering),.writeback_enable_i(!hold_writeback),
    .read_port_limit_i(read_port_limit),.write_port_limit_i(write_port_limit),
    .local_latency_i(local_latency),.remote_latency_i(remote_latency),.remote_port_limit_i(remote_port_limit),
    .durable_result_o(),.durable_accept_o(),.completion_debug_o(completion_state),
    .launch_event_o(launch_events),.arrival_event_o(arrival_events),.cancel_event_o(cancel_events),
    .wait_event_o(wait_events),.write_event_o(write_events),.fabric_debug_o(fabric_state),
    .allocation_cluster_o(allocation_cluster),.issue_cluster_o(issue_cluster),
    .agu_event_o(agu_events),.store_data_event_o(store_data_events),.translation_enqueue_o(translation_enqueue),
    .translation_accept_o(translation_accept),.cache_accept_o(cache_accept),.memory_capacity_o(capacity),
    .fusion_enable_i(fusion_enable),.opcache_enable_i(opcache_enable),.single_step_i(1'b0),
    .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(commit_ready),
    .memory_policy_i(cpu11_pkg::MEM_STORE_SET),.snoop_valid_i(closure_snoop),.snoop_addr_i(DATA),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),
    .retire_o(retired),.retire_token_o(retired_token),.csr_state_o(csrs),.halted_o(),
    .reservation_clear_o(),.debug_o(backend),.allocation_o(allocated),.live_o(live),
    .issue_o(issues),.issue_ready_o(issue_ready),.result_o(producer_results),.result_ready_o(),
    .memory_result_o(),.memory_result_ready_o(),.memory_issue_o(),.memory_token_o(),
    .memory_event_o(),.memory_completion_o(),.memory_replay_o(),.memory_translation_o(),.memory_debug_o(),
    .recover_valid_o(recover_valid),.recover_pc_o(),.recover_token_o(recover_token),.recover_inclusive_o(recover_inclusive),
    .predictor_debug_o(),.frontend_debug_o(frontend_metrics),.front_event_o(),
    .fusion_issue_o(fusion_request),.fusion_issue_ready_o(fusion_ready),
    .fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(),
    .opcache_debug_o(opcache),.opcache_events_o(),.fused_operations_o(),
    .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());

  cpu14_qualification_fabric_monitor #(.ENTRIES(ENTRIES),.REGS(48),.BANKS(4)) fabric_monitor(
    .clk_i(clk),.rst_ni(core_reset),.producer_i(issues),.producer_ready_i(issue_ready),.producer_result_i(producer_results),
    .prediction_i(predictions),.prediction_cancel_i(prediction_cancels),.prediction_debug_i(prediction_state),
    .mode_i(delivery_mode),.read_port_limit_i(read_port_limit),.remote_port_limit_i(remote_port_limit),
    .local_latency_i(local_latency),.remote_latency_i(remote_latency),.flush_i(1'b0),
    .recover_i(recover_valid),.recover_inclusive_i(recover_inclusive),.recover_token_i(recover_token),.live_i(live),
    .launch_i(launch_events),.arrival_i(arrival_events),.cancel_i(cancel_events),.wait_i(wait_events),
    .write_i(write_events),.debug_i(fabric_state),.checks_o(fabric_checks),.pending_o(tracked_routes),.replica_reads_o(replica_reads));

  task automatic require(input bit condition,input string id,input string detail);
    if(!condition)$fatal(1,"%s mode=%0d steering=%0d stall=%0d cycle=%0d %s",id,case_mode,case_steering,case_stall,cycles,detail);
  endtask
  task automatic emit(input bit[31:0] instruction);
    image.write(cursor,{32'b0,instruction},4);cursor+=4;
  endtask
  function automatic bit[31:0] store64(input int offset,source,base_register);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
           (32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] load64(input int offset,base_register,destination);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'd3<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] fp_simple(input int funct7,source1,source0,funct3,destination);
    return (32'(funct7)<<25)|(32'(source1)<<20)|(32'(source0)<<15)|
           (32'(funct3)<<12)|(32'(destination)<<7)|32'h53;
  endfunction
  task automatic make_program();
    logic[63:0] loop_pc,cache_loop_pc;
    image=new();cursor=BASE;
    image.write(DATA,64'hfedcba9876543210,8);
    image.write(DATA+8,64'h1122334455667788,8);
    image.write(DATA+16,64'h3ff8000000000000,8);
    for(int n=3;n<16;n++)image.write(DATA+64'(8*n),64'h1234567800000000+64'(n),8);
    emit(32'h00004e17);                         // AUIPC x28,4: data address.
    emit(ref_i(seed&1023,0,0,1));emit(ref_i(7,0,0,2));
    // Sixteen real instructions vary dependence structure and source location
    // without changing the architectural memory workload that follows.
    case(workload)
      0:begin
        if(reset_campaign)begin
          emit(ref_i(128,0,0,30));          // MTIE.
          emit(32'h304f1073);             // CSRRW x0,mie,x30.
          emit(32'h30046073);             // CSRRSI x0,mstatus,8 (MIE).
          emit(ref_i(0,0,0,30));
          for(int n=0;n<12;n++)emit(ref_i(n+1,30,0,30));
        end else for(int n=0;n<16;n++)emit(ref_i(n+1,30,0,30));
      end
      1:for(int n=0;n<16;n++)emit(ref_i(n+1,0,0,3+n%12));
      2:begin
        emit(32'h00002fb7); // LUI x31,2: enable the FP architectural state.
        emit(32'h300fa073); // CSRRS x0,mstatus,x31.
        emit(ref_i(seed&1023,0,0,30));
        for(int n=0;n<4;n++)begin
          emit(fp_simple('h79,0,30,0,30)); // Integer source -> FP home.
          emit(fp_simple('h71,0,30,0,30)); // FP source -> integer destination.
          emit(ref_i(n+1,30,0,30));
        end
        emit(ref_i(0,0,0,0));
      end
      default:$fatal(1,"CPU14_W3_WORKLOAD_DOMAIN");
    endcase
    emit(ref_i(12,0,0,20));emit(ref_i(0,0,0,21));emit(ref_i(0,0,0,22));
    for(int n=0;n<12;n++)emit(ref_i(n+1,0,0,8+n));
    // Six consecutive aliases include RAW, WAW and an ignored x0 destination.
    emit(ref_i(1,1,0,1));emit(ref_r(0,2,1,0,3));emit(ref_i(-3,3,0,1));
    emit(ref_r(0,3,1,4,4));emit(ref_r(0,1,4,0,5));emit(ref_i(99,5,0,0));
    require(cursor[2:0]==0,"CPU14_W3_PROGRAM_ALIGNMENT","fusion pair starts in one authorized fetch word");
    loop_pc=cursor;
    emit(32'h812342b7);emit(ref_i(-17,5,0,5)); // LUI/ADDI, including sign extension.
    emit(ref_r(0,1,5,0,6));emit(store64(0,6,28));emit(load64(0,28,7));
    emit(ref_r(0,7,21,0,21));emit(ref_i(1,21,0,8));emit(ref_r(0,6,8,4,9));
    emit(ref_i(3,9,0,10));emit(ref_r(0,7,10,0,11));emit(ref_i(1,22,0,22));
    emit(ref_i(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
    // The default four-set, two-way decoded cache can conflict on the longer
    // aligned loop. This separate two-instruction loop fits one starting-PC
    // entry without changing cache geometry or relaxing the enabled-hit gate.
    // Its two following slots are also legal for whole-group admission.
    emit(ref_i(12,0,0,23));cache_loop_pc=cursor;
    require(cursor[2:0]==0,"CPU14_W3_PROGRAM_ALIGNMENT","cache hot loop occupies one fetch word");
    emit(ref_i(-1,23,0,23));emit(ref_branch(int'(cache_loop_pc-cursor),23,1));
    emit(ref_branch(8,0,0));emit(store64(8,1,28)); // Taken branch must suppress this store.
    emit(load64(0,28,12));emit(load64(8,28,13));emit(ref_i(-1,13,0,14));
    // Enable FP through the architectural CSR path. The simple FP oracle has
    // no external corpus dependency and keeps integer/FP namespaces separate.
    emit(32'h00002eb7);                       // LUI x29,2 (mstatus.FS initial).
    emit(32'h300ea073);                       // CSRRS x0,mstatus,x29.
    emit(load64(16,28,1)^32'h04);             // FLD f1,16(x28).
    emit(fp_simple('h79,0,1,0,2));            // FMV.D.X f2,x1.
    emit(fp_simple('h11,2,1,0,3));            // FSGNJ.D f3,f1,f2.
    emit(fp_simple('h71,0,3,0,18));           // FMV.X.D x18,f3.
    emit(store64(24,3,28)^32'h04);            // FSD f3,24(x28).
    emit(load64(24,28,19));
    // The store address has an independent producer; its datum is held by a
    // real iterative divide. The LSQ must retain partial source capture.
    emit(ref_r(1,2,6,4,17));                  // DIV x17,x6,x2.
    emit(store64(32,17,28));emit(load64(32,28,25));
    emit(ref_r(0,17,25,0,26));
    emit(fp_simple('h11,2,3,0,1));            // Reuse f1 while integer x1 lives.
    emit(fp_simple('h71,0,1,0,27));
    // Distinct cache lines create real LSQ/translation/cache admission traffic.
    for(int n=0;n<8;n++)emit(load64(64+8*n,28,3+n));
    finish_pc=cursor;emit(32'h00100073);
  endtask

  // An accepted physical store must be the next independent architectural
  // instruction, with exactly the independently decoded address/data/mask.
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    require(!expected.trap&&expected.mem_valid&&expected.mem_write,
            "CPU14_W3_STORE_AUTHORIZATION","physical store is not the architectural head");
    require(expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&observed.size==3,
            "CPU14_W3_STORE_AUTHORIZATION","address, size or byte mask differs");
    for(int k=0;k<8;k++)if(observed.wstrb[k])
      require(expected.mem_wdata[k*8+:8]==observed.wdata[k*8+:8],
              "CPU14_W3_STORE_AUTHORIZATION","store data differs from independent instruction");
    store_checks++;
  endtask

  // These checks inspect accepted memory-stage transfers independently of
  // their aggregate counters. The architectural byte model remains the final
  // authority on the instruction's address, data and ordering effects.
  task automatic observe_memory_stage(input cpu14_memory_pkg::stage_event_t e,
                                      input cpu14_memory_pkg::memory_stage_t kind);
    int slot;
    bit[63:0] immediate;
    if(!e.valid)return;
    stage_checks++;slot=-1;immediate=0;
    for(int i=0;i<ENTRIES;i++)if(live[i].valid&&live[i].token==e.token)slot=i;
    require(e.kind==kind&&e.token!=0,"CPU14_W3_MEMORY_STAGE_IDENTITY","accepted stage kind and dynamic owner");
    require(e.owner_live==(slot>=0),"CPU14_W3_MEMORY_STAGE_OWNER","public live-owner qualification differs");
    if(kind==cpu14_memory_pkg::MEMORY_ADDRESS)begin
      require(slot>=0&&live[slot].source_ready[0]&&!e.fp,
              "CPU14_W3_AGU_SOURCE","address accepted without a captured integer base");
      if(e.store)immediate={{52{live[slot].uop.insn[31]}},live[slot].uop.insn[31:25],live[slot].uop.insn[11:7]};
      else immediate={{52{live[slot].uop.insn[31]}},live[slot].uop.insn[31:20]};
      require(e.value==live[slot].operand[0]&&e.address==live[slot].operand[0]+immediate&&e.source_token==live[slot].source_token[0],
              "CPU14_W3_AGU_VALUE","accepted mux/adder value or version differs");
      require(e.lane<2&&e.slot<8,"CPU14_W3_AGU_CAPACITY","accepted address has no physical AGU/LSQ slot");
      if(e.store&&!live[slot].source_ready[1])partial_stores++;
    end
    if(kind==cpu14_memory_pkg::MEMORY_STORE_DATA)begin
      require(slot>=0&&live[slot].source_ready[1]&&e.store&&e.fp==live[slot].uop.source_fp[1],
              "CPU14_W3_STORE_DATA_SOURCE","store data accepted without its independently captured namespace source");
      require(e.value==live[slot].operand[1]&&e.source_token==live[slot].source_token[1]&&e.lane==0&&e.slot<8,
              "CPU14_W3_STORE_DATA_VALUE","accepted data/version or physical port differs");
    end
    if(slot>=0&&kind inside {cpu14_memory_pkg::MEMORY_TRANSLATION_ENQUEUE,cpu14_memory_pkg::MEMORY_TRANSLATION_ACCEPT,cpu14_memory_pkg::MEMORY_CACHE_ACCEPT})begin
      require(e.store==(live[slot].uop.insn[6:0] inside {7'h23,7'h27})&&
              e.fp==(live[slot].uop.insn[6:0] inside {7'h07,7'h27}),
              "CPU14_W3_MEMORY_STAGE_NAMESPACE","translation/cache stage changed instruction kind");
    end
  endtask
  task automatic count_memory_transfers();
    for(int p=0;p<2;p++)if(agu_events[p].valid)begin
      observe_memory_stage(agu_events[p],cpu14_memory_pkg::MEMORY_ADDRESS);expected_capacity.agu_accepted++;
    end
    if(store_data_events[0].valid)begin
      observe_memory_stage(store_data_events[0],cpu14_memory_pkg::MEMORY_STORE_DATA);expected_capacity.store_data_accepted++;
    end
    if(translation_enqueue.valid)begin
      observe_memory_stage(translation_enqueue,cpu14_memory_pkg::MEMORY_TRANSLATION_ENQUEUE);expected_capacity.translation_enqueued++;
    end
    if(translation_accept.valid)begin
      observe_memory_stage(translation_accept,cpu14_memory_pkg::MEMORY_TRANSLATION_ACCEPT);expected_capacity.translation_accepted++;
      if(!translation_accept.owner_live)expected_capacity.orphan_translations++;
    end
    if(cache_accept.valid)begin
      observe_memory_stage(cache_accept,cpu14_memory_pkg::MEMORY_CACHE_ACCEPT);expected_capacity.cache_accepted++;
    end
    if(capacity.lsq_full)expected_capacity.lsq_full_cycles++;
    if(capacity.agu_limited)expected_capacity.agu_contention_cycles++;
    if(capacity.store_data_limited)expected_capacity.store_data_contention_cycles++;
    if(capacity.translation_full)expected_capacity.translation_full_cycles++;
    if(capacity.translation_service_stall)expected_capacity.translation_service_stall_cycles++;
    if(capacity.cache_stall)expected_capacity.cache_stall_cycles++;
  endtask
  task automatic reconcile_memory_counters();
    require(capacity.agu_accepted==expected_capacity.agu_accepted&&capacity.store_data_accepted==expected_capacity.store_data_accepted&&
            capacity.translation_enqueued==expected_capacity.translation_enqueued&&capacity.translation_accepted==expected_capacity.translation_accepted&&
            capacity.orphan_translations==expected_capacity.orphan_translations&&capacity.cache_accepted==expected_capacity.cache_accepted&&
            capacity.lsq_full_cycles==expected_capacity.lsq_full_cycles&&capacity.agu_contention_cycles==expected_capacity.agu_contention_cycles&&
            capacity.store_data_contention_cycles==expected_capacity.store_data_contention_cycles&&capacity.translation_full_cycles==expected_capacity.translation_full_cycles&&
            capacity.translation_service_stall_cycles==expected_capacity.translation_service_stall_cycles&&capacity.cache_stall_cycles==expected_capacity.cache_stall_cycles,
            "CPU14_W3_MEMORY_COUNTER","registered counts differ from independently sampled stage transfers and blocking reasons");
    require(capacity.lsq_occupancy<=8&&capacity.lsq_max_occupancy<=8&&capacity.translation_occupancy<=4&&capacity.translation_max_occupancy<=4,
            "CPU14_W3_MEMORY_CAPACITY","physical LSQ/translation capacity exceeded");
  endtask

  always @(posedge clk)begin
    if(!rst_n)begin memory_busy=0;response='0;delay_count=0;time_value=0;end
    else if(active&&!core_reset)begin
      rv64_memory expected_image;
      require(reset_campaign&&!memory_busy&&!reset_state.outstanding&&occupied==0,
        "CPU14_W3_CORE_RESET_DRAIN","local reset erased an accepted obligation");
      // Compare the old architectural prefix before replacing the reference
      // epoch. Otherwise an incorrect physical write could seed both images.
      for(int k=0;k<128;k++)require(physical.get8(DATA+64'(k))==model.memory.get8(DATA+64'(k)),
        "CPU14_W3_CORE_RESET_MEMORY","physical bytes differ from pre-reset architectural prefix");
      expected_image=new();foreach(model.memory.bytes[a])expected_image.bytes[a]=model.memory.bytes[a];
      reset_edges++;time_value=0;token_cluster.delete();expected_capacity='0;trace_index=0;done=0;
      // The new model retains independently expected bytes, in a distinct
      // object, so reference stores cannot mutate the physical responder.
      model=new(expected_image,null);
      model.reset(BASE,0);
    end else if(active)begin
      bit permitted_commit;
      int accepted_count,retired_count;
      permitted_commit=commit_ready;accepted_count=0;retired_count=0;
      cycles++;time_value++;model.tick(time_value,irq_lines);
      count_memory_transfers();
      if(reset_campaign&&admission_stop)begin
        for(int lane=0;lane<WIDTH;lane++)require(!allocated[lane].valid,
          "CPU14_W3_CORE_RESET_ADMISSION","fresh normal/IRQ owner entered while admission stopped");
        if(dispatch_blocked)irq_blocked_checks++;
      end
      if(!commit_ready)held_cycles++;
      for(int lane=0;lane<WIDTH;lane++)if(allocated[lane].valid)begin
        if(lane>0)require(allocated[lane-1].valid,"CPU14_W3_CORE_ALLOCATION_PREFIX","gap in allocation prefix");
        accepted_count++;
        require(!token_cluster.exists(allocated[lane].token),"CPU14_W3_CORE_TOKEN","dynamic token reused inside reset epoch");
        token_cluster[allocated[lane].token]=allocation_cluster[lane];
        if(delivery_mode!=2)require(allocation_cluster[lane]==0,"CPU14_W3_CORE_PLACEMENT","central/banked allocation used remote cluster");
        else if(allocated[lane].uop.kind==cpu08_pkg::OP_FP)require(allocation_cluster[lane]==1,"CPU14_W3_CORE_PLACEMENT","FP has only cluster-one execution");
        else if(allocated[lane].uop.kind==cpu08_pkg::OP_MDU)require(allocation_cluster[lane]==0,"CPU14_W3_CORE_PLACEMENT","MDU has only cluster-zero execution");
      end
      for(int p=0;p<cpu08_pkg::FU_COUNT;p++)if(issues[p].valid&&issue_ready[p])begin
        require(token_cluster.exists(issues[p].token)!=0&&token_cluster[issues[p].token]==issue_cluster[p],
                "CPU14_W3_CORE_CLUSTER_MATCH","execution port differs from allocated cluster");
        require(issue_cluster[p]==(delivery_mode==2&&(p==cpu08_pkg::FU_ALU1||p==cpu08_pkg::FU_FP)),
                "CPU14_W3_CORE_CLUSTER_PORT","static port compatibility differs");cluster_checks++;
      end
      if(accepted_count>case_peak_dispatch)case_peak_dispatch=accepted_count;
      if(accepted_count==WIDTH)begin wide_dispatch++;case_wide_dispatch++;end
      if(fusion_request.valid&&fusion_ready)case_fused++;
      if(req_valid&&req_ready)begin
        require(!memory_busy,"CPU14_W3_BUS_OWNER","accepted request replaced an outstanding request");
        require(request.kind inside {MEM_READ,MEM_WRITE},"CPU14_W3_BUS_KIND","smoke uses only ordinary reads and writes");
        pending=request;memory_busy=1;delay_count=int'((cycles+64'(seed))%4);
        response='0;response.id=request.id;
        require(!physical.fault(request.addr,8),"CPU14_W3_BUS_ADDRESS","unexpected physical address");
        if(request.kind==MEM_READ)response.rdata=physical.read(request.addr&~64'd7,8);
        else authorize_store(request);
        bus_checks++;
      end
      if(rsp_valid&&rsp_ready&&presented_stale)begin
        require(!memory_busy,"CPU14_W3_CORE_RESET_STALE","stale probe collided with live responder state");stale_checks++;
      end else if(rsp_valid&&rsp_ready)begin
        require(memory_busy&&response.id==pending.id,"CPU14_W3_BUS_OWNER","response lost its request identity");
        if(pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      #1;
      reconcile_memory_counters();
      for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
        retire_t observed;
        string error_text;
        require(permitted_commit,"CPU14_W3_CORE_COMMIT_GATE","retirement occurred during backpressure");
        if(lane>0)require(retired[lane-1].valid,"CPU14_W3_CORE_RETIRE_PREFIX","gap in architectural retirement prefix");
        observed=retired[lane];
        if(mutate_arch&&!mutation_fired&&observed.rd_write&&!observed.trap)begin
          observed.rd_data^=64'b1;mutation_fired=1;
          $display("CPU14_W3_ARCH_MUTATION_APPLIED pc=%h rd=%0d",observed.pc,observed.rd);
        end
        error_text=model.check(observed);
        if(error_text!="")$fatal(1,"CPU14_W3_ARCH_MISMATCH mode=%0d stall=%0d %s",case_mode,case_stall,error_text);
        if(!reset_campaign&&recording)baseline_trace.push_back(retired[lane]);
        else if(!reset_campaign)begin
          require(trace_index<baseline_trace.size(),"CPU14_W3_CORE_TRACE_LENGTH","extra architectural retirement");
          require(retired[lane]===baseline_trace[trace_index],"CPU14_W3_CORE_MODE_TRACE","feature modes changed architectural trace");
        end
        trace_index++;total_events++;retired_count++;
        if(retired[lane].insn[6:0] inside {7'h03,7'h07})load_events++;
        if(retired[lane].insn[6:0]==7'h53)fp_events++;
        if(retired[lane].insn[6:0]==7'h33&&retired[lane].insn[31:25]==1)mdu_events++;
        if(retired[lane].insn[6:0]==7'h63)branch_events++;
        if(retired[lane].trap)begin
          require(retired[lane].pc==finish_pc&&retired[lane].cause==3,
                  "CPU14_W3_CORE_TRAP","unexpected fault or termination point");
          done=1;
        end
      end
      if(retired_count>case_peak_retire)case_peak_retire=retired_count;
      if(retired_count==WIDTH)begin wide_retire++;case_wide_retire++;end
    end
  end
  always @(posedge clk)begin
    if(!rst_n)begin provider_seen=0;prior_provider_ack=0;last_response_id=0;end
    else if(active&&RECYCLE!=0)begin
      if(recycle_ack&&!prior_provider_ack)begin
        require(recycle_request&&!memory_busy&&!rsp_valid&&external_coherent_idle,
          "CPU14_CLOSURE_PROVIDER_BARRIER","provider acknowledged an epoch before old responses were impossible");
        provider_seen=0;
      end
      prior_provider_ack=recycle_ack;
      if(req_valid&&req_ready)begin
        require(request.id<8&&!provider_seen[int'(request.id)],"CPU14_CLOSURE_PROVIDER_TAG","external ID reused within provider epoch");
        provider_seen[int'(request.id)]=1;provider_requests++;
      end
      if(rsp_valid&&rsp_ready&&!presented_stale)last_response_id=response.id;
    end
  end
  always @(negedge clk)begin
    presented_stale=0;
    if(!rst_n||!active)begin req_ready=0;rsp_valid=0;commit_ready=0;end
    else begin
      req_ready=!memory_busy&&(cycles+64'(seed))%5!=1;
      if(memory_busy&&delay_count>0)delay_count--;
      rsp_valid=memory_busy&&delay_count==0;
      // Let the FP-state setup CSR retire before applying pressure; serial
      // setup cannot fill a blocked ROB. Require a full ROB and the complete
      // actual WIDTH-sized frontend offer before the first release.
      // The fixed minimum hold is followed by state-qualified release, so bus
      // timing cannot accidentally turn this into a narrow-dispatch campaign.
      if(case_stall!=0&&!initial_pressure_released)begin
        if(workload==2&&csrs.mstatus[14:13]!=0)initial_pressure_armed=1;
        if(initial_pressure_armed&&cycles>=256&&cycles%64<8&&backend.occupancy==16'(ENTRIES)&&(&frontend_offer))begin
          initial_pressure_released=1;pressure_cases++;
          $display("CPU14_W3_CORE_INITIAL_PRESSURE width=%0d mode=%0d cycle=%0d rob=%0d offer=%b seed=%0d",
                   WIDTH,case_mode,cycles,backend.occupancy,frontend_offer,seed);
        end
        require(initial_pressure_released||cycles<2048,"CPU14_W3_CORE_INITIAL_PRESSURE_TIMEOUT",
                $sformatf("rob=%0d decoded=%0d dispatched=%0d",backend.occupancy,frontend_metrics.decoded,frontend_metrics.dispatched));
      end
      // Only the external commitment handshake is delayed; no DUT state or
      // output is forced. Subsequent holds retain the same 8-of-64 cadence.
      commit_ready=case_stall==0||!initial_pressure_armed||(initial_pressure_released&&cycles%64<8);
      if(RECYCLE!=0)begin
        if($test$plusargs("MUTATE_PROVIDER_ACK")&&cycles==2)recycle_ack=1;
        case(provider_phase)
          0:if(reset_state.allocated_tags==8&&!memory_busy)begin
            provider_phase=1;provider_age=0;external_coherent_idle=0;
            provider_hold=provider_events%3==0?1:provider_events%3==1?8:32;
          end
          1:begin
            external_coherent_idle=0;req_ready=0;
            if(provider_age<2)begin
              presented_stale=1;rsp_valid=1;response='0;response.id=last_response_id;response.rdata=64'hbad0bad0;
            end else rsp_valid=0;
            require(!req_valid&&!recycle_request&&core_reset,"CPU14_CLOSURE_PROVIDER_EARLY","exhausted transport bypassed undrained provider epoch");
            provider_age++;
            if(provider_age>=provider_hold+2)begin provider_phase=2;provider_age=0;end
          end
          2:begin
            req_ready=0;rsp_valid=0;external_coherent_idle=1;
            if(recycle_request)begin
              recycle_ack=1;provider_epoch_expected=transport_recycles+1;provider_events++;
              provider_phase=3;provider_age=0;
            end
          end
          3:begin
            require(!req_valid&&transport_recycles==provider_epoch_expected&&reset_state.allocated_tags==0&&core_reset,
              "CPU14_CLOSURE_PROVIDER_ACK_HOLD","held acknowledgment allocated tags, reset the core, or repeated recycling");
            provider_age++;
            if(provider_age>=provider_hold)begin recycle_ack=0;provider_phase=0;end
          end
          default:$fatal(1,"CPU14_CLOSURE_PROVIDER_STATE");
        endcase
      end
      if(reset_campaign)begin
        commit_ready=core_reset&&!hold_commit;
        if(inject_stale)begin
          presented_stale=1;
          req_ready=0;rsp_valid=1;response='0;response.id=stale_id;response.rdata=64'hbad0bad0bad0bad0;
        end
      end
    end
  end

  task automatic run_case(input int mode,steering_mode,stall_mode);
    csr_state_t expected_state,observed_state;
    longint unsigned before_epochs,before_requests;
    before_epochs=provider_events;before_requests=provider_requests;
    @(negedge clk);rst_n=0;active=0;done=0;
    provider_phase=0;provider_age=0;recycle_ack=0;external_coherent_idle=1;
    case_mode=mode;case_steering=steering_mode;case_stall=stall_mode;fusion_enable=1;opcache_enable=1;
    delivery_mode=2'(mode);steering=1'(steering_mode);
    read_port_limit=stall_mode==0?2'd2:2'd1;write_port_limit=stall_mode==0?2'd2:2'd1;
    remote_port_limit=stall_mode==0?2'd2:2'd1;
    local_latency=stall_mode==0?8'd1:8'd2;remote_latency=stall_mode==0?8'd2:8'd4;
    recording=mode==0&&steering_mode==0&&stall_mode==0;trace_index=0;cycles=0;case_fused=0;
    expected_capacity='0;token_cluster.delete();
    case_wide_dispatch=0;case_wide_retire=0;case_peak_dispatch=0;case_peak_retire=0;initial_pressure_released=0;initial_pressure_armed=workload!=2;
    make_program();physical=new();
    foreach(image.bytes[a])physical.bytes[a]=image.bytes[a];
    model=new(image,null);model.reset(BASE,0);
    repeat(4)@(negedge clk);rst_n=1;active=1;
    while(!done&&cycles<50000)@(negedge clk);
    require(done,"CPU14_W3_CORE_TIMEOUT","bounded smoke did not retire its terminal trap");
    require(trace_index==248,"CPU14_W3_CORE_TRACE_LENGTH","complete fixed architectural program");
    require(model.x[0]==0&&model.x[20]==0&&model.x[22]==12&&model.x[23]==0&&model.x[28]==DATA,
            "CPU14_W3_CORE_FINAL_REGISTERS","loop, zero or data-pointer state differs");
    require(model.x[13]==64'h1122334455667788&&model.x[14]==64'h1122334455667787,
            "CPU14_W3_CORE_SKIPPED_STORE","taken branch allowed a younger store to change memory");
    for(int k=0;k<128;k++)require(physical.get8(DATA+64'(k))==model.memory.get8(DATA+64'(k)),
            "CPU14_W3_CORE_FINAL_MEMORY","external data bytes differ from independent architectural memory");
    require(model.x[2]==7&&model.f[2]==model.x[1]&&model.f[1]==64'h3ff8000000000000&&
            model.x[18]==model.f[3]&&model.x[19]==model.f[3]&&model.x[27]==model.f[1],
            "CPU14_W3_CORE_FP_NAMESPACE","FP moves, memory and same-number integer names differ");
    require(model.x[25]==model.x[17]&&model.x[26]==model.x[17]*2,
            "CPU14_W3_CORE_SPLIT_STORE","delayed data, forwarding or dependent load differs");
    expected_state=model.state;observed_state=csrs;expected_state.mcycle=0;observed_state.mcycle=0;
    require(observed_state===expected_state,"CPU14_W3_CORE_CSR_STATE","retirement/trap CSR state differs");csr_checks++;
    if(recording)require(baseline_trace.size()==248,"CPU14_W3_CORE_TRACE_LENGTH","baseline trace is incomplete");
    else begin require(trace_index==baseline_trace.size(),"CPU14_W3_CORE_TRACE_LENGTH","mode trace is incomplete");comparisons++;end
    if(fusion_enable)require(case_fused>0,"CPU14_W3_CORE_FUSION_EMPTY","enabled case executed no fused pair");
    else require(case_fused==0,"CPU14_W3_CORE_DISABLED_FUSION","disabled case executed a fused pair");
    if(opcache_enable)require(opcache.hit_operations>0,"CPU14_W3_CORE_OPCACHE_EMPTY","enabled loop had no decoded-cache hit");
    else require(opcache.hit_operations==0,"CPU14_W3_CORE_DISABLED_OPCACHE","disabled cache supplied operations");
    if(stall_mode!=0)require(initial_pressure_released&&case_wide_dispatch>0&&case_wide_retire>0,
            "CPU14_W3_CORE_WIDTH_EMPTY",$sformatf("dispatch=%0d retire=%0d peak_dispatch=%0d peak_retire=%0d rob_max=%0d full_stalls=%0d",
                case_wide_dispatch,case_wide_retire,case_peak_dispatch,case_peak_retire,backend.max_occupancy,backend.queue_full_stalls));
    require(fabric_state.prf_reads>0&&fabric_state.arrivals>0&&fabric_state.durable_writes>0&&fabric_state.replica_writes==2*fabric_state.durable_writes,
            "CPU14_W3_CORE_DELIVERY_EMPTY","actual PRF reads, route arrivals and atomic replica writes required");
    if(mode==2)require(fabric_state.remote_launches>0,"CPU14_W3_CORE_REMOTE_EMPTY","clustered program used no actual remote route");
    else require(fabric_state.remote_launches==0,"CPU14_W3_CORE_REMOTE_EMPTY","nonclustered program used a remote route");
    require(capacity.agu_accepted>0&&capacity.store_data_accepted>0&&capacity.translation_enqueued>0&&capacity.translation_accepted>0&&capacity.cache_accepted>0,
            "CPU14_W3_CORE_MEMORY_EMPTY","all accepted memory stages must execute");
    total_reads+=fabric_state.prf_reads;total_routes+=fabric_state.local_launches+fabric_state.remote_launches;
    total_local_routes+=fabric_state.local_launches;total_remote_routes+=fabric_state.remote_launches;
    total_cancellations+=fabric_state.cancellations;total_bank_waits+=fabric_state.bank_waits;total_remote_waits+=fabric_state.remote_waits;
    total_writes+=fabric_state.durable_writes;total_replica_writes+=fabric_state.replica_writes;
    total_agu+=capacity.agu_accepted;total_store_data+=capacity.store_data_accepted;
    total_translations+=capacity.translation_accepted;total_cache+=capacity.cache_accepted;
    total_fused+=case_fused;total_hits+=opcache.hit_operations;
    total_predictions+=prediction_state.reserved;total_prediction_cancel+=prediction_state.cancelled;
    total_prediction_validated+=prediction_state.fulfilled;
    modes|=1<<mode;policies|=1<<steering_mode;stalls|=1<<stall_mode;workloads|=1<<workload;tests++;
    $display("CPU14_W3_CORE_CASE workload=%0d width=%0d mode=%0d steering=%0d stall=%0d events=%0d cycles=%0d wide_dispatch=%0d wide_retire=%0d fused=%0d hits=%0d reads=%0d remote=%0d cancellations=%0d bank_waits=%0d remote_waits=%0d writes=%0d replica_writes=%0d agu=%0d store_data=%0d translations=%0d cache=%0d seed=%0d",workload,WIDTH,mode,steering_mode,stall_mode,trace_index,cycles,case_wide_dispatch,case_wide_retire,case_fused,opcache.hit_operations,fabric_state.prf_reads,fabric_state.remote_launches,fabric_state.cancellations,fabric_state.bank_waits,fabric_state.remote_waits,fabric_state.durable_writes,fabric_state.replica_writes,capacity.agu_accepted,capacity.store_data_accepted,capacity.translation_accepted,capacity.cache_accepted,seed);
    if(RECYCLE!=0)begin
      require(provider_events-before_epochs>=4&&provider_requests-before_requests>32,
        "CPU14_CLOSURE_PROVIDER_PROFILE","runtime profile never crossed the finite provider namespace");
      $display("CPU14_CLOSURE_CELL kind=recycle mode=%0d policy=%0d checks=%0d",mode,steering_mode,bus_checks);
    end
    active=0;
  endtask
`ifdef CPU_STANDALONE
  `include "tb/cpu14_closure_reset_campaign.svh"
`else
  `include "cores/cpu14/tb/cpu14_closure_reset_campaign.svh"
`endif
  initial begin
    external_coherent_idle=1;closure_snoop=0;recycle_ack=0;provider_phase=0;provider_age=0;provider_hold=0;
    provider_events=0;provider_epoch_expected=0;provider_requests=0;last_response_id=0;provider_seen=0;prior_provider_ack=0;
    irq_blocked_checks=0;reset_cases=0;warm_cases=0;pause_cases=0;stale_checks=0;reset_edges=0;
    req_ready=0;rsp_valid=0;commit_ready=0;active=0;done=0;memory_busy=0;time_value=0;
    fusion_enable=0;opcache_enable=0;recording=0;mutation_fired=0;case_mode=0;case_steering=0;case_stall=0;cycles=0;
    delivery_mode=0;steering=0;read_port_limit=2;write_port_limit=2;remote_port_limit=2;local_latency=1;remote_latency=2;
    initial_pressure_released=0;initial_pressure_armed=0;pressure_cases=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MUTATE_ARCH=%d",mutation_arg));
    require(seed>0&&(mutation_arg==0||mutation_arg==1),"CPU14_W3_CORE_CONFIGURATION","positive seed and Boolean mutation option required");
    mutate_arch=mutation_arg!=0;reset_campaign=$test$plusargs("RESET_CAMPAIGN");
    if(RECYCLE!=0)begin
      workload=0;baseline_trace.delete();
      run_case(0,0,0);run_case(1,0,0);run_case(2,0,0);run_case(2,1,0);
      require(tests==4&&total_events==992&&provider_events>=8&&provider_requests>32&&64'(stale_checks)>=provider_events*2,
        "CPU14_CLOSURE_PROVIDER_INVENTORY","small-tag actual core did not execute the declared provider barriers");
      $display("CPU14_CLOSURE_RECYCLE_PASS seed=%0d tests=%0d events=%0d epochs=%0d requests=%0d stale=%0d stores=%0d fabric_checks=%0d",seed,tests,total_events,provider_events,provider_requests,stale_checks,store_checks,fabric_checks);
      $finish;
    end
    if(reset_campaign)begin
      for(int profile=0;profile<4;profile++)for(int target=0;target<11;target++)if(target!=1||profile>=2)
        for(int kind=0;kind<2;kind++)for(int age=0;age<3;age++)reset_case(profile==3?2:profile,target,1'(kind),age,profile==3?1:0);
      require(reset_cases==252&&warm_cases==126&&pause_cases==126&&reset_edges>=252&&stale_checks>=252&&irq_blocked_checks>=24,
        "CPU14_CLOSURE_RESET_COVERAGE","missing real occupied reset, provider or IRQ case");
      $display("CPU14_CLOSURE_RESET_PASS width=6 seed=%0d cases=%0d warm=%0d pause=%0d reset_edges=%0d stale=%0d occupied=%0d events=%0d stores=%0d fabric_checks=%0d irq_blocked=%0d",seed,reset_cases,warm_cases,pause_cases,reset_edges,stale_checks,int'(observed_occupied),total_events,store_checks,fabric_checks,irq_blocked_checks);
      $finish;
    end
    for(workload=0;workload<3;workload++)begin
      baseline_trace.delete();
      for(int stall_mode=0;stall_mode<2;stall_mode++)for(int steering_mode=0;steering_mode<2;steering_mode++)
        for(int mode=0;mode<3;mode++)run_case(mode,steering_mode,stall_mode);
    end
    require(!mutate_arch,"CPU14_W3_ARCH_MUTATION_NOT_REACHED","requested mutation was not rejected");
    require(tests==36&&total_events==8928&&modes==7&&policies==3&&stalls==3&&workloads==7&&csr_checks==36&&comparisons==33,
            "CPU14_W3_CORE_INVENTORY","complete modes, timing profiles and architectural traces required");
    require(store_checks==504&&load_events==900&&branch_events==900&&fp_events==276&&mdu_events==36&&pressure_cases==18&&wide_dispatch>0&&wide_retire>0&&
            held_cycles>0&&total_fused>0&&total_hits>0,"CPU14_W3_CORE_NONVACUOUS","memory, branch, width and feature observations");
    require(fabric_checks>0&&stage_checks>0&&cluster_checks>0&&partial_stores>0&&total_reads>0&&total_local_routes>0&&total_remote_routes>0&&total_writes>0,
            "CPU14_W3_CORE_NONVACUOUS","independent transport, memory-stage, cluster and split-store observations");
    require(!$test$plusargs("MUTATE_ROUTE")&&!$test$plusargs("MUTATE_COUNTER")&&!$test$plusargs("MUTATE_REPLICA"),
            "CPU14_W3_MUTATION_NOT_REACHED","requested event mutation escaped its ordinary checker");
    require(total_predictions>0&&total_prediction_validated>0,"CPU14_W3_CORE_PREDICTION_EMPTY","enabled core made no independently checked precompletion prediction");
    $display("CPU14_W3_CORE_PREDICTION promises=%0d validated=%0d cancellations=%0d",total_predictions,total_prediction_validated,total_prediction_cancel);
    $display("CPU14_W3_CORE_PASS width=%0d tests=%0d events=%0d modes=%0d policies=%0d stalls=%0d csr_checks=%0d comparisons=%0d stores=%0d loads=%0d branches=%0d fp=%0d mdu=%0d pressure_cases=%0d bus_checks=%0d wide_dispatch=%0d wide_retire=%0d held=%0d fused=%0d hits=%0d fabric_checks=%0d memory_stage_checks=%0d cluster_checks=%0d partial_stores=%0d reads=%0d routes=%0d local_routes=%0d remote_routes=%0d cancellations=%0d bank_waits=%0d remote_waits=%0d writes=%0d replica_writes=%0d agu=%0d store_data=%0d translations=%0d cache=%0d seed=%0d",WIDTH,tests,total_events,modes,policies,stalls,csr_checks,comparisons,store_checks,load_events,branch_events,fp_events,mdu_events,pressure_cases,bus_checks,wide_dispatch,wide_retire,held_cycles,total_fused,total_hits,fabric_checks,stage_checks,cluster_checks,partial_stores,total_reads,total_routes,total_local_routes,total_remote_routes,total_cancellations,total_bank_waits,total_remote_waits,total_writes,total_replica_writes,total_agu,total_store_data,total_translations,total_cache,seed);
    $finish;
  end
endmodule
