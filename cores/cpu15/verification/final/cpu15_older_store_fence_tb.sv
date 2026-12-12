`timescale 1ns/1ps
// Actual core, fetched exploratory instructions, real coherent fabric and independent oracles.
module cpu15_older_store_fence_tb #(parameter int WIDTH=6,ENTRIES=16, parameter bit CHANGE=1);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_trigger_cov_pkg::*;
  import cpu15_wave3_ref_pkg::*;
  import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h100,TRIGGER_PC=BASE+64'h200,TRIGGER_ADDRESS=DATA+64'h200;
  localparam logic[63:0] READ_A=DATA+64'h300,READ_B=DATA+64'h340,TEMP=DATA+64'h400,FINAL_OUT=DATA+64'h600;

  bit clk,rst_n,active,done,failed,trace_enabled;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready,value_prediction_enable;
  mem_req_t request;
  mem_rsp_t response;
  logic fabric_rsp_valid,fabric_rsp_ready;
  bit store_held,store_was_held,store_committed_here;
  logic[15:0] held_store_id;
  logic[63:0] held_store_token,held_started,store_response_cycle,store_retire_cycle,fence_retire_cycle,prediction_admit_cycle;
  int stall_cycles,head_samples,blocked_load_samples;
  wire older_store_stall=store_held&&fabric_rsp_valid&&fabric_response.id==held_store_id;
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
  logic core_reset;

  logic runahead_enable,hold_trigger,hold_prefetch,trigger_buffered,prefetch_buffered;
  logic[63:0] held_address,provider_accepted,provider_returned,provider_reordered;
  logic[15:0] provider_outstanding;
  runahead_debug_t runahead_debug;
  pseudo_event_t runahead_pseudo;
  logic[4095:0] checkpoint_image,restore_image,architectural_image;
  transport_event_t runahead_admit,runahead_send,runahead_response;
  logic[31:0] provider_seed;

  cpu15_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(runahead_enable),.runahead_debug_o(runahead_debug),.runahead_pseudo_o(runahead_pseudo),
    .runahead_checkpoint_o(checkpoint_image),.runahead_restore_o(restore_image),
    .runahead_architectural_o(architectural_image),
    .runahead_admit_o(runahead_admit),.runahead_send_o(runahead_send),.runahead_response_o(runahead_response),
    .value_prediction_debug_o(prediction_debug),.value_prediction_use_o(prediction_use),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(provider_outstanding==0),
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
    .retire_o(retired),.retire_token_o(retired_token),.csr_state_o(csrs),.halted_o(),.debug_o(),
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
    .response_valid_o(fabric_rsp_valid),.response_ready_i(fabric_rsp_ready),.response_o(fabric_response),
    .reservation_clear_i(reservation_clear),.hold_trigger_i(hold_trigger),.hold_prefetch_i(hold_prefetch),
    .release_trigger_now_i((case_id==7&&runahead_debug.state==4)||matrix_release),
    .trigger_address_i(held_address),.prefetch_address_i(READ_A),.seed_i(provider_seed),
    .peer_valid_i(peer_valid),.peer_ready_o(peer_ready),.peer_request_i(peer_request),
    .peer_response_valid_o(peer_rsp_valid),.peer_response_o(peer_response),
    .trigger_buffered_o(trigger_buffered),.prefetch_buffered_o(prefetch_buffered),
    .outstanding_o(provider_outstanding),.accepted_o(provider_accepted),.returned_o(provider_returned),
    .reordered_o(provider_reordered));
  assign rsp_valid=fabric_rsp_valid&&!older_store_stall;
  assign fabric_rsp_ready=rsp_ready&&!older_store_stall;
  assign response=fabric_response;
  assign snoop=memory.fabric.ev.valid&&memory.fabric.ev.master==1&&
    memory.fabric.ev.request.kind==MEM_WRITE&&!memory.fabric.ev.response.error;
  assign snoop_address=memory.fabric.ev.request.addr;

  rv64_memory image,reference_image;
  rv64_model model;
  cpu15_runahead_shadow shadow;
  cpu15_trigger_coverage coverage;
  typedef struct packed {
    uop_t uop;
    logic[7:0] physical;
    bit killed,retired;
  } owner_record_t;
  typedef bit[343:0] owner_key_t;
  typedef struct packed {
    logic[1:0] class_id;
    mem_req_t request;
    logic[15:0] physical_id;
    bit sent,returned,admitted_after_probe;
  } transport_record_t;
  owner_record_t owners[longint unsigned];
  longint unsigned pending_owners[$];
  transport_record_t transport_owners[owner_key_t];
  mem_rsp_t fetched_words[longint unsigned];
  bit authorized_stores[int unsigned];
  int prefetches_by_pc[longint unsigned];
  value_prediction_owner_t epoch_owner;
  bit epoch_live,checkpoint_seen,ack_seen,trigger_seen,restore_seen,source_updated;
  logic matrix_release,matrix_offer;
  int matrix_state,matrix_mode;
  longint unsigned matrix_wait_start,matrix_physical_cycle,matrix_notification_cycle;
  logic[2:0] matrix_physical_state,matrix_notification_state;
  assign matrix_state=(case_id-8)%4+1;
  assign matrix_mode=(case_id-8)/4;
  // A real provider response can be presented on RESTORE itself. Its registered
  // notification must be suppressed after that completed controller epoch.
  assign matrix_release=case_id>=8&&matrix_wait_start!=0&&
    ((matrix_state==4&&runahead_debug.state==4)||
     matrix_offer);

  bit prediction_seen,prediction_early,prediction_replayed,prediction_retry,trigger_physical_seen;
  bit held_prediction_seen,held_prediction_done,trigger_response_after_restore;
  bit peer_sent,peer_returned,peer_snoop_seen,sameedge_trigger;
  logic[4095:0] saved_image;
  logic[63:0] saved_instret,entry_cycle,drain_cycle,restore_cycle,prediction_hold_start;
  logic[63:0] trigger_token,prediction_token,finish_pc,trigger_release_cycle,trigger_request_cycle,trigger_response_cycle;
  logic[15:0] trigger_physical_id;
  longint unsigned checks,cycles,architectural_records,trace_comparisons,physical_reads,physical_writes,coherent_stores;
  longint unsigned entries,captures,acknowledgements,restores,pseudos,fetch_admissions,prefetch_admissions,exploration_responses;
  longint unsigned predictions,early_consumers,prediction_replays,late_triggers,max_exploration;
  longint unsigned peer_events,stale_fills,valid_fills,sameedge_triggers,case_stale_fills;
  longint unsigned case_cycles,case_records,case_pseudos,case_entries,case_restores,case_prefetches,case_fetches,case_stores,case_physical_reads;
  int seed=1,case_id,trace_index,completed_cases;

  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s case=%0d cycle=%0d %s",id,case_id,case_cycles,detail);end
  endtask
  function automatic bit[31:0] load_insn(input int offset,base_register,destination,function3=3);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'(function3)<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] store_insn(input int offset,source,base_register,function3=3);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
           (32'(function3)<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  task automatic put_instruction(input logic[63:0] address,input logic[31:0] instruction);
    image.write(address,64'(instruction),4);
  endtask
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] cursor);
    put_instruction(cursor,instruction);cursor+=4;
  endtask
  task automatic make_program();
    logic[63:0] cursor;
    image=new();image.write(DATA,7,8);image.write(TRIGGER_ADDRESS,7,8);
    image.write(READ_A,64'h1234_5678_9abc_def0,8);image.write(READ_B,64'h0fed_cba9_8765_4321,8);
    image.write(OUTPUT_DATA,0,8);image.write(FINAL_OUT,0,8);
    image.write(TEMP,64'h1111_2222_3333_4444,8);image.write(TEMP+32,0,8);
    cursor=BASE;
    emit(32'h00004517,cursor);
    emit(ref_i(64,10,0,11),cursor);emit(ref_i(3,0,0,7),cursor);
    emit(ref_i(768,10,0,20),cursor);emit(ref_i(1024,10,0,21),cursor);
    emit(ref_i(512,10,0,22),cursor);emit(ref_i(832,10,0,23),cursor);
    emit(ref_i(1536,10,0,24),cursor);emit(ref_i(85,0,0,25),cursor);
    emit(ref_i(128,0,0,26),cursor);emit(ref_i(102,0,0,27),cursor);
    repeat(3)emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(ref_i(CHANGE?9:7,0,0,12),cursor);emit(store_insn(0,12,10),cursor);
    emit(32'h0ff0000f,cursor);
    emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(ref_jump(int'(TRIGGER_PC-cursor),0),cursor);
    cursor=LOAD_PC;
    emit(load_insn(0,10,5),cursor);emit(ref_r(0,7,5,0,6),cursor);
    emit(store_insn(0,6,11),cursor);emit(32'h00008067,cursor);
    cursor=TRIGGER_PC;
    emit(load_insn(0,22,5),cursor);
    emit(ref_r(0,7,5,0,6),cursor);emit(ref_r(0,7,6,4,8),cursor);
    emit(ref_i(-9,8,0,9),cursor);emit(ref_r(0,20,9,0,9),cursor);
    emit(load_insn(0,9,15),cursor);emit(ref_branch(8,8,0),cursor);
    emit(load_insn(0,20,16),cursor);emit(load_insn(0,23,17),cursor);
    emit(ref_r(0,17,16,0,18),cursor);
    emit(store_insn(0,25,21,0),cursor);emit(load_insn(0,21,19),cursor);
    emit(store_insn(0,25,21),cursor);emit(load_insn(0,21,19),cursor);
    emit(store_insn(3,26,21,0),cursor);
    emit(load_insn(3,21,18,0),cursor);emit(load_insn(3,21,27,4),cursor);
    emit(store_insn(1,5,21,0),cursor);emit(load_insn(0,21,28,5),cursor);
    emit(store_insn(32,25,21),cursor);emit(load_insn(0,21,29),cursor);
    emit(ref_r(0,27,19,0,30),cursor);emit(ref_branch(8,30,0),cursor);
    emit(ref_jump(8,0),cursor);emit(ref_i(1,0,0,31),cursor);
    emit(store_insn(0,30,24),cursor);
    finish_pc=cursor;emit(32'h00100073,cursor);
  endtask

  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!epoch_live&&!runahead_debug.active&&!runahead_debug.entry,
      "CPU15_TRIGGER_STORE_VISIBILITY","a physical architectural write escaped during runahead");
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&
      expected.mem_mask==observed.wstrb,"CPU15_TRIGGER_STORE_AUTHORIZATION","write address/mask is not the next independent architectural store");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[8*b+:8]==observed.wdata[8*b+:8],
      "CPU15_TRIGGER_STORE_AUTHORIZATION","physical store bytes differ from independent architectural operands");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_TRIGGER_STORE_OWNER","physical store owner reused");
    authorized_stores[int'(observed.id)]=1;
  endtask

  task automatic verify_live_set();
    int count,found;
    count=0;
    for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
      count++;
      check(owners.exists(live[e].token)&&!owners[live[e].token].killed&&!owners[live[e].token].retired,
        "CPU15_TRIGGER_LIVE_OWNER","live owner was never allocated or was discarded");
      if(live[e].head)check(pending_owners.size()>0&&live[e].token==pending_owners[0],
        "CPU15_TRIGGER_HEAD_OWNER","head differs from independent accepted allocation queue");
    end
    check(count==pending_owners.size(),"CPU15_TRIGGER_LIVE_POPULATION","actual ROB and independent queue populations differ");
    foreach(pending_owners[n])begin
      found=0;for(int e=0;e<ENTRIES;e++)if(live[e].valid&&live[e].token==pending_owners[n])found++;
      check(found==1,"CPU15_TRIGGER_LIVE_OWNER","allocated surviving owner missing or duplicated");
    end
  endtask

  task automatic check_pseudo(input pseudo_event_t observed);
    shadow_event_t expected;
    bit[31:0] instruction;
    bit[63:0] fetched;
    instruction=32'(image.read(shadow.pc,4));
    check(epoch_live&&checkpoint_seen&&ack_seen&&observed.context_owner===280'(epoch_owner),
      "CPU15_TRIGGER_PSEUDO_OWNER","pseudo-retirement lacks its accepted acknowledged checkpoint owner");
    check(fetched_words.exists(observed.fetch_sequence),"CPU15_TRIGGER_FETCH_ORIGIN","pseudo instruction has no matching real instruction-memory response");
    fetched=fetched_words[observed.fetch_sequence].rdata;
    check((observed.pc[2]?fetched[63:32]:fetched[31:0])==instruction&&observed.insn==instruction&&observed.pc==shadow.pc,
      "CPU15_TRIGGER_FETCH_ORIGIN","executed instruction differs from independently initialized program and real returned word");
    fetched_words.delete(observed.fetch_sequence);
    expected=shadow.step(instruction);
    check(expected.supported&&observed.kind==expected.kind&&observed.next_pc==expected.next_pc,
      "CPU15_TRIGGER_PSEUDO_CONTROL","pseudo control flow differs from independent RV64 decode");
    check(observed.source0_used==expected.source0_used&&observed.source1_used==expected.source1_used&&
      observed.source0_poison==expected.source0_poison&&observed.source1_poison==expected.source1_poison&&
      observed.poison==expected.poison,"CPU15_TRIGGER_POISON","an unavailable ancestor was lost or incorrectly added");
    if(expected.source0_used&&!expected.source0_poison)check(observed.source0_value==expected.a,
      "CPU15_TRIGGER_OPERAND_VALUE","known first operand differs from independent checkpoint/consumer history");
    if(expected.source1_used&&!expected.source1_poison)check(observed.source1_value==expected.b,
      "CPU15_TRIGGER_OPERAND_VALUE","known second operand differs from independent checkpoint/consumer history");
    check(observed.rd_write==expected.rd_write,"CPU15_TRIGGER_PSEUDO_RESULT","destination-write intent differs from independent decode");
    if(expected.rd_write)check(observed.rd==expected.rd&&observed.value==expected.value,
      "CPU15_TRIGGER_PSEUDO_RESULT","pseudo destination value differs from independent arithmetic/byte model");
    check(observed.branch_taken==expected.branch_taken&&observed.branch_suppressed==expected.branch_suppressed,
      "CPU15_TRIGGER_BRANCH_POISON","branch decision did not respect independent operand availability");
    if(expected.kind==RA_LOAD||expected.kind==RA_STORE)begin
      check(observed.address==expected.address&&observed.address_poison==expected.address_poison&&observed.mask==expected.mask,
        "CPU15_TRIGGER_ADDRESS_POISON","memory address/validity/byte mask differs from independent address arithmetic");
      check(observed.forward_mask==expected.forward_mask&&observed.poison_mask==expected.poison_mask&&observed.miss_mask==expected.miss_mask,
        "CPU15_TRIGGER_TEMP_BYTES","known/poisoned/missing temporary bytes differ from independent byte history");
    end
    if(expected.kind==RA_STORE)begin
      check(observed.store_data==expected.store_data&&observed.data_poison==expected.data_poison&&
        observed.temporary_store==expected.temporary_store&&observed.temporary_reject==expected.temporary_reject&&
        observed.temporary_eviction==expected.temporary_eviction,
        "CPU15_TRIGGER_TEMP_BYTES","temporary write, invalidity or eviction differs from independent byte history");
    end
    check(observed.prefetched==expected.prefetched,"CPU15_TRIGGER_PREFETCH_PERMISSION","prefetch classification differs from independent poison/temporary-history permission");
    if(expected.prefetched)check(prefetches_by_pc.exists(expected.pc)&&prefetches_by_pc[expected.pc]==1,
      "CPU15_TRIGGER_PREFETCH_ORIGIN","prefetched pseudo load has no unique real accepted read");
    else check(!prefetches_by_pc.exists(expected.pc),"CPU15_TRIGGER_PREFETCH_PERMISSION","ineligible pseudo memory instruction emitted a read");
    if(expected.kind==RA_ALU&&expected.poison)begin
      if(expected.depth==1)coverage.note_mechanism(3);
      else if(expected.depth==2)coverage.note_mechanism(4);
      else coverage.note_mechanism(5);
    end
    if(expected.branch_suppressed)coverage.note_mechanism(6);
    if(expected.kind==RA_LOAD&&expected.address_poison)coverage.note_mechanism(7);
    if(expected.prefetched&&expected.address==READ_A)coverage.note_mechanism(8);
    if(expected.prefetched&&expected.address==READ_B)coverage.note_mechanism(9);
    if(expected.kind==RA_LOAD&&expected.forward_mask!=0&&expected.miss_mask!=0)coverage.note_mechanism(10);
    if(expected.kind==RA_LOAD&&expected.forward_mask==8'hff&&!expected.poison)coverage.note_mechanism(11);
    if(expected.kind==RA_LOAD&&expected.insn[14:12]==0&&expected.value==64'hffff_ffff_ffff_ff80)coverage.note_mechanism(12);
    if(expected.kind==RA_LOAD&&expected.insn[14:12]==4&&expected.value==128)coverage.note_mechanism(13);
    if(expected.kind==RA_STORE&&expected.data_poison&&expected.address==TEMP+1)coverage.note_mechanism(14);
    if(expected.temporary_eviction)coverage.note_mechanism(15);
    if(expected.kind==RA_LOAD&&shadow.eviction_seen&&expected.address==TEMP&&expected.miss_mask==8'hff&&expected.poison&&!expected.prefetched)
      coverage.note_mechanism(16);
    if(expected.kind==RA_BRANCH&&!expected.branch_suppressed)coverage.note_mechanism(17);
    if(expected.kind==RA_JUMP)coverage.note_mechanism(18);
    pseudos++;case_pseudos++;
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    allocation_t allocation_sample[WIDTH];
    logic recovery_sample,inclusive_sample,entry_sample,restore_sample,barrier_sample;
    logic[63:0] cutoff_sample;
    longint unsigned token;
    owner_key_t key;
    int active_exploration,active_normal,active_fetch;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<40000,"CPU15_TRIGGER_TIMEOUT","core did not complete the independently defined program");
    verify_live_set();
    for(int n=0;n<WIDTH;n++)allocation_sample[n]=allocated[n];
    recovery_sample=recover_valid;inclusive_sample=recover_inclusive;cutoff_sample=recover_token;
    entry_sample=runahead_debug.entry;restore_sample=runahead_debug.restore;
    barrier_sample=runahead_debug.active||entry_sample;
    if(trace_enabled)begin
      if(runahead_debug.entry||runahead_debug.capture||runahead_debug.acknowledged||runahead_debug.restore||runahead_debug.trigger_return)
        $display("CPU15_TRIGGER_TRACE case=%0d cycle=%0d state=%0d entry=%0d capture=%0d ack=%0d trigger=%0d restore=%0d pc=%h",
          case_id,case_cycles,runahead_debug.state,runahead_debug.entry,runahead_debug.capture,runahead_debug.acknowledged,
          runahead_debug.trigger_return,runahead_debug.restore,runahead_debug.pc);
      if(runahead_pseudo.valid)$display("CPU15_TRIGGER_TRACE case=%0d cycle=%0d pseudo_pc=%h insn=%h rd=%0d value=%h poison=%0d prefetch=%0d",
        case_id,case_cycles,runahead_pseudo.pc,runahead_pseudo.insn,runahead_pseudo.rd,runahead_pseudo.value,runahead_pseudo.poison,runahead_pseudo.prefetched);
      if(req_valid&&req_ready)$display("CPU15_TRIGGER_TRACE case=%0d cycle=%0d request=%0d insn=%0d kind=%0d addr=%h",
        case_id,case_cycles,request.id,request.instruction,request.kind,request.addr);
      if(rsp_valid&&rsp_ready)$display("CPU15_TRIGGER_TRACE case=%0d cycle=%0d response=%0d value=%h",case_id,case_cycles,response.id,response.rdata);
    end
    if(runahead_debug.entry)begin
      check(runahead_enable&&!epoch_live&&trigger_physical_seen&&!trigger_seen&&pending_owners.size()>0,
        "CPU15_TRIGGER_ENTRY_OWNER","entry lacks an unresolved actual physical head miss");
      epoch_owner=value_prediction_owner_t'(runahead_debug.owner);trigger_token=epoch_owner.token;
      check(trigger_token==pending_owners[0]&&owners.exists(trigger_token)&&owners[trigger_token].uop.pc==TRIGGER_PC&&
        epoch_owner.epoch==0&&epoch_owner.hart==0&&epoch_owner.domain=={2'b00,((model.state.privilege==PRIV_M&&model.state.mstatus[17])?model.state.mstatus[12:11]:model.state.privilege),12'b0}&&epoch_owner.generation==trigger_token&&
        epoch_owner.physical==owners[trigger_token].physical&&runahead_debug.pc==TRIGGER_PC&&runahead_debug.address==TRIGGER_ADDRESS,
        "CPU15_TRIGGER_ENTRY_OWNER","runahead full owner/PC/address differs from independently allocated oldest load");
      check(!prediction_debug.active&&!runahead_debug.prediction_busy,
        "CPU15_TRIGGER_ENTRY_POLICY","entry overlapped an unresolved value prediction");
      epoch_live=1;entry_cycle=case_cycles;saved_instret=csrs.minstret;entries++;case_entries++;
      coverage.note_mechanism(0);
    end
    if(runahead_debug.capture)begin
      check(epoch_live&&!checkpoint_seen,"CPU15_TRIGGER_CHECKPOINT","checkpoint captured without a unique accepted epoch");
      for(int r=0;r<32;r++)begin
        check(checkpoint_image[r*64+:64]==model.x[r],"CPU15_TRIGGER_CHECKPOINT","saved integer image differs from independent retired state");
        check(checkpoint_image[2048+r*64+:64]==model.f[r],"CPU15_TRIGGER_CHECKPOINT","saved FP image differs from independent retired state");
      end
      saved_image=checkpoint_image;checkpoint_seen=1;captures++;
      shadow=new();shadow.reset(model.x,TRIGGER_PC+4,5);coverage.note_mechanism(1);
    end
    if(runahead_debug.acknowledged)begin
      check(epoch_live&&checkpoint_seen&&!ack_seen,"CPU15_TRIGGER_CHECKPOINT_ACK","exploration acknowledged before a real unique checkpoint capture");
      ack_seen=1;acknowledgements++;coverage.note_mechanism(2);
    end
    if(runahead_debug.trigger_return)begin
      check(epoch_live&&!trigger_seen,"CPU15_TRIGGER_TRIGGER_OWNER","trigger notification lacks the unresolved checkpoint cohort");
      trigger_seen=1;
      if(case_id>=8)begin
        check(matrix_state!=4&&matrix_physical_cycle!=0&&matrix_notification_cycle==0&&
          int'(runahead_debug.state)==matrix_state&&case_cycles==matrix_physical_cycle+1,
          "CPU15_TRIGGER_NOTIFICATION_STATE","trigger notification did not retain its declared state and physical-return ordering");
        matrix_notification_cycle=case_cycles;matrix_notification_state=runahead_debug.state;
        coverage.note_transport(13+matrix_state);
      end
    end
    if(runahead_debug.state==3&&drain_cycle==0)drain_cycle=case_cycles;
    if(epoch_live)begin
      check(csrs.minstret==saved_instret,"CPU15_TRIGGER_PSEUDO_RETIREMENT","architectural instruction count advanced during exploration/recovery");
      if(runahead_debug.state==3&&provider_outstanding!=0&&case_cycles>drain_cycle)
        coverage.note_transport(5);
    end
    if(runahead_debug.restore)begin
      check(epoch_live&&checkpoint_seen&&ack_seen&&restore_image===saved_image&&runahead_debug.owner===280'(epoch_owner),
        "CPU15_TRIGGER_RESTORE_IMAGE","restoration changed the accepted architectural checkpoint or complete owner");
      foreach(transport_owners[k])if(transport_owners[k].class_id!=0)
        check(transport_owners[k].returned,"CPU15_TRIGGER_RESTORE_DRAIN","restoration abandoned an accepted exploration memory obligation");
      restore_seen=1;restore_cycle=case_cycles;restores++;case_restores++;coverage.note_mechanism(19);coverage.note_mechanism(20);
      if(case_id==4)begin
        check(trigger_seen&&case_pseudos==0,"CPU15_TRIGGER_ENTRY_RETURN","trigger return during entry still allowed exploratory execution");
        coverage.note_transport(7);
      end
    end
    if(runahead_admit.valid)begin
      transport_record_t record;
      key=owner_key_t'(runahead_admit.owner);
      check(!transport_owners.exists(key),"CPU15_TRIGGER_ADAPTER_OWNER","complete accepted memory owner reused");
      record='0;record.class_id=runahead_admit.class_id;record.request=runahead_admit.request;
      record.admitted_after_probe=peer_snoop_seen;
      transport_owners[key]=record;
      if(runahead_admit.class_id!=0)begin
        cpu15_runahead_shadow preview;
        shadow_event_t expected;
        check(epoch_live&&checkpoint_seen&&ack_seen&&runahead_admit.owner.parent===epoch_owner&&
          runahead_admit.request.kind==MEM_READ&&runahead_admit.request.wstrb==0,
          "CPU15_TRIGGER_ADAPTER_OWNER","exploration request is not a read belonging to the acknowledged epoch");
        if(runahead_admit.class_id==1)begin
          check(runahead_admit.request.instruction&&runahead_admit.request.addr==(shadow.pc&~64'd7),
            "CPU15_TRIGGER_FETCH_ORIGIN","actual exploratory fetch address differs from independent control flow");
          fetch_admissions++;case_fetches++;
          if(trigger_response_cycle==0)coverage.note_transport(0);
        end else begin
          check(runahead_admit.class_id==2&&!runahead_admit.request.instruction,
            "CPU15_TRIGGER_ADAPTER_CLASS","exploration data owner has an invalid traffic class");
          preview=new shadow;expected=preview.step(32'(image.read(shadow.pc,4)));
          check(expected.supported&&expected.kind==RA_LOAD&&expected.prefetched&&
            runahead_admit.request.addr==(expected.address&~64'd7),
            "CPU15_TRIGGER_PREFETCH_PERMISSION","read issued from poisoned address, temporary overlap or evicted history");
          check(!prefetches_by_pc.exists(expected.pc),"CPU15_TRIGGER_PREFETCH_ORIGIN","one exploratory instruction emitted duplicate reads");
          prefetches_by_pc[expected.pc]=1;prefetch_admissions++;case_prefetches++;
          if(trigger_response_cycle==0)coverage.note_transport(1);
        end
      end
    end
    if(runahead_send.valid)begin
      mem_req_t expected_request,physical_request;
      key=owner_key_t'(runahead_send.owner);
      check(transport_owners.exists(key)&&!transport_owners[key].sent&&
        runahead_send.class_id==transport_owners[key].class_id,
        "CPU15_TRIGGER_ADAPTER_SEND","physical send has no unique accepted full owner/class");
      expected_request=transport_owners[key].request;expected_request.id=0;
      physical_request=request;physical_request.id=0;
      check(req_valid&&req_ready&&physical_request===expected_request,
        "CPU15_TRIGGER_ADAPTER_SEND","accepted owner did not become the same actual external request");
      transport_owners[key].sent=1;transport_owners[key].physical_id=request.id;
    end
    if(runahead_response.valid)begin
      key=owner_key_t'(runahead_response.owner);
      check(transport_owners.exists(key)&&transport_owners[key].sent&&!transport_owners[key].returned&&
        transport_owners[key].class_id==runahead_response.class_id,
        "CPU15_TRIGGER_ADAPTER_RESPONSE","returned response changed or duplicated its complete accepted owner/class");
      check(rsp_valid&&rsp_ready&&response.id==transport_owners[key].physical_id&&
        response.rdata==runahead_response.response.rdata&&response.error==runahead_response.response.error,
        "CPU15_TRIGGER_ADAPTER_RESPONSE","local response is not the genuine returned physical payload/owner");
      transport_owners[key].returned=1;
      if(runahead_response.class_id!=0)begin
        check(runahead_response.owner.parent===epoch_owner&&!response.error,
          "CPU15_TRIGGER_ADAPTER_RESPONSE","exploration response escaped its parent epoch or faulted unexpectedly");
        exploration_responses++;
        if(runahead_response.class_id==1)begin
          check(!fetched_words.exists(runahead_response.owner.serial),"CPU15_TRIGGER_FETCH_ORIGIN","instruction response sequence reused");
          fetched_words[runahead_response.owner.serial]=runahead_response.response;
        end
        if(runahead_response.class_id==2)begin
          if(peer_snoop_seen&&!transport_owners[key].admitted_after_probe)begin
            check(!runahead_debug.fill_accepted&&runahead_debug.fill_rejected,
              "CPU15_TRIGGER_STALE_FILL","response captured before an actual coherent write installed an obsolete cache version");
            stale_fills++;case_stale_fills++;coverage.note_mechanism(23);
          end else if(runahead_debug.fill_accepted)begin valid_fills++;coverage.note_mechanism(22);end
        end
        if(trigger_response_cycle==0&&trigger_physical_seen)coverage.note_transport(3);
      end
    end
    active_exploration=0;active_normal=0;active_fetch=0;
    foreach(transport_owners[k])if(!transport_owners[k].returned)begin
      case(transport_owners[k].class_id)
        0:active_normal++;
        1:active_fetch++;
        2:active_exploration++;
        default:check(0,"CPU15_TRIGGER_RESERVED_CAPACITY","unrecognized live physical traffic class");
      endcase
    end
    check(active_exploration<=2&&active_normal<=1&&active_fetch<=1,
      "CPU15_TRIGGER_RESERVED_CAPACITY","accepted physical owners exceeded their actual class reservations");
    if(active_exploration>int'(max_exploration))max_exploration=64'(active_exploration);
    if(active_exploration==2)coverage.note_transport(2);
    if(runahead_pseudo.valid)check_pseudo(runahead_pseudo);

    if(memory_result.valid&&memory_result_ready)begin
      check(owners.exists(memory_result.token)&&!owners[memory_result.token].killed&&!owners[memory_result.token].retired,
        "CPU15_TRIGGER_KILLED_COMPLETION","a drained physical response completed a discarded or retired architectural load owner");
    end

    if(older_store_stall)begin
      stall_cycles++;
      check(store_was_held&&owners.exists(held_store_token)&&!owners[held_store_token].retired&&
        pending_owners.size()!=0&&pending_owners[0]==held_store_token&&
        !prediction_debug.admitted&&!prediction_debug.active,
        "CPU15_OLDER_STORE_HEAD","a real held store is not the live head, or speculation escaped the older store");
      head_samples++;
      foreach(live[i])if(live[i].valid&&live[i].token>held_store_token&&live[i].uop.pc==LOAD_PC)
        blocked_load_samples++;
    end
    if(store_was_held&&!store_held&&rsp_valid&&rsp_ready&&response.id==held_store_id&&store_response_cycle==0)begin
      check(!response.error&&stall_cycles>=16,"CPU15_OLDER_STORE_RETURN","the real older store was not held then successfully returned");
      store_response_cycle=case_cycles;
    end
    if(prediction_debug.admitted)begin
      check(store_committed_here&&fence_retire_cycle>store_retire_cycle&&fence_retire_cycle<case_cycles,
        "CPU15_OLDER_FENCE_ORDER","trained younger load was admitted before the older real store and FENCE retired");
      prediction_admit_cycle=case_cycles;
      check(value_prediction_enable&&!prediction_seen&&pending_owners.size()>0&&
        prediction_debug.owner.token==pending_owners[0]&&owners[prediction_debug.owner.token].uop.pc==LOAD_PC&&
        prediction_debug.predicted_value==7,"CPU15_TRIGGER_PREDICTION_OWNER","trained prediction is not the intended independently oldest victim");
      prediction_seen=1;prediction_token=prediction_debug.owner.token;predictions++;coverage.note_prediction(0);
    end
    for(int p=0;p<FU_COUNT;p++)if(issues[p].valid&&issue_ready[p]&&prediction_seen&&
      issues[p].uop.pc==LOAD_PC+4&&issues[p].source_token[0]==prediction_token&&!held_prediction_done)begin
      check(issues[p].operand[0]==7&&issues[p].operand[1]==3,"CPU15_TRIGGER_PREDICTED_CONSUMER","early actual ALU operands differ from predicted7 and committed3");
      prediction_early=1;early_consumers++;coverage.note_prediction(1);
    end
    if(prediction_debug.replay_accepted)begin
      check(prediction_seen&&prediction_early&&recovery_sample&&inclusive_sample&&cutoff_sample==prediction_token&&
        recover_pc==LOAD_PC&&prediction_debug.replay_reason==1,"CPU15_TRIGGER_PREDICTION_REPLAY","changed-value recovery did not follow accepted speculative execution");
      prediction_replayed=1;prediction_replays++;coverage.note_prediction(2);
    end
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)begin
        authorize_store(request);physical_writes++;case_stores++;
        if(request.addr==DATA&&!store_was_held)begin
          check(pending_owners.size()>0,"CPU15_OLDER_STORE_OWNER","selected real source-store lacks its oldest architectural owner");
          store_held=1;store_was_held=1;held_store_id=request.id;
          held_store_token=pending_owners[0];held_started=case_cycles;
        end
      end
      else begin
        check(request.kind==MEM_READ,"CPU15_TRIGGER_PHYSICAL_KIND","unexpected bus operation in integer test program");physical_reads++;case_physical_reads++;
        if(!request.instruction&&request.addr==DATA&&source_updated&&!held_prediction_seen)begin
          held_prediction_seen=1;prediction_hold_start=case_cycles;
        end
        if(!request.instruction&&request.addr==TRIGGER_ADDRESS&&!trigger_physical_seen)begin
          trigger_physical_seen=1;trigger_physical_id=request.id;trigger_request_cycle=case_cycles;trigger_release_cycle=case_cycles+2000;
        end
      end
    end
    if(req_valid&&!req_ready)coverage.note_transport(4);
    if(peer_valid&&peer_ready)peer_sent=1;
    if(peer_rsp_valid)begin
      check(peer_sent&&!peer_response.error,"CPU15_TRIGGER_COHERENT_PEER","coherent peer response lacked its accepted write");peer_returned=1;
    end
    if(rsp_valid&&rsp_ready&&trigger_physical_seen&&response.id==trigger_physical_id)begin
      trigger_response_cycle=case_cycles;
      if(case_id>=8)begin
        check(matrix_physical_cycle==0&&int'(runahead_debug.state)==matrix_state&&
          response.rdata==7&&!response.error&&matrix_wait_start!=0,
          "CPU15_TRIGGER_PHYSICAL_STATE","genuine trigger return did not occur on the declared controller state");
        matrix_physical_cycle=case_cycles;matrix_physical_state=runahead_debug.state;
        coverage.note_transport(9+matrix_state);
      end
      if(restore_seen)begin
        trigger_response_after_restore=1;late_triggers++;coverage.note_transport(6);
        if(restore_sample)begin sameedge_trigger=1;sameedge_triggers++;coverage.note_transport(9);end
      end
    end

    #1;
    if(barrier_sample)for(int n=0;n<WIDTH;n++)check(!retired[n].valid,
      "CPU15_TRIGGER_PSEUDO_RETIREMENT","architectural retirement escaped the runahead entry/recovery barrier");
    for(int n=0;n<WIDTH;n++)if(retired[n].valid)begin
      string error_text;
      token=retired_token[n];
      check(pending_owners.size()>0&&token==pending_owners[0]&&owners.exists(token)&&!owners[token].killed,
        "CPU15_TRIGGER_RETIRE_OWNER","architectural retirement chose a canceled or nonoldest owner");
      if(n>0)check(retired[n-1].valid,"CPU15_TRIGGER_RETIRE_PREFIX","gap in architectural retirement prefix");
      error_text=model.check(retired[n]);check(error_text=="","CPU15_TRIGGER_ARCHITECTURE",error_text);
      if(store_was_held&&token==held_store_token)begin
        check(store_response_cycle!=0&&store_response_cycle<=case_cycles&&retired[n].mem_write,
          "CPU15_OLDER_STORE_RETIRE","older store retired before the genuine held response");
        store_retire_cycle=case_cycles;store_committed_here=1;
      end
      if(retired[n].insn==32'h0ff0000f)begin
        check(store_committed_here&&case_cycles>store_retire_cycle,
          "CPU15_OLDER_FENCE_RETIRE","real FENCE retired before its older store");
        fence_retire_cycle=case_cycles;
      end
      if(case_id==0)baseline_trace.push_back(retired[n]);
      else begin
        check(trace_index<baseline_trace.size()&&retired[n]===baseline_trace[trace_index],
          "CPU15_TRIGGER_ABLATION_TRACE","mechanism variant differs from baseline architectural execution");
        trace_comparisons++;
      end
      if(trace_enabled)$display("CPU15_TRIGGER_TRACE case=%0d cycle=%0d retire=%0d pc=%h rd=%0d value=%h trap=%0d",
        case_id,case_cycles,token,retired[n].pc,retired[n].rd,retired[n].rd_data,retired[n].trap);
      trace_index++;architectural_records++;case_records++;owners[token].retired=1;void'(pending_owners.pop_front());
      if(retired[n].pc==TRIGGER_PC&&runahead_enable)begin
        check(restore_seen&&token!=trigger_token&&owners[trigger_token].killed&&retired[n].rd_data==7,
          "CPU15_TRIGGER_ARCHITECTURAL_RETRY","trigger did not restart as a fresh real load after checkpoint restoration");
        coverage.note_mechanism(21);
      end
      if(retired[n].pc==LOAD_PC&&prediction_replayed&&token!=prediction_token&&retired[n].rd_data==9)begin
        prediction_retry=1;coverage.note_prediction(3);
      end
      if(retired[n].trap)begin
        check(retired[n].pc==finish_pc&&retired[n].cause==3,"CPU15_TRIGGER_FINAL_TRAP","unexpected architectural trap");done=1;
      end
    end
    if(recovery_sample)begin
      for(int n=pending_owners.size();n>0;n--)begin
        token=pending_owners[n-1];
        if(token>cutoff_sample||(inclusive_sample&&token==cutoff_sample))begin
          owners[token].killed=1;pending_owners.delete(n-1);
        end
      end
    end
    if(entry_sample)begin
      check(recovery_sample&&inclusive_sample&&owners[trigger_token].killed,
        "CPU15_TRIGGER_ENTRY_RECOVERY","entry did not inclusively discard the actual trigger and speculative consumers");
    end
    if(restore_sample)begin
      check(architectural_image===saved_image,"CPU15_TRIGGER_RESTORE_IMAGE","actual backend committed registers did not restore the captured image");
      epoch_live=0;
    end
    for(int n=0;n<WIDTH;n++)if(allocation_sample[n].valid)begin
      owner_record_t owner;
      token=allocation_sample[n].token;
      check(!barrier_sample&&!recovery_sample&&!owners.exists(token),
        "CPU15_TRIGGER_ALLOCATION_OWNER","allocation reused an owner or escaped the recovery barrier");
      owner='0;owner.uop=allocation_sample[n].uop;owner.physical=allocation_sample[n].physical_destination;
      owners[token]=owner;pending_owners.push_back(token);
    end
  end

  always @(negedge clk)if(rst_n&&active)begin
    if(store_held&&older_store_stall&&stall_cycles>=32)store_held=0;
    if(memory.fabric.ev.valid&&!memory.fabric.ev.response.error&&memory.fabric.ev.request.kind==MEM_WRITE)begin
      if(memory.fabric.ev.master==0)begin
        check(authorized_stores.exists(int'(memory.fabric.ev.request.id)),
          "CPU15_TRIGGER_COHERENT_STORE","coherent write lacks an independently authorized architectural store");
        check(!epoch_live&&!runahead_debug.active,"CPU15_TRIGGER_STORE_VISIBILITY","core memory changed during exploration");
        authorized_stores.delete(int'(memory.fabric.ev.request.id));coherent_stores++;
        if(memory.fabric.ev.request.addr==DATA)begin
          check(memory.fabric.ev.new_word==(CHANGE?9:7),"CPU15_TRIGGER_SOURCE_UPDATE","wrong source store value");source_updated=1;
        end
      end else begin
        check(case_id==6&&memory.fabric.ev.master==1&&memory.fabric.ev.request.addr==READ_A&&
          memory.fabric.ev.new_word==64'h1234_5678_9abc_def0&&epoch_live&&case_prefetches==2&&prefetch_buffered,
          "CPU15_TRIGGER_COHERENT_PEER","stale-fill stimulus lacks real coherent write after buffered exploratory reads");
        peer_snoop_seen=1;peer_events++;coverage.note_transport(8);
      end
    end
    if(source_updated&&!held_prediction_done)begin
      held_address=DATA;hold_trigger=1;
      if(held_prediction_seen&&case_cycles-prediction_hold_start>=64)begin
        if(value_prediction_enable)check(prediction_seen&&prediction_early,
          "CPU15_TRIGGER_PREDICTED_EARLY","held real data response did not overlap actual predicted consumer execution");
        held_prediction_done=1;held_address=TRIGGER_ADDRESS;
      end
    end else if(held_prediction_done)begin
      held_address=TRIGGER_ADDRESS;hold_trigger=1;
      // The four ablations receive the identical provider hold policy. Separate
      // event-directed cases qualify entry/explore/restore coincidences.
      if(case_id<4&&trigger_physical_seen&&case_cycles>=trigger_release_cycle)hold_trigger=0;
      if(case_id==4&&case_entries!=0&&case_cycles>entry_cycle)hold_trigger=0;
      if(case_id==5&&restore_seen&&case_cycles>=restore_cycle+4)hold_trigger=0;
      if(case_id==7&&restore_seen)hold_trigger=0;
      if(case_id==6&&case_pseudos>=23&&peer_returned)hold_trigger=0;
      if(trigger_physical_seen&&case_cycles>=trigger_release_cycle+2000)hold_trigger=0;
    end
    hold_prefetch=runahead_enable&&!restore_seen&&(drain_cycle==0||case_cycles<drain_cycle+8||(case_id==6&&!peer_returned));
    if(case_id>=8)begin
      // Keep two genuine exploration responses live while targeting DRAIN.
      // Both finite delay profiles use the same program and architectural oracle.
      hold_prefetch=runahead_enable&&!restore_seen&&
        (drain_cycle==0||case_cycles<drain_cycle+64'(matrix_mode==1?24:12));
      if(matrix_wait_start==0&&trigger_buffered)begin
        if((matrix_state==1&&runahead_debug.state==1)||
           (matrix_state==2&&runahead_debug.state==2&&case_pseudos>=9&&prefetch_buffered)||
           (matrix_state==3&&runahead_debug.state==3&&prefetch_buffered)||
           (matrix_state==4&&runahead_debug.state==3))matrix_wait_start=case_cycles;
      end
      if(matrix_state!=4&&matrix_wait_start!=0&&int'(runahead_debug.state)==matrix_state&&
        case_cycles>=matrix_wait_start+64'(matrix_mode==1?8:0))matrix_offer=1;
      if(matrix_physical_cycle!=0)begin hold_trigger=0;matrix_offer=0;end
    end
    if(trigger_physical_seen&&case_cycles>=trigger_release_cycle+2000)hold_prefetch=0;
    if(peer_sent)peer_valid=0;
    if(case_id==6&&case_prefetches==2&&prefetch_buffered&&!peer_sent&&!peer_valid)begin
      peer_request='0;peer_request.kind=MEM_WRITE;peer_request.addr=READ_A;
      peer_request.wdata=64'h1234_5678_9abc_def0;peer_request.wstrb=8'hff;peer_request.size=3;peer_request.id=16'hf001;peer_valid=1;
    end
    commit_ready=1;
  end

  task automatic run_case(input int which);
    @(negedge clk);active=0;rst_n=0;case_id=which;commit_ready=0;
    value_prediction_enable=which==1||which==3;runahead_enable=which>=2;
    done=0;time_value=0;trace_index=0;owners.delete();pending_owners.delete();transport_owners.delete();
    fetched_words.delete();authorized_stores.delete();prefetches_by_pc.delete();
    epoch_owner='0;epoch_live=0;checkpoint_seen=0;ack_seen=0;trigger_seen=0;restore_seen=0;source_updated=0;
    prediction_seen=0;prediction_early=0;prediction_replayed=0;prediction_retry=0;trigger_physical_seen=0;
    held_prediction_seen=0;held_prediction_done=0;trigger_response_after_restore=0;
    peer_sent=0;peer_returned=0;peer_snoop_seen=0;sameedge_trigger=0;peer_valid=0;peer_request='0;case_stale_fills=0;
    saved_image=0;saved_instret=0;entry_cycle=0;drain_cycle=0;restore_cycle=0;prediction_hold_start=0;
    trigger_token=0;prediction_token=0;trigger_release_cycle=0;trigger_physical_id=0;trigger_request_cycle=0;trigger_response_cycle=0;
    store_held=0;store_was_held=0;store_committed_here=0;held_store_id=0;held_store_token=0;
    held_started=0;store_response_cycle=0;store_retire_cycle=0;fence_retire_cycle=0;prediction_admit_cycle=0;
    stall_cycles=0;head_samples=0;blocked_load_samples=0;
    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;
    matrix_physical_state=0;matrix_notification_state=0;
    case_cycles=0;case_records=0;case_pseudos=0;case_entries=0;case_restores=0;case_prefetches=0;case_fetches=0;case_stores=0;case_physical_reads=0;
    hold_trigger=0;hold_prefetch=0;held_address=DATA;provider_seed=32'(seed);
    make_program();
    repeat(5)@(posedge clk);
    @(negedge clk);#1;
    reference_image=new();
    foreach(image.bytes[a])begin
      reference_image.bytes[a]=image.bytes[a];memory.fabric.physical[a]=image.bytes[a];memory.fabric.architectural[a]=image.bytes[a];
    end
    model=new(reference_image,null);model.reset(BASE,0);
    memory.fabric.seed=32'(seed);memory.fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;
    wait(done);@(negedge clk);#1;
    check(case_records==61&&case_stores==11&&authorized_stores.num()==0,
      "CPU15_TRIGGER_ARCH_INVENTORY","fixed actual program's retirement or physical-store inventory differs");
    check(model.x[5]==7&&model.x[19]==85&&model.x[27]==128&&model.x[30]==213&&
      model.memory.read(FINAL_OUT,8)==213&&memory.fabric.model_word(FINAL_OUT)==213&&
      model.memory.read(OUTPUT_DATA,8)==(CHANGE?12:10)&&memory.fabric.model_word(OUTPUT_DATA)==(CHANGE?12:10),
      "CPU15_TRIGGER_FINAL_ARCHITECTURE","final architectural registers or actual coherent bytes differ from independent program");
    if(value_prediction_enable)check(prediction_seen&&prediction_early&&prediction_replayed==CHANGE&&prediction_retry==CHANGE,
      "CPU15_TRIGGER_PREDICTION_INVENTORY","prediction ablation omitted actual admission, early execution or precise retry");
    else check(!prediction_seen&&!prediction_early&&!prediction_replayed,
      "CPU15_TRIGGER_PREDICTION_DISABLED","disabled mechanism supplied a guessed value");
    if(runahead_enable)begin
      check(case_entries==1&&case_restores==1&&checkpoint_seen&&ack_seen&&restore_seen&&!epoch_live&&runahead_debug.state==0,
        "CPU15_TRIGGER_RUNAHEAD_INVENTORY","runahead did not capture, acknowledge, restore and re-execute exactly one epoch");
      if(which>=8)begin
        check(matrix_physical_cycle!=0&&int'(matrix_physical_state)==matrix_state,
          "CPU15_TRIGGER_MATRIX_RETURN","declared physical-return state was not actually observed");
        if(matrix_state==4)begin
          check(matrix_notification_cycle==0&&!trigger_seen&&sameedge_trigger,
            "CPU15_TRIGGER_RESTORE_NOTIFICATION","RESTORE-edge response created a later controller notification");
          coverage.note_transport(17);
        end else check(matrix_notification_cycle==matrix_physical_cycle+1&&trigger_seen&&
          int'(matrix_notification_state)==matrix_state,
          "CPU15_TRIGGER_MATRIX_NOTIFICATION","declared controller completion state was not observed");
        if(matrix_state==1)check(case_pseudos==0&&case_prefetches==0,
          "CPU15_TRIGGER_ENTRY_RETURN","return during checkpoint initialization permitted exploration");
        else check(case_pseudos>=9&&case_prefetches==2,
          "CPU15_TRIGGER_POPULATION","targeted state omitted independent exploration and real queued requests");
        if(matrix_mode==1)check(matrix_physical_cycle>=matrix_wait_start+8,
          "CPU15_TRIGGER_DELAY","delayed profile did not retain the genuine buffered response");
        $display("CPU15_TRIGGER_MATRIX case=%0d mode=%0d target=%0d physical_state=%0d notification_state=%0d physical_cycle=%0d notification_cycle=%0d wait_start=%0d pseudo=%0d prefetches=%0d",
          which,matrix_mode,matrix_state,matrix_physical_state,matrix_notification_state,matrix_physical_cycle,
          matrix_notification_cycle,matrix_wait_start,case_pseudos,case_prefetches);
      end else begin
      if(which==4)check(case_pseudos==0&&case_prefetches==0&&trigger_seen,
        "CPU15_TRIGGER_ENTRY_RETURN","entry-return scenario performed exploration or omitted its trigger return");
      else check(case_pseudos>=23&&case_prefetches==2&&case_fetches>=23&&provider_reordered!=0,
        "CPU15_TRIGGER_RUNAHEAD_INVENTORY","real exploratory instruction, independent-read or response-reordering population missing");
      if(which==2||which==3||which==5||which==7)check(trigger_response_after_restore&&!trigger_seen&&case_pseudos==24,
        "CPU15_TRIGGER_LATE_TRIGGER","budget restoration did not precede the delayed original physical trigger");
      else check(trigger_seen,"CPU15_TRIGGER_TRIGGER_RETURN","trigger notification did not terminate the live epoch");
      if(which==6)check(peer_sent&&peer_returned&&peer_snoop_seen&&case_stale_fills>=1,
        "CPU15_TRIGGER_STALE_FILL","coherent stale-fill scenario lacked an actual peer exchange and rejected obsolete response");
      if(which==7)check(sameedge_trigger,"CPU15_TRIGGER_RESTORE_TRIGGER","original physical trigger response did not coincide with accepted restoration");
      end
    end else check(case_entries==0&&case_pseudos==0&&case_prefetches==0&&case_restores==0,
      "CPU15_TRIGGER_RUNAHEAD_DISABLED","disabled runahead performed exploratory work");
    check(runahead_debug.entry_count==case_entries&&runahead_debug.restore_count==case_restores,
      "CPU15_TRIGGER_EVENT_COUNTS","public entry/restore counters differ from independently accepted handshakes");
    check(store_was_held&&store_committed_here&&stall_cycles==32&&head_samples==stall_cycles&&
      held_started<store_response_cycle&&store_response_cycle<=store_retire_cycle&&store_retire_cycle<fence_retire_cycle&&
      (value_prediction_enable?(prediction_admit_cycle>fence_retire_cycle):prediction_admit_cycle==0),
      "CPU15_OLDER_STORE_COVERAGE","older store/FENCE observation or prediction control did not occur");
    $display("CPU15_FENCE_OUTCOME case=%0d changed=%0d admitted=%0d replay=%0d retry=%0d",which,CHANGE,prediction_seen,prediction_replayed,prediction_retry);
    $display("CPU15_OLDER_STORE_FENCE_CASE case=%0d stores_held=%0d stall_cycles=%0d head_samples=%0d younger_visible=%0d store_return=%0d store_retire=%0d fence_retire=%0d prediction=%0d records=%0d",
      which,store_was_held,stall_cycles,head_samples,blocked_load_samples,store_response_cycle,store_retire_cycle,fence_retire_cycle,prediction_admit_cycle,case_records);
    coverage.note_case(which);completed_cases++;
    $display("CPU15_TRIGGER_CASE case=%0d records=%0d cycles=%0d entries=%0d restores=%0d pseudo=%0d fetches=%0d prefetches=%0d physical_reads=%0d stores=%0d reordered=%0d trigger_latency=%0d",
      which,case_records,case_cycles,case_entries,case_restores,case_pseudos,case_fetches,case_prefetches,case_physical_reads,case_stores,provider_reordered,
      trigger_response_cycle-trigger_request_cycle);
    active=0;
  endtask

  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_TRIGGER_BEGIN seed=%0d width=%0d",seed,WIDTH);
    for(int which=0;which<2;which++)run_case(which);
    check(!failed&&completed_cases==2,"CPU15_OLDER_STORE_CASES","missing enabled/disabled held store controls");
    $display("CPU15_TRIGGER_PASS cases=%0d cycles=%0d checks=%0d architectural_records=%0d trace_comparisons=%0d physical_reads=%0d physical_writes=%0d coherent_stores=%0d entries=%0d captures=%0d acknowledgements=%0d restores=%0d pseudo=%0d fetch_admissions=%0d prefetch_admissions=%0d exploration_responses=%0d predictions=%0d early_consumers=%0d prediction_replays=%0d late_triggers=%0d max_exploration=%0d peer_events=%0d stale_fills=%0d valid_fills=%0d sameedge_triggers=%0d coverage_hit=%0d coverage_defined=%0d",
      completed_cases,cycles,checks,architectural_records,trace_comparisons,physical_reads,physical_writes,coherent_stores,
      entries,captures,acknowledgements,restores,pseudos,fetch_admissions,prefetch_admissions,exploration_responses,
      predictions,early_consumers,prediction_replays,late_triggers,max_exploration,peer_events,stale_fills,valid_fills,sameedge_triggers,coverage.hits(),REQUIRED_POINTS);
    $finish;
  end
  initial begin #20000000;$fatal(1,"CPU15_TRIGGER_WATCHDOG");end
endmodule

