`timescale 1ns/1ps
// Instruction-executing CPU15 evaluation. Workloads, independent retirement
// model, four mechanism ablations and interface observations share one program image.
module cpu15_temp_byte_integrated_tb #(
  parameter int WIDTH=4,ENTRIES=16,VP_ENTRIES=16,VP_THRESHOLD=2,
  RA_THRESHOLD=128,EXPLORATION_SLOTS=2,PSEUDO_BUDGET=64
);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu15_policy_ref_pkg::*;
  import cpu15_policy_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_wave3_ref_pkg::*;
  import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h1000,TRIGGER_PC=LOAD_PC,TRIGGER_ADDRESS=DATA;
  localparam logic[63:0] READ_A=DATA+64'h300,READ_B=DATA+64'h340,TEMP=DATA+64'h400,FINAL_OUT=DATA+64'h600;

  bit clk,rst_n,active,done,failed,trace_enabled;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready,value_prediction_enable;
  mem_req_t request;
  mem_rsp_t response;
  logic fabric_rsp_valid,fabric_rsp_ready;
  mem_rsp_t fabric_response;
  logic peer_valid,peer_ready,peer_rsp_valid;
  mem_req_t peer_request;
  mem_rsp_t peer_response;
  logic reservation_clear,snoop;
  logic[63:0] snoop_address,time_value;
  retire_t retired[WIDTH],baseline_trace[$];
  logic[63:0] retired_token[WIDTH];
  allocation_t allocated[WIDTH];
  live_t live[ENTRIES];
  issue_t issues[FU_COUNT];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  result_t results[FU_COUNT],memory_result,durable_results[2];
  logic memory_result_ready;
  logic[1:0] durable_accept;
  logic recover_valid,recover_inclusive;
  logic[63:0] recover_pc,recover_token;
  cpu14_memory_pkg::stage_event_t agu_events[2],store_data_events[1];
  cpu14_memory_pkg::stage_event_t translation_enqueue,translation_accept,cache_accept;
  memory_event_t memory_event,memory_completion,memory_replay,memory_translation;
  memory_debug_t memory_debug;
  value_prediction_debug_t prediction_debug;
  value_prediction_use_t prediction_use[ENTRIES][3];
  csr_state_t csrs;
  policy_debug_t policy_debug;
  bit policy_committed;
  int software_mask;
  longint unsigned policy_writes,case_policy_writes;
  logic core_reset;

  logic expected_runahead,external_runahead,hold_trigger,hold_prefetch,trigger_buffered,prefetch_buffered;
  logic[63:0] held_address,provider_accepted,provider_returned,provider_reordered;
  logic[15:0] provider_outstanding;
  runahead_debug_t runahead_debug;
  pseudo_event_t runahead_pseudo;
  logic[4095:0] checkpoint_image,restore_image,architectural_image;
  transport_event_t runahead_admit,runahead_send,runahead_response;
  logic[31:0] provider_seed;

  cpu15_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.VALUE_PREDICTOR_ENTRIES(VP_ENTRIES),.VALUE_PREDICTOR_THRESHOLD(VP_THRESHOLD),.RUNAHEAD_THRESHOLD(RA_THRESHOLD),.EXP_SLOTS(EXPLORATION_SLOTS),.MAX_PSEUDO(PSEUDO_BUDGET)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(external_runahead),.runahead_debug_o(runahead_debug),.runahead_pseudo_o(runahead_pseudo),
    .runahead_checkpoint_o(checkpoint_image),.runahead_restore_o(restore_image),
    .runahead_architectural_o(architectural_image),
    .runahead_admit_o(runahead_admit),.runahead_send_o(runahead_send),.runahead_response_o(runahead_response),
    .value_prediction_debug_o(prediction_debug),.value_prediction_use_o(prediction_use),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(1'b1),
    .transport_recycle_ack_i(1'b0),.transport_recycle_request_o(),.transport_recycles_o(),
    .quiescent_o(),.warm_reset_done_o(),.core_reset_no(core_reset),.admission_stop_o(),.dispatch_blocked_o(),
    .dispatch_offer_o(),.occupied_o(),.reset_debug_o(),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),
    .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),
    .durable_result_o(durable_results),.durable_accept_o(durable_accept),.completion_debug_o(),
    .launch_event_o(),.arrival_event_o(),.cancel_event_o(),.wait_event_o(),.write_event_o(),.fabric_debug_o(),
    .allocation_cluster_o(),.issue_cluster_o(),.agu_event_o(agu_events),.store_data_event_o(store_data_events),
    .translation_enqueue_o(translation_enqueue),.translation_accept_o(translation_accept),.cache_accept_o(cache_accept),
    .memory_capacity_o(),.prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(commit_ready),
    .memory_policy_i(MEM_CONSERVATIVE),.snoop_valid_i(snoop),.snoop_addr_i(snoop_address),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),.reservation_clear_o(reservation_clear),
    .retire_o(retired),.retire_token_o(retired_token),.csr_state_o(csrs),.policy_debug_o(policy_debug),.halted_o(),.debug_o(),
    .allocation_o(allocated),.live_o(live),.issue_o(issues),.issue_ready_o(issue_ready),
    .result_o(results),.result_ready_o(result_ready),.memory_result_o(memory_result),.memory_result_ready_o(memory_result_ready),
    .memory_issue_o(),.memory_token_o(),.memory_event_o(memory_event),.memory_completion_o(memory_completion),
    .memory_replay_o(memory_replay),.memory_translation_o(memory_translation),.memory_debug_o(memory_debug),
    .recover_valid_o(recover_valid),.recover_pc_o(recover_pc),.recover_token_o(recover_token),.recover_inclusive_o(recover_inclusive),
    .predictor_debug_o(),.frontend_debug_o(),.front_event_o(),.fusion_issue_o(),.fusion_issue_ready_o(),
    .fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(),.opcache_debug_o(),.opcache_events_o(),
    .fused_operations_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());

  cpu15_runahead_memory_model memory(
    .clk,.rst_n,.request_valid_i(req_valid),.request_ready_o(req_ready),.request_i(request),
    .response_valid_o(rsp_valid),.response_ready_i(rsp_ready),.response_o(response),
    .reservation_clear_i(reservation_clear),.hold_trigger_i(hold_trigger),.hold_prefetch_i(hold_prefetch),
    .release_trigger_now_i(1'b0),
    .trigger_address_i(held_address),.prefetch_address_i(READ_A),.seed_i(provider_seed),
    .peer_valid_i(peer_valid),.peer_ready_o(peer_ready),.peer_request_i(peer_request),
    .peer_response_valid_o(peer_rsp_valid),.peer_response_o(peer_response),
    .trigger_buffered_o(trigger_buffered),.prefetch_buffered_o(prefetch_buffered),
    .outstanding_o(provider_outstanding),.accepted_o(provider_accepted),.returned_o(provider_returned),
    .reordered_o(provider_reordered));
  assign snoop=memory.fabric.ev.valid&&memory.fabric.ev.master==1&&
    memory.fabric.ev.request.kind==MEM_WRITE&&!memory.fabric.ev.response.error;
  assign snoop_address=memory.fabric.ev.request.addr;

  rv64_memory image,reference_image;
  rv64_model model;
  typedef struct packed {
    bit validated,matched,used,replayed;
    logic[63:0] admission_cycle,use_cycle,validation_cycle;
  } prediction_record_t;
  typedef struct packed {
    logic[63:0] address,cycle;
    bit useful,late;
  } fill_record_t;
  prediction_record_t predicted[longint unsigned];
  fill_record_t fills[$];
  int fill_at_slot[8];
  bit shadow_valid[8];
  logic[63:0] shadow_address[8];
  longint unsigned demand_first[longint unsigned],physical_start[int unsigned],allocation_cycle[longint unsigned];
  mem_req_t physical_owner[int unsigned];
  logic[1:0] physical_class[int unsigned];
  bit authorized_stores[int unsigned];
  logic[4095:0] saved_checkpoint;
  bit checkpoint_live;
  longint unsigned held_until;
  logic[63:0] finish_pc;
  int seed=1,workload,variant,completed_cases,trace_index;
  longint unsigned checks,cycles,records,loads,stores,physical_reads,physical_writes;
  longint unsigned entries,restores,pseudos,executed,issued,fetches,prefetches,accepted_fills,rejected_fills;
  longint unsigned predictions,matched_values,mismatches,replays,early_captures,lead_cycles,correct_lead_cycles;
  longint unsigned useful_fills,late_fills,useless_fills,fill_evictions,pollution_misses;
  longint unsigned demand_latency,demand_returns,maximum_demand_latency,physical_latency;
  longint unsigned interface_toggles,trace_comparisons,total_records,total_comparisons;
  longint unsigned load_residence_cycles,max_load_residence,root_load_residence,root_loads;
  logic[3:0] prior_handshake;
  mem_req_t prior_request;
  mem_rsp_t prior_response;
  int trace_file;
  int victim_lower, wrong_path_lower, known_load, mixed_load, evicted_load, temporary_evictions, poisoned_writes;
  int byte_masks[4];
  cpu15_runahead_shadow temp_model;

  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s workload=%0d variant=%0d cycle=%0d %s",id,workload,variant,cycles,detail);end
  endtask
  function automatic logic[31:0] ld(input int offset,base_register,destination);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(3<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic logic[31:0] sd(input int offset,source,base_register);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|(3<<12)|
      ((32'(offset)&31)<<7)|32'h23;
  endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] pc);
    image.write(pc,64'(instruction),4);pc+=4;
  endtask
  task automatic make_program();
    logic[63:0] pc,body;
    image=new();pc=BASE;
    for(int n=0;n<256;n++)image.write(DATA+64'(8*n),64'(17+n),8);
    image.write(DATA,DATA+64'h400,8);
    emit(32'h00004517,pc); // AUIPC x10, 4 => DATA
    emit(ref_i(0,0,0,7),pc);
    emit(ref_i(1024,10,0,24),pc);
    emit(ref_i(3,0,0,4),pc);
    emit(32'h7c021073,pc); // identical real software policy on all four ablations
    if(workload==4)begin
      // A and B address the same direct-mapped cache slot but the root does not.
      emit(ld(776,10,8),pc); // demand prime A
      emit(ref_jump(int'(LOAD_PC-pc),1),pc);
      emit(sd(1536,7,10),pc);
      finish_pc=pc;emit(32'h00100073,pc);
      body=LOAD_PC;
      emit(ld(0,10,5),body); // root data is known nonzero only after return
      emit(32'h02029663,body); // bne x5,x0,+44: real architecture skips all temporary actions
      emit(sd(1024,4,10),body);
      emit((sd(1025,4,10)&~32'h7000),body); // SB x4 at offset 1
      emit((sd(1026,4,10)&~32'h7000)|32'h1000,body); // SH x4 at offset 2
      emit((sd(1028,4,10)&~32'h7000)|32'h2000,body); // SW x4 at offset 4
      emit((ld(1024,10,11)&~32'h7000)|32'h5000,body); // LHU -> known 0x0303
      emit((sd(1025,5,10)&~32'h7000),body); // poison replaces known byte at offset 1
      emit((ld(1024,10,12)&~32'h7000)|32'h5000,body); // LHU mixed known/poison
      emit(sd(1056,4,10),body); // direct-mapped temporary word replacement
      emit((ld(1024,10,13)&~32'h7000)|32'h4000,body); // LBU after eviction
      emit(32'h00100073,body); // stop explorer
      emit(ld(776,10,7),body); // re-read A on architectural path
      emit(32'h00008067,body);
      return;
    end
    if(workload==3)begin
      emit(ref_i(5,0,0,5),pc);emit(ref_i(9,0,0,6),pc);
      repeat(64)begin
        emit(ref_r(0,6,5,0,5),pc);
        emit(ref_r(0,5,7,4,7),pc);
        emit(ref_i(1,6,0,6),pc);
      end
    end else begin
      for(int iteration=0;iteration<6;iteration++)begin
        // The real store invalidates the root cache word before each call.
        // Five equal committed values train one repeated dynamic load PC;
        // the sixth changes it, creating one genuine mismatch opportunity.
        if(workload==0)emit(ref_i(iteration==5?1088:1024,10,0,13),pc);
        else emit(ref_i(iteration==5?9:7,0,0,13),pc);
        emit(sd(0,13,10),pc);emit(32'h0ff0000f,pc);
        emit(ref_jump(int'(LOAD_PC-pc),1),pc);
        if(workload==2)emit(ref_i(64,24,0,24),pc);
      end
    end
    emit(sd(1536,7,10),pc);
    finish_pc=pc;emit(32'h00100073,pc);
    body=LOAD_PC;
    emit(ld(0,10,5),body);
    if(workload==0)begin
      emit(ld(0,5,6),body);
      emit(ref_r(0,6,7,0,7),body);
    end else begin
      emit(ref_r(0,5,7,0,7),body);
      for(int n=0;n<8;n++)begin
        emit(ld(8*n,24,14+n),body);
        emit(ref_r(0,14+n,7,0,7),body);
      end
    end
    emit(32'h00008067,body);
  endtask

  task automatic authorize_store(input mem_req_t request_sample);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!runahead_debug.active&&!runahead_debug.entry,"CPU15_EVAL_STORE_VISIBLE","exploratory work wrote physical memory");
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&
      expected.mem_addr==request_sample.addr&&expected.mem_mask==request_sample.wstrb,
      "CPU15_EVAL_STORE_VISIBLE","physical write was not the next independent architectural store");
    for(int byte_index=0;byte_index<8;byte_index++)if(request_sample.wstrb[byte_index])
      check(expected.mem_wdata[8*byte_index+:8]==request_sample.wdata[8*byte_index+:8],
        "CPU15_EVAL_STORE_VISIBLE","physical store data differs from independent sequential execution");
    check(!authorized_stores.exists(int'(request_sample.id)),"CPU15_EVAL_STORE_OWNER","physical write owner reused");
    authorized_stores[int'(request_sample.id)]=1;
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    bit barrier;
    int slot;
    longint unsigned key,latency;
    logic[63:0] address;
    cycles++;time_value++;model.tick(time_value,12'b0);
    check(cycles<150000,"CPU15_EVAL_TIMEOUT","architectural workload did not complete");
    barrier=runahead_debug.active||runahead_debug.entry;

    // The energy proxy is exact Hamming activity on the external payloads and
    // handshakes observed at cycle boundaries. It is not a power estimate.
    interface_toggles+=64'($countones(request^prior_request)+$countones(response^prior_response));
    interface_toggles+=64'($countones({req_valid,req_ready,rsp_valid,rsp_ready}^prior_handshake));
    prior_handshake={req_valid,req_ready,rsp_valid,rsp_ready};
    prior_request=request;prior_response=response;
    for(int n=0;n<WIDTH;n++)if(allocated[n].valid)begin
      check(!allocation_cycle.exists(allocated[n].token),"CPU15_EVAL_ALLOCATION_OWNER","allocated dynamic token reused");
      allocation_cycle[allocated[n].token]=cycles;
    end
    for(int n=0;n<FU_COUNT;n++)begin
      if(issues[n].valid&&issue_ready[n])issued++;
      if(results[n].valid&&result_ready[n])executed++;
    end
    if(prediction_debug.admitted)begin
      prediction_record_t item;
      key=prediction_debug.owner.token;
      check(!predicted.exists(key),"CPU15_EVAL_PREDICTION_OWNER","accepted prediction reused a dynamic owner");
      item='0;item.admission_cycle=cycles;predicted[key]=item;predictions++;
    end
    for(int e=0;e<ENTRIES;e++)for(int source=0;source<3;source++)if(prediction_use[e][source].valid)begin
      key=prediction_use[e][source].owner.token;
      check(predicted.exists(key),"CPU15_EVAL_PREDICTION_OWNER","consumer capture lacks an accepted prediction owner");
      if(!predicted[key].used)begin predicted[key].used=1;predicted[key].use_cycle=cycles;end
      early_captures++;
    end
    if(prediction_debug.actual_validated)begin
      key=prediction_debug.owner.token;
      check(predicted.exists(key)&&!predicted[key].validated,"CPU15_EVAL_PREDICTION_OWNER","validation owner missing or duplicated");
      predicted[key].validated=1;predicted[key].matched=prediction_debug.actual_match;
      predicted[key].validation_cycle=cycles;
      if(prediction_debug.actual_match)matched_values++;else mismatches++;
      if(predicted[key].used&&predicted[key].use_cycle<cycles)begin
        lead_cycles+=cycles-predicted[key].use_cycle;
        if(prediction_debug.actual_match)correct_lead_cycles+=cycles-predicted[key].use_cycle;
      end
    end
    if(prediction_debug.replay_accepted)begin
      key=prediction_debug.owner.token;
      check(predicted.exists(key),"CPU15_EVAL_PREDICTION_OWNER","replay owner missing");
      predicted[key].replayed=1;replays++;
    end
    foreach(predicted[p])if(predicted[p].validated&&!predicted[p].matched&&!predicted[p].replayed)
      check(cycles-predicted[p].validation_cycle<16,"CPU15_EVAL_VALUE_REPLAY","real value mismatch failed to cause bounded replay");

    if(runahead_debug.entry)begin entries++;check(!checkpoint_live,"CPU15_EVAL_CHECKPOINT","nested checkpoint");end
    if(runahead_debug.capture)begin
      check(!checkpoint_live,"CPU15_EVAL_CHECKPOINT","duplicate capture");
      for(int r=0;r<32;r++)begin
        check(checkpoint_image[r*64+:64]==model.x[r],"CPU15_EVAL_CHECKPOINT","integer checkpoint differs from independent retirement");
        check(checkpoint_image[2048+r*64+:64]==model.f[r],"CPU15_EVAL_CHECKPOINT","FP checkpoint differs from independent retirement");
      end
      checkpoint_live=1;saved_checkpoint=checkpoint_image;
      temp_model=new();temp_model.reset(model.x,LOAD_PC+4,5);
    end
    if(runahead_debug.restore)begin
      check(checkpoint_live&&restore_image===saved_checkpoint,"CPU15_EVAL_RESTORE","restored architectural image changed");
      checkpoint_live=0;restores++;
    end
    if(runahead_pseudo.valid)begin
      shadow_event_t ev;
      logic [31:0] insn;
      check(checkpoint_live,"CPU15_TEMP_BYTE_CHECKPOINT","pseudo action without architectural checkpoint");
      insn=32'(image.read(temp_model.pc,4));ev=temp_model.step(insn);
      check(ev.supported&&runahead_pseudo.pc==ev.pc&&runahead_pseudo.insn==insn&&
        runahead_pseudo.next_pc==ev.next_pc&&runahead_pseudo.kind==ev.kind&&runahead_pseudo.poison==ev.poison&&
        runahead_pseudo.rd_write==ev.rd_write,"CPU15_TEMP_BYTE_DECODE","exploratory event differs from independent decoding");
      if(ev.rd_write)check(runahead_pseudo.rd==ev.rd&&runahead_pseudo.value==ev.value,
        "CPU15_TEMP_BYTE_RESULT","temporary result differs from independent byte oracle");
      if(ev.kind==RA_STORE)begin
        check(runahead_pseudo.address==ev.address&&runahead_pseudo.address_poison==ev.address_poison&&
          runahead_pseudo.mask==ev.mask&&runahead_pseudo.store_data==ev.store_data&&
          runahead_pseudo.data_poison==ev.data_poison&&runahead_pseudo.temporary_store==ev.temporary_store&&
          runahead_pseudo.temporary_reject==ev.temporary_reject&&runahead_pseudo.temporary_eviction==ev.temporary_eviction,
          "CPU15_TEMP_BYTE_STORE","temporary store bytes, poison or eviction mismatch");
        case(ev.mask)
          8'h01:byte_masks[0]++;
          8'h03:byte_masks[1]++;
          8'h0f:byte_masks[2]++;
          8'hff:byte_masks[3]++;
          default:$fatal(1,"CPU15_TEMP_BYTE_UNEXPECTED_MASK");
        endcase
        if(ev.temporary_eviction)temporary_evictions++;
        if(ev.data_poison)poisoned_writes++;
      end
      if(ev.kind==RA_LOAD)begin
        check(runahead_pseudo.address==ev.address&&runahead_pseudo.mask==ev.mask&&
          runahead_pseudo.forward_mask==ev.forward_mask&&runahead_pseudo.poison_mask==ev.poison_mask&&
          runahead_pseudo.miss_mask==ev.miss_mask&&runahead_pseudo.prefetched==ev.prefetched,
          "CPU15_TEMP_BYTE_MASKS","temporary load forwarding, poison or missing-byte mask mismatch");
        if(ev.rd==11&&ev.value==64'h0303&&ev.forward_mask==3)known_load++;
        if(ev.rd==12&&ev.forward_mask==1&&ev.poison_mask==2&&ev.poison)mixed_load++;
        if(ev.rd==13&&ev.miss_mask==1&&ev.poison&&!ev.prefetched)evicted_load++;
      end
      pseudos++;
    end
    if(runahead_admit.valid)begin
      if(runahead_admit.class_id==1)fetches++;
      if(runahead_admit.class_id==2)begin
        prefetches++;
        check(runahead_admit.request.kind==MEM_READ&&!runahead_admit.request.instruction,
          "CPU15_EVAL_PREFETCH_KIND","exploration data request changed kind");
      end
    end
    if(dut.dcache.mem_rsp_valid_i&&dut.dcache.mem_rsp_ready_o&&!dut.dcache.out_bypass_q&&
      !dut.dcache.mem_rsp_i.response.error&&dut.dcache.miss_q[dut.dcache.out_mshr_q].version==dut.dcache.version_q)begin
      address=dut.dcache.miss_q[dut.dcache.out_mshr_q].address;
      fill_at_slot[int'((address>>3)%8)]=-1;
    end
    if(runahead_debug.fill_accepted)begin
      fill_record_t item;
      address={dut.ra_fill_address[63:3],3'b0};slot=int'((address>>3)%8);
      if(dut.dcache.line_q[slot%4][slot/4].valid&&
         dut.dcache.line_q[slot%4][slot/4].address!=address)fill_evictions++;
      item='0;item.address=address;item.cycle=cycles;
      item.late=0;
      foreach(physical_owner[p])if(physical_class[p]==0&&!physical_owner[p].instruction&&
        physical_owner[p].kind==MEM_READ&&physical_owner[p].addr==address)item.late=1;
      fills.push_back(item);fill_at_slot[slot]=fills.size()-1;accepted_fills++;
    end
    if(runahead_debug.fill_rejected)rejected_fills++;
    if(dut.dcache.invalidate_i)begin
      for(int n=0;n<8;n++)begin fill_at_slot[n]=-1;shadow_valid[n]=0;end
    end
    if(dut.dcache.req_valid_i&&dut.dcache.req_ready_o)begin
      address={dut.dcache.req_i.request.addr[63:3],3'b0};slot=int'((address>>3)%8);
      if(dut.dcache.req_i.request.kind==MEM_READ)begin
        bit actual_hit,shadow_hit;
        actual_hit=dut.dcache.line_q[slot%4][slot/4].valid&&
          dut.dcache.line_q[slot%4][slot/4].address==address;
        shadow_hit=shadow_valid[slot]&&shadow_address[slot]==address;
        if(!actual_hit&&shadow_hit)pollution_misses++;
        shadow_valid[slot]=1;shadow_address[slot]=address;
        if(actual_hit&&fill_at_slot[slot]>=0&&fills[fill_at_slot[slot]].address==address)
          fills[fill_at_slot[slot]].useful=1;
        if(!demand_first.exists(address))demand_first[address]=cycles;
      end else begin
        for(int n=0;n<8;n++)begin
          if(shadow_valid[n]&&shadow_address[n][63:4]==address[63:4])shadow_valid[n]=0;
          if(fill_at_slot[n]>=0&&fills[fill_at_slot[n]].address[63:4]==address[63:4])fill_at_slot[n]=-1;
        end
      end
    end
    if(req_valid&&req_ready)begin
      check(!physical_owner.exists(int'(request.id)),"CPU15_EVAL_PHYSICAL_OWNER","live external request ID reused");
      physical_owner[int'(request.id)]=request;physical_start[int'(request.id)]=cycles;
      physical_class[int'(request.id)]=runahead_send.class_id;
      if(!request.instruction&&request.kind==MEM_READ&&runahead_send.class_id==0)begin
        if(request.addr==DATA+64'd776)victim_lower++;
        if(request.addr==DATA+64'd840)wrong_path_lower++;
      end
      if(request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;end
      else begin
        physical_reads++;
        if(!request.instruction&&request.addr==DATA)begin
          foreach(physical_owner[other])if(other!=int'(request.id))
            check(physical_owner[other].instruction||physical_owner[other].kind!=MEM_READ||physical_owner[other].addr!=DATA,
              "CPU15_EVAL_PROVIDER_SCOPE","root hold rule requires at most one accepted root-word read");
          held_until=cycles+600;
        end
      end
    end
    if(rsp_valid&&rsp_ready)begin
      check(physical_owner.exists(int'(response.id)),"CPU15_EVAL_PHYSICAL_OWNER","returned payload lacks an accepted physical owner");
      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;
      if(!physical_owner[int'(response.id)].instruction&&physical_owner[int'(response.id)].kind==MEM_READ)begin
        demand_latency+=latency;demand_returns++;
        if(latency>maximum_demand_latency)maximum_demand_latency=latency;
      end
      physical_owner.delete(int'(response.id));physical_start.delete(int'(response.id));physical_class.delete(int'(response.id));
    end
    #1;
    if(barrier)for(int n=0;n<WIDTH;n++)check(!retired[n].valid,"CPU15_EVAL_PSEUDO_RETIRE","pseudo-retirement escaped into architectural state");
    for(int n=0;n<WIDTH;n++)if(retired[n].valid)begin
      string error_text;
      error_text=model.check(retired[n]);check(error_text=="","CPU15_EVAL_ARCHITECTURE",error_text);
      if(variant==0)baseline_trace.push_back(retired[n]);
      else begin
        check(trace_index<baseline_trace.size()&&retired[n]===baseline_trace[trace_index],
          "CPU15_EVAL_ABLATION_TRACE","identical workload changed architectural trace across mechanism controls");
        trace_comparisons++;
      end
      $fdisplay(trace_file,"%0d %0d %0d %h",workload,variant,trace_index,retired[n]);
      records++;trace_index++;
      if(retired[n].mem_valid)begin
        if(retired[n].mem_write)stores++;
        else begin
          loads++;
          check(allocation_cycle.exists(retired_token[n]),"CPU15_EVAL_ALLOCATION_OWNER","retired load lacks accepted allocation");
          latency=cycles-allocation_cycle[retired_token[n]];load_residence_cycles+=latency;
          if(latency>max_load_residence)max_load_residence=latency;
          if(retired[n].pc==LOAD_PC)begin root_load_residence+=latency;root_loads++;end
        end
      end
      allocation_cycle.delete(retired_token[n]);
      if(retired[n].trap)begin
        check(retired[n].pc==finish_pc&&retired[n].cause==3,"CPU15_EVAL_TERMINAL",$sformatf("unexpected trap pc=%h cause=%0d",retired[n].pc,retired[n].cause));done=1;
      end
    end
  end

  always @(negedge clk)if(rst_n&&active)begin
    // Identical bounded service policy across all four mechanism variants:
    // every physical root-word read waits 600 cycles from its own acceptance.
    hold_trigger=cycles<held_until;commit_ready=1;
    if(memory.fabric.ev.valid&&!memory.fabric.ev.response.error&&memory.fabric.ev.request.kind==MEM_WRITE)begin
      check(memory.fabric.ev.master==0&&authorized_stores.exists(int'(memory.fabric.ev.request.id)),
        "CPU15_EVAL_COHERENT_STORE","coherent memory changed without architectural authorization");
      authorized_stores.delete(int'(memory.fabric.ev.request.id));
    end
  end

  task automatic run_case(input int workload_id,variant_id);
    @(negedge clk);active=0;rst_n=0;commit_ready=0;done=0;
    workload=workload_id;variant=variant_id;value_prediction_enable=variant[0];external_runahead=variant[1];
    if(variant==0)baseline_trace.delete();
    cycles=0;records=0;loads=0;stores=0;physical_reads=0;physical_writes=0;victim_lower=0;wrong_path_lower=0;known_load=0;mixed_load=0;evicted_load=0;temporary_evictions=0;poisoned_writes=0;foreach(byte_masks[i])byte_masks[i]=0;
    entries=0;restores=0;pseudos=0;executed=0;issued=0;fetches=0;prefetches=0;accepted_fills=0;rejected_fills=0;
    predictions=0;matched_values=0;mismatches=0;replays=0;early_captures=0;lead_cycles=0;correct_lead_cycles=0;
    useful_fills=0;late_fills=0;useless_fills=0;fill_evictions=0;pollution_misses=0;
    demand_latency=0;demand_returns=0;maximum_demand_latency=0;physical_latency=0;
    interface_toggles=0;trace_comparisons=0;trace_index=0;time_value=0;
    load_residence_cycles=0;max_load_residence=0;root_load_residence=0;root_loads=0;prior_handshake=0;allocation_cycle.delete();
    predicted.delete();fills.delete();demand_first.delete();physical_start.delete();physical_owner.delete();physical_class.delete();authorized_stores.delete();
    for(int n=0;n<8;n++)begin fill_at_slot[n]=-1;shadow_valid[n]=0;shadow_address[n]=0;end
    checkpoint_live=0;saved_checkpoint=0;held_until=0;hold_trigger=0;hold_prefetch=0;held_address=DATA;
    peer_valid=0;peer_request='0;provider_seed=32'(seed);prior_request='0;prior_response='0;
    make_program();repeat(5)@(posedge clk);@(negedge clk);#1;
    reference_image=new();
    foreach(image.bytes[a])begin
      reference_image.bytes[a]=image.bytes[a];memory.fabric.physical[a]=image.bytes[a];memory.fabric.architectural[a]=image.bytes[a];
    end
    model=new(reference_image,null);model.reset(BASE,0);memory.fabric.seed=32'(seed);memory.fabric.max_delay=1+32'(seed%3);
    active=1;rst_n=1;commit_ready=1;
    wait(done);@(negedge clk);#1;
    check(trace_index==baseline_trace.size(),"CPU15_EVAL_ABLATION_TRACE","variant did not compare the complete trace");
    check(memory.fabric.model_word(DATA+1536)==model.memory.read(DATA+1536,8)&&authorized_stores.num()==0,
      "CPU15_EVAL_FINAL_MEMORY","terminal coherent output differs from independent architectural memory");
    if(!value_prediction_enable)check(predictions==0,"CPU15_EVAL_DISABLED","disabled value prediction executed");
    if(!external_runahead)check(entries==0&&prefetches==0&&pseudos==0,"CPU15_EVAL_DISABLED","disabled runahead executed");
    if(workload==3)check(predictions==0&&entries==0,"CPU15_EVAL_COMPUTE_CONTROL","compute-only control invented memory speculation");
    check(entries==restores&&!checkpoint_live,"CPU15_EVAL_RESTORE","checkpoint remained outstanding at termination");
    foreach(fills[f])begin
      if(fills[f].useful)useful_fills++;
      else if(fills[f].late)late_fills++;
      else useless_fills++;
    end
    check(useful_fills+late_fills+useless_fills==accepted_fills,"CPU15_EVAL_FILL_ACCOUNTING","accepted fills did not partition exactly");
    check(predictions==matched_values+mismatches,"CPU15_EVAL_PREDICTION_ACCOUNTING","accepted predictions did not all receive real validation");
    check(memory.fabric.model_word(TEMP)==model.memory.read(TEMP,8)&&
      memory.fabric.model_word(TEMP+32)==model.memory.read(TEMP+32,8)&&physical_writes==1,
      "CPU15_TEMP_BYTE_NONVISIBILITY","temporary store reached coherent memory");
    $display("CPU15_TEMP_BYTE_OBS variant=%0d pseudo=%0d byte=%0d half=%0d word=%0d double=%0d known=%0d mixed=%0d evicted=%0d evictions=%0d poisoned_stores=%0d data_prefetch=%0d",
      variant,pseudos,byte_masks[0],byte_masks[1],byte_masks[2],byte_masks[3],known_load,mixed_load,evicted_load,temporary_evictions,poisoned_writes,prefetches);
    if(external_runahead)
      check(pseudos==10&&byte_masks[0]==2&&byte_masks[1]==1&&byte_masks[2]==1&&byte_masks[3]==2&&
        known_load==1&&mixed_load==1&&evicted_load==1&&temporary_evictions==1&&poisoned_writes==1&&prefetches==0,
        "CPU15_TEMP_BYTE_EXPOSURE","missing actual partial forwarding, poison replacement or temporary eviction");
    else
      check(pseudos==0&&prefetches==0,"CPU15_TEMP_BYTE_DISABLED","disabled runahead executed temporary operations");
    completed_cases++;total_records+=records;total_comparisons+=trace_comparisons;
    $display("CPU15_EVAL_CASE workload=%0d variant=%0d cycles=%0d records=%0d comparisons=%0d loads=%0d stores=%0d physical_reads=%0d physical_writes=%0d entries=%0d restores=%0d pseudo=%0d issued=%0d executed=%0d fetches=%0d prefetches=%0d accepted_fills=%0d rejected_fills=%0d useful_fills=%0d late_fills=%0d useless_fills=%0d fill_evictions=%0d pollution_misses=%0d predictions=%0d matched_values=%0d mismatches=%0d replays=%0d early_captures=%0d lead_cycles=%0d correct_lead_cycles=%0d data_response_latency=%0d data_returns=%0d maximum_data_response_latency=%0d physical_latency=%0d interface_toggles=%0d cache_hits=%0d cache_misses=%0d load_residence_cycles=%0d max_load_residence=%0d root_load_residence=%0d root_loads=%0d",
      workload,variant,cycles,records,trace_comparisons,loads,stores,physical_reads,physical_writes,entries,restores,pseudos,issued,executed,fetches,prefetches,accepted_fills,rejected_fills,useful_fills,late_fills,useless_fills,fill_evictions,pollution_misses,predictions,matched_values,mismatches,replays,early_captures,lead_cycles,correct_lead_cycles,demand_latency,demand_returns,maximum_demand_latency,physical_latency,interface_toggles,dut.cache_hits,dut.cache_misses,load_residence_cycles,max_load_residence,root_load_residence,root_loads);
    active=0;
  endtask

  initial begin
    string output_path;
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    if(!$value$plusargs("TRACE_FILE=%s",output_path))output_path="cpu15-evaluation-traces.txt";
    trace_file=$fopen(output_path,"w");check(trace_file!=0,"CPU15_EVAL_TRACE_FILE","cannot open complete architectural trace");
    $display("CPU15_EVAL_BEGIN seed=%0d width=%0d table=%0d confidence=%0d entry_age=%0d exploration_slots=%0d pseudo_budget=%0d",
      seed,WIDTH,VP_ENTRIES,VP_THRESHOLD,RA_THRESHOLD,EXPLORATION_SLOTS,PSEUDO_BUDGET);
    for(int v=0;v<4;v++)run_case(4,v);
    check(!failed&&completed_cases==4,"CPU15_EVAL_PRODUCT","missing workload/variant product");
    $fclose(trace_file);
    $display("CPU15_EVAL_PASS cases=%0d records=%0d comparisons=%0d checks=%0d",completed_cases,total_records,total_comparisons,checks);
    $finish;
  end
  initial begin #50000000;$fatal(1,"CPU15_EVAL_WATCHDOG");end
endmodule

