`timescale 1ns/1ps
// Observe the controller and provider on the reset edge. Each warm restart
// uses unchanged coherent memory and a genuine saved pre-reset response.
module cpu15_reset_matrix_tb #(parameter int WIDTH=6);
  int scenario;
  bit empty_at_reset;
  covergroup reset_matrix with function sample(int observed);
    state_owner: coverpoint observed { bins pairs[]={[0:7]}; illegal_bins unexpected=default; }
  endgroup
  reset_matrix matrix;

  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu15_policy_ref_pkg::*;import cpu15_policy_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu15_integration_pkg::*;import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;import cpu15_wave3_ref_pkg::*;import cpu15_policy_recovery_cov_pkg::*;
  localparam int ENTRIES=16,PROFILES=10;
  localparam int RESET_ENTRY=0,RESET_EARLY_EXPLORE=1,RESET_HELD_EXPLORE=2,
    RESET_HELD_DRAIN=3,RESET_AT_RESTORE=4,RESET_DRAIN_TRIGGER=5;
  localparam logic[63:0] BASE=64'h80000000,DATA=BASE+64'h4000;
  localparam logic[63:0] TRIGGER_PC=BASE+64'h200,TRIGGER_ADDRESS=DATA+64'h200;
  localparam logic[63:0] READ_A=DATA+64'h300,TEMP=DATA+64'h400,OUTPUT_DATA=DATA+64'h600;
  localparam logic[63:0] TEMP_INITIAL=64'h1122334455667788;
  bit clk,rst_n,active,done,failed,trace_enabled;
  logic [11:0] timer_irq;
  longint unsigned timer_response_cycle, local_reset_cycle, restart_irq_cycle, rearm_cycle;
  int restart_irq_count, restart_mret_count;
  localparam logic [63:0] HANDLER=BASE+64'h380;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready,value_prediction_enable;
  mem_req_t request;mem_rsp_t response,provider_response,old_trigger_response;
  logic provider_rsp_valid,provider_rsp_ready,inject_duplicate;
  assign rsp_valid=inject_duplicate||provider_rsp_valid;
  assign response=inject_duplicate?old_trigger_response:provider_response;
  assign provider_rsp_ready=rsp_ready&&!inject_duplicate;
  logic peer_valid,peer_ready,peer_rsp_valid;mem_req_t peer_request;mem_rsp_t peer_response;
  logic reservation_clear,snoop;logic[63:0] snoop_address,time_value;
  retire_t retired[WIDTH];logic[63:0] retired_token[WIDTH];allocation_t allocated[WIDTH];live_t live[ENTRIES];
  issue_t issues[FU_COUNT];logic[FU_COUNT-1:0] issue_ready,result_ready;
  result_t results[FU_COUNT],memory_result,durable_results[2];logic memory_result_ready;logic[1:0] durable_accept;
  logic recover_valid,recover_inclusive;logic[63:0] recover_pc,recover_token;
  cpu14_memory_pkg::stage_event_t agu_events[2],store_data_events[1],translation_enqueue,translation_accept,cache_accept;
  memory_event_t memory_event,memory_completion,memory_replay,memory_translation;memory_debug_t memory_debug;
  value_prediction_debug_t prediction_debug;value_prediction_use_t prediction_use[ENTRIES][3];csr_state_t csrs;
  logic core_reset,runahead_enable,hold_trigger,hold_prefetch,trigger_buffered,prefetch_buffered;
  logic[63:0] provider_accepted,provider_returned,provider_reordered;logic[15:0] provider_outstanding;
  runahead_debug_t runahead_debug;pseudo_event_t runahead_pseudo;
  logic[4095:0] checkpoint_image,restore_image,architectural_image;
  transport_event_t runahead_admit,runahead_send,runahead_response;
  logic[31:0] provider_seed;
  logic warm_reset,warm_done,quiesce,quiescent,coherent_idle,admission_stop;
  logic[7:0] occupied;cpu14_qualification_pkg::reset_debug_t reset_debug;
  policy_debug_t policy_debug;
  cpu15_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .policy_debug_o(policy_debug),.clk_i(clk),.rst_ni(rst_n),.irq_i(timer_irq),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(runahead_enable),.runahead_debug_o(runahead_debug),.runahead_pseudo_o(runahead_pseudo),
    .runahead_checkpoint_o(checkpoint_image),.runahead_restore_o(restore_image),
    .runahead_architectural_o(architectural_image),
    .runahead_admit_o(runahead_admit),.runahead_send_o(runahead_send),.runahead_response_o(runahead_response),
    .value_prediction_debug_o(prediction_debug),.value_prediction_use_o(prediction_use),
    .quiesce_i(quiesce),.warm_reset_i(warm_reset),.external_coherent_idle_i(coherent_idle),
    .transport_recycle_ack_i(1'b0),.transport_recycle_request_o(),.transport_recycles_o(),
    .quiescent_o(quiescent),.warm_reset_done_o(warm_done),.core_reset_no(core_reset),.admission_stop_o(admission_stop),.dispatch_blocked_o(),
    .dispatch_offer_o(),.occupied_o(occupied),.reset_debug_o(reset_debug),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),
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
    .response_valid_o(provider_rsp_valid),.response_ready_i(provider_rsp_ready),.response_o(provider_response),
    .reservation_clear_i(reservation_clear),.hold_trigger_i(hold_trigger),.hold_prefetch_i(hold_prefetch),
    .release_trigger_now_i(active&&phase==0&&(scenario==5||scenario==6)&&runahead_debug.acknowledged),.trigger_address_i(TRIGGER_ADDRESS),.prefetch_address_i(READ_A),.seed_i(provider_seed),
    .peer_valid_i(peer_valid),.peer_ready_o(peer_ready),.peer_request_i(peer_request),
    .peer_response_valid_o(peer_rsp_valid),.peer_response_o(peer_response),
    .trigger_buffered_o(trigger_buffered),.prefetch_buffered_o(prefetch_buffered),
    .outstanding_o(provider_outstanding),.accepted_o(provider_accepted),.returned_o(provider_returned),.reordered_o(provider_reordered));
  assign snoop=memory.fabric.ev.valid&&memory.fabric.ev.master==1&&
    memory.fabric.ev.request.kind==MEM_WRITE&&!memory.fabric.ev.response.error;
  assign snoop_address=memory.fabric.ev.request.addr;
  assign coherent_idle=provider_outstanding==0;

  rv64_memory image,reference_image;
  rv64_model model;
  cpu15_runahead_shadow shadow;
  cpu15_policy_recovery_coverage coverage;
  typedef bit[343:0] owner_key_t;
  typedef struct packed {
    logic[1:0] class_id;
    mem_req_t request;
    logic[15:0] physical_id;
    bit sent,returned;
  } owner_record_t;
  owner_record_t owners[owner_key_t];
  owner_key_t duplicate_fresh_owner;
  mem_rsp_t fetched[longint unsigned];
  bit authorized_stores[int unsigned];
  value_prediction_owner_t epoch_owner;
  logic[4095:0] saved_image;
  logic[63:0] saved_minstret,finish_pc,warm_cycle,restore_cycle;
  logic[15:0] trigger_id;
  bit epoch_live,capture_seen,ack_seen,temporary_seen,prefetch_seen,restore_seen;
  bit trigger_sent,trigger_returned,reset_requested,local_reset_seen,warm_completion_seen;
  int phase,seed=1,next_external_id,profile,reset_target_state;
  bit cancel_requested,warm_edge_seen,duplicate_done,duplicate_accepted;
  logic[63:0] duplicate_stale_before;
  longint unsigned completed_profiles,total_checks,total_cycles,total_architectural_records;
  longint unsigned total_before_reset,total_after_reset,total_physical_reads,total_physical_writes,total_coherent_stores;
  longint unsigned total_entries,total_captures,total_acknowledgements,total_restores,total_pseudos;
  longint unsigned total_prefetch_admissions,total_canceled_prefetches,total_held_reset_cycles,total_reset_wait_cycles;
  longint unsigned total_warm_resets,total_fp_records,total_owners,total_duplicates,drain_trigger_returns,drain_trigger_acks;
  longint unsigned checks,cycles,architectural_records,before_reset_records,after_reset_records;
  longint unsigned physical_reads,physical_writes,coherent_stores,entries,captures,acknowledgements,restores,pseudos;
  longint unsigned prefetch_admissions,canceled_prefetches,held_reset_cycles,reset_wait_cycles,warm_resets,fp_records;

  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s profile=%0d phase=%0d cycle=%0d %s",id,profile,phase,cycles,detail);end
  endtask
  function automatic bit[31:0] load_insn(input int offset,base_register,destination,function3=3);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'(function3)<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] store_insn(input int offset,source,base_register,function3=3);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
      (32'(function3)<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] pc);
    image.write(pc,64'(instruction),4);pc+=4;
  endtask
  task automatic make_program();
    logic[63:0] pc;
    image=new();image.write(DATA+8,0,8);image.write(TRIGGER_ADDRESS,7,8);
    image.write(READ_A,11,8);image.write(TEMP,TEMP_INITIAL,8);image.write(OUTPUT_DATA,0,8);
    pc=BASE;
    emit(32'h00004517,pc); // Keep x10 data-base AUIPC at BASE.
    emit(32'h00000e17,pc); // x28=BASE+4
    emit(ref_i(892,28,0,28),pc); // x28=HANDLER
    emit(ref_i(128,0,0,29),pc);
    emit({12'h304,5'd29,3'b001,5'b0,7'h73},pc); // csrw mie,x29
    emit({12'h305,5'd28,3'b001,5'b0,7'h73},pc); // csrw mtvec,x28
    emit({12'h300,5'd8,3'b110,5'b0,7'h73},pc);  // csrsi mstatus,8
    emit(ref_i(17,0,0,27),pc);emit(32'h7c1d9073,pc); // Retired machine label 17. // AUIPC x10,4 -> physical data base.
    emit(ref_i(768,10,0,20),pc);emit(ref_i(1024,10,0,21),pc);
    emit(ref_i(512,10,0,22),pc);emit(ref_i(1536,10,0,24),pc);emit(ref_i(85,0,0,25),pc);
    emit(32'h00002eb7,pc);emit(32'h300ea073,pc); // Enable FP through actual mstatus CSR.
    emit({7'h79,5'd0,5'd25,3'd0,5'd1,7'h53},pc); // FMV.D.X f1,x25: checkpoint FP is nonzero.
    emit(store_insn(8,25,10),pc);emit(load_insn(8,10,13),pc);
    emit(ref_jump(int'(TRIGGER_PC-pc),0),pc);
    pc=TRIGGER_PC;
    emit(load_insn(0,22,5),pc);emit(ref_i(1,5,0,6),pc);
    emit(store_insn(0,25,21),pc);emit(load_insn(0,21,7,4),pc);
    emit(load_insn(0,20,8),pc);
    repeat(16)emit(ref_i(1,9,0,9),pc);
    emit(ref_r(0,8,5,0,6),pc);emit(store_insn(0,6,24),pc);
    emit({7'h71,5'd0,5'd1,3'd0,5'd12,7'h53},pc); // FMV.X.D x12,f1 after fresh execution.
    finish_pc=pc;emit(32'h00100073,pc);
    pc=HANDLER;emit(32'h30200073,pc);
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!epoch_live&&!runahead_debug.active&&!runahead_debug.entry&&!warm_reset,
      "CPU15_POLICY_RECOVERY_STORE_VISIBILITY","architectural write escaped during runahead or warm drainage");
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&
      expected.mem_mask==observed.wstrb,"CPU15_POLICY_RECOVERY_STORE_ORACLE","physical write is not the next independent architectural store");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[8*b+:8]==observed.wdata[8*b+:8],
      "CPU15_POLICY_RECOVERY_STORE_ORACLE","physical bytes differ from independent architectural operands");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_POLICY_RECOVERY_STORE_OWNER","physical store identity reused");
    authorized_stores[int'(observed.id)]=1;
  endtask
  task automatic check_pseudo();
    shadow_event_t expected;
    logic[63:0] word;logic[31:0] instruction;
    check(epoch_live&&capture_seen&&ack_seen&&!warm_reset&&runahead_debug.state==2,
      "CPU15_POLICY_RECOVERY_PSEUDO_BOUNDARY","pseudo-retirement escaped the live acknowledged exploration epoch");
    check(runahead_pseudo.context_owner===280'(epoch_owner)&&fetched.exists(runahead_pseudo.fetch_sequence),
      "CPU15_POLICY_RECOVERY_PSEUDO_OWNER","pseudo event lacks its genuine instruction response");
    word=fetched[runahead_pseudo.fetch_sequence].rdata;
    instruction=shadow.pc[2]?word[63:32]:word[31:0];
    check(instruction==32'(image.read(shadow.pc,4)),"CPU15_POLICY_RECOVERY_FETCH_BYTES","fetched bytes differ from independent program image");
    expected=shadow.step(instruction);
    check(expected.supported&&runahead_pseudo.pc==expected.pc&&runahead_pseudo.insn==instruction&&
      runahead_pseudo.next_pc==expected.next_pc&&runahead_pseudo.kind==expected.kind&&
      runahead_pseudo.rd_write==expected.rd_write&&runahead_pseudo.poison==expected.poison,
      "CPU15_POLICY_RECOVERY_PSEUDO_ORACLE","actual exploration differs from independent decoded dependency semantics");
    if(expected.rd_write)check(runahead_pseudo.rd==expected.rd&&runahead_pseudo.value==expected.value,
      "CPU15_POLICY_RECOVERY_PSEUDO_ORACLE","actual exploratory register result differs from independent value/poison model");
    if(expected.kind==RA_STORE)begin
      check(expected.address==TEMP&&expected.store_data==85&&expected.temporary_store&&
        runahead_pseudo.temporary_store&&runahead_pseudo.address==TEMP&&runahead_pseudo.store_data==85&&
        runahead_pseudo.mask==8'hff,"CPU15_POLICY_RECOVERY_TEMPORARY_STORE","temporary instruction did not execute with the committed operands");
      temporary_seen=1;coverage.note(4);
    end
    if(expected.kind==RA_LOAD)check(runahead_pseudo.address==expected.address&&
      runahead_pseudo.prefetched==expected.prefetched&&runahead_pseudo.forward_mask==expected.forward_mask,
      "CPU15_POLICY_RECOVERY_LOAD_ORACLE","exploratory memory action differs from independent temporary-byte model");
    pseudos++;
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    bit barrier_sample,restore_sample,reset_sample,warm_sample;
    owner_key_t key;
    cycles++;time_value++;model.tick(time_value,timer_irq);
    if(((phase==0&&!warm_completion_seen)||phase>=3)&&core_reset)
      check(policy_debug.label==12'(model.policy_label)&&policy_debug.control==2'(model.policy_control),
        "CPU15_POLICY_RECOVERY_POLICY_STATE","policy differs from retired independent architectural state");
    check(cycles<30000,"CPU15_POLICY_RECOVERY_TIMEOUT","integrated warm reset or fresh execution did not finish");
    barrier_sample=runahead_debug.active||runahead_debug.entry;restore_sample=runahead_debug.restore;
    reset_sample=!core_reset;warm_sample=warm_reset;
    if(trace_enabled&&(runahead_debug.entry||runahead_debug.capture||runahead_debug.restore||reset_sample||warm_done))
      $display("CPU15_POLICY_RECOVERY_TRACE profile=%0d cycle=%0d phase=%0d state=%0d entry=%0d restore=%0d local_reset=%0d warm_done=%0d outstanding=%0d",
        profile,cycles,phase,runahead_debug.state,runahead_debug.entry,runahead_debug.restore,reset_sample,warm_done,provider_outstanding);
    if(warm_reset&&!warm_edge_seen)begin
      check(reset_requested&&runahead_debug.state==3'(reset_target_state),
        "CPU15_POLICY_RECOVERY_RESET_STATE","warm reset was not presented on the declared controller-state edge");
      check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER,
        "CPU15_RESET_TIMER_INPUT","interrupt not eligible at warm request");
      check(reset_target_state==(scenario>=8 ? scenario-6 : 1+scenario%4),"CPU15_RESET_STATE","unexpected controller state");
      if(empty_at_reset)begin
        check(trigger_returned&&provider_outstanding==0&&provider_accepted==provider_returned&&
          runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,
          "CPU15_RESET_EMPTY","provider or adapter still owns a request");
        if(scenario==6)check(runahead_debug.exit_reason==3'd1&&!runahead_debug.trigger_return,
          "CPU15_RESET_EMPTY_DRAIN","DRAIN did not follow registered root return");
      end else begin
        check(trigger_buffered&&!trigger_returned&&provider_outstanding!=0&&runahead_debug.adapter_occupancy!=0,
          "CPU15_RESET_OWNER","the held trigger has no live physical owner");
      end
      matrix.sample(int'(runahead_debug.state)-1+(provider_outstanding==0?4:0));
      $display("CPU15_RESET_OBSERVED scenario=%0d state=%0d pending=%0d",scenario,runahead_debug.state,provider_outstanding);

      if(profile==RESET_ENTRY)check(!ack_seen&&prefetch_admissions==0&&pseudos==0,
        "CPU15_POLICY_RECOVERY_ENTRY_RESET","ENTRY reset occurred after initialization or exploration");
      if(profile==RESET_EARLY_EXPLORE)begin
        check(ack_seen&&pseudos==0&&prefetch_admissions==0,
          "CPU15_POLICY_RECOVERY_EARLY_RESET","first EXPLORE reset included a pseudo instruction or prefetch");
        foreach(owners[k])check(owners[k].class_id==0,
          "CPU15_POLICY_RECOVERY_EARLY_RESET","exploratory request was accepted before the declared early reset");
      end
      warm_edge_seen=1;
    end
    if(inject_duplicate&&rsp_valid&&rsp_ready)begin
      check(phase==3&&warm_completion_seen&&trigger_returned&&!duplicate_done&&!duplicate_accepted&&
        reset_debug.outstanding&&provider_outstanding!=0&&owners.exists(duplicate_fresh_owner)&&
        owners[duplicate_fresh_owner].sent&&!owners[duplicate_fresh_owner].returned&&
        owners[duplicate_fresh_owner].physical_id!=old_trigger_response.id&&
        !runahead_response.valid&&response===old_trigger_response,
        "CPU15_POLICY_RECOVERY_STALE_OWNER","old response was not consumed separately from a live fresh owner");
      duplicate_stale_before=reset_debug.stale;duplicate_accepted=1;
    end
    if(runahead_debug.trigger_return&&profile==RESET_DRAIN_TRIGGER)begin
      check(runahead_debug.state==3&&trigger_returned&&hold_prefetch&&prefetch_buffered&&!restore_seen,
        "CPU15_POLICY_RECOVERY_DRAIN_TRIGGER_ACK","pipelined trigger completion escaped the held DRAIN interval");
      drain_trigger_acks++;coverage.note(29);
    end
    if(phase>=3)check(!runahead_debug.active&&!runahead_debug.entry&&!runahead_pseudo.valid,
      "CPU15_POLICY_RECOVERY_DISABLED","fresh disabled execution started another exploration epoch");
    if(runahead_debug.entry)begin
      check(phase==0&&!epoch_live&&trigger_sent&&!trigger_returned&&model.pc==TRIGGER_PC&&
        runahead_debug.pc==TRIGGER_PC&&runahead_debug.address==TRIGGER_ADDRESS&&runahead_debug.owner.epoch==0,
        "CPU15_POLICY_RECOVERY_ENTRY","entry lacks the independently oldest unresolved real physical load");
      epoch_live=1;epoch_owner=runahead_debug.owner;entries++;coverage.note(0);
    end
    if(runahead_debug.capture)begin
      check(epoch_live&&!capture_seen,"CPU15_POLICY_RECOVERY_CHECKPOINT","checkpoint capture lacks a unique accepted epoch");
      for(int r=0;r<32;r++)begin
        check(checkpoint_image[r*64+:64]==model.x[r],"CPU15_POLICY_RECOVERY_CHECKPOINT","integer checkpoint differs from retired ISA model");
        check(checkpoint_image[2048+r*64+:64]==model.f[r],"CPU15_POLICY_RECOVERY_CHECKPOINT","FP checkpoint differs from retired ISA model");
      end
      check(model.x[25]==85&&model.f[1]==85&&model.x[13]==85,
        "CPU15_POLICY_RECOVERY_CHECKPOINT_NONZERO","reset scenario lacks nonzero committed integer/FP/memory state");
      saved_image=checkpoint_image;saved_minstret=csrs.minstret;capture_seen=1;captures++;
      shadow=new();shadow.reset(model.x,TRIGGER_PC+4,5);coverage.note(1);coverage.note(2);
    end
    if(runahead_debug.acknowledged)begin
      check(epoch_live&&capture_seen&&!ack_seen,"CPU15_POLICY_RECOVERY_ACK","checkpoint initialization was not acknowledged exactly once");
      ack_seen=1;acknowledgements++;coverage.note(3);
    end
    if(epoch_live&&capture_seen)begin
      check(architectural_image===saved_image&&csrs.minstret==saved_minstret,
        "CPU15_POLICY_RECOVERY_ARCHITECTURAL_HOLD","architectural registers or instruction count changed during exploration/drain");
      check(memory.fabric.model_word(TEMP)==TEMP_INITIAL&&memory.fabric.model_word(OUTPUT_DATA)==0,
        "CPU15_POLICY_RECOVERY_STORE_VISIBILITY","temporary store changed actual coherent architectural memory");
    end
    if(warm_reset&&!warm_completion_seen)begin
      reset_wait_cycles++;
      if(hold_prefetch&&prefetch_buffered)begin
        held_reset_cycles++;
        check(core_reset&&!warm_done&&reset_debug.warm_resets==0&&provider_outstanding!=0,
          "CPU15_POLICY_RECOVERY_EARLY","local reset or epoch advancement abandoned a genuine held exploratory response");
        coverage.note(8);
      end
    end
    if(runahead_admit.valid)begin
      owner_record_t record;
      key=owner_key_t'(runahead_admit.owner);
      check(!owners.exists(key),"CPU15_POLICY_RECOVERY_TRANSPORT_OWNER","full memory owner reused across the warm reset");
      record='0;record.class_id=runahead_admit.class_id;record.request=runahead_admit.request;owners[key]=record;
      if(phase>=3)begin
        check(runahead_admit.class_id==0&&runahead_admit.owner.parent.epoch==1,
          "CPU15_POLICY_RECOVERY_NEW_EPOCH","fresh physical owner used pre-reset epoch or exploration class");coverage.note(22);
      end
      if(runahead_admit.class_id!=0)begin
        check(epoch_live&&ack_seen&&!warm_reset&&runahead_admit.owner.parent===epoch_owner&&
          runahead_admit.request.kind==MEM_READ&&runahead_admit.request.wstrb==0,
          "CPU15_POLICY_RECOVERY_EXPLORATION_ADMISSION","exploration admitted after cancellation or under another checkpoint owner");
        if(runahead_admit.class_id==1)check(runahead_admit.request.instruction&&
          runahead_admit.request.addr==(shadow.pc&~64'd7),"CPU15_POLICY_RECOVERY_FETCH_OWNER","instruction request differs from independent explorer PC");
        else begin
          cpu15_runahead_shadow preview;shadow_event_t expected;
          preview=new shadow;expected=preview.step(32'(image.read(shadow.pc,4)));
          check(expected.prefetched&&expected.address==READ_A&&runahead_admit.request.addr==READ_A&&
            !runahead_admit.request.instruction&&!prefetch_seen,
            "CPU15_POLICY_RECOVERY_PREFETCH_OWNER","independent read does not follow a real known-address load");
          prefetch_seen=1;prefetch_admissions++;coverage.note(5);
        end
      end
    end
    if(runahead_send.valid)begin
      mem_req_t wanted,observed;
      key=owner_key_t'(runahead_send.owner);
      check(owners.exists(key)&&!owners[key].sent,"CPU15_POLICY_RECOVERY_TRANSPORT_SEND","physical send lacks a unique accepted full owner");
      wanted=owners[key].request;wanted.id=0;observed=request;observed.id=0;
      check(req_valid&&req_ready&&wanted===observed,"CPU15_POLICY_RECOVERY_TRANSPORT_SEND","physical bytes differ from their queued owner");
      owners[key].sent=1;owners[key].physical_id=request.id;
    end
    if(runahead_response.valid)begin
      key=owner_key_t'(runahead_response.owner);
      check(owners.exists(key)&&owners[key].sent&&!owners[key].returned&&owners[key].class_id==runahead_response.class_id&&
        rsp_valid&&rsp_ready&&response.id==owners[key].physical_id&&response.rdata==runahead_response.response.rdata&&
        response.error==runahead_response.response.error,"CPU15_POLICY_RECOVERY_TRANSPORT_RESPONSE","response changed, duplicated or abandoned its actual physical/full owner");
      owners[key].returned=1;
      if(runahead_response.class_id==1)begin
        check(!fetched.exists(runahead_response.owner.serial),"CPU15_POLICY_RECOVERY_FETCH_OWNER","fetch serial reused");
        fetched[runahead_response.owner.serial]=runahead_response.response;
      end
      if(runahead_response.class_id!=0&&warm_reset)check(runahead_response.killed,
        "CPU15_POLICY_RECOVERY_CANCEL_OWNER","canceled engine response was revived during warm drainage");
      if(runahead_response.class_id==2)begin
        check(cancel_requested&&runahead_response.killed&&!response.error&&response.rdata==11,
          "CPU15_POLICY_RECOVERY_GENUINE_RESPONSE","held exploratory transaction did not drain its genuine coherent result after cancellation");
        check(!runahead_debug.fill_accepted&&!runahead_debug.fill_rejected,
          "CPU15_POLICY_RECOVERY_CANCELED_FILL","canceled data response reached the cache-fill interface");
        if(profile==RESET_AT_RESTORE)begin
          check(!warm_reset&&!reset_requested&&runahead_debug.state==3,
            "CPU15_POLICY_RECOVERY_PREFETCH_BEFORE_RESET","RESTORE-target preparation did not drain its prefetch before reset");
          coverage.note(30);
        end else check(reset_requested&&warm_reset,
          "CPU15_POLICY_RECOVERY_CANCELED_RESPONSE","held prefetch drained before the requested warm reset");
        canceled_prefetches++;coverage.note(9);coverage.note(10);
      end
    end
    if(runahead_pseudo.valid)check_pseudo();
    if(runahead_debug.restore)begin
      check(reset_requested&&warm_edge_seen&&epoch_live&&restore_image===saved_image&&
        runahead_debug.exit_reason==(profile==RESET_AT_RESTORE?3'd3:3'd4),
        "CPU15_POLICY_RECOVERY_RESTORE","warm cancellation did not restore its actual checkpoint with reset priority");
      foreach(owners[k])if(owners[k].class_id!=0)check(owners[k].returned,
        "CPU15_POLICY_RECOVERY_RESTORE_DRAIN","restoration abandoned an accepted instruction read or prefetch");
      check(core_reset&&trigger_returned==(empty_at_reset||profile==RESET_DRAIN_TRIGGER),
        "CPU15_POLICY_RECOVERY_TRIGGER_DRAIN","wrong trigger ordering at restore");
      check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER&&
        warm_reset&&runahead_debug.state==4&&(trigger_returned||trigger_buffered),
        "CPU15_RESTORE_TIMER_PENDING","pending timer or root ownership lost at restore");

      restore_seen=1;restore_cycle=cycles;restores++;coverage.note(11);
    end
    if(restore_seen&&!trigger_returned)begin
      check(core_reset&&!warm_done,"CPU15_POLICY_RECOVERY_EARLY","normal trigger response remained live when reset was committed");
      if(cycles>restore_cycle)coverage.note(12);
    end
    if(req_valid&&req_ready)begin
      check(request.id==16'(next_external_id),"CPU15_POLICY_RECOVERY_EXTERNAL_TAG","external tag was reused or skipped across warm reset");next_external_id++;
      if(request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;end
      else begin
        check(request.kind==MEM_READ,"CPU15_POLICY_RECOVERY_BUS_KIND","unsupported physical bus operation in reset program");physical_reads++;
        if(phase==0&&!request.instruction&&request.addr==TRIGGER_ADDRESS)begin
          check(!trigger_sent,"CPU15_POLICY_RECOVERY_TRIGGER_OWNER","original trigger had duplicate physical requests");trigger_sent=1;trigger_id=request.id;
        end
      end
    end
    if(rsp_valid&&rsp_ready&&!inject_duplicate&&trigger_sent&&response.id==trigger_id)begin
      check(!trigger_returned&&(warm_reset!=empty_at_reset)&&response.rdata==7&&!response.error,
        "CPU15_POLICY_RECOVERY_TRIGGER_RESPONSE","wrong root return edge or response");
      if(empty_at_reset)begin
        check(!restore_seen&&!reset_requested&&
              (profile==RESET_AT_RESTORE ? (runahead_debug.state==3&&cancel_requested&&hold_prefetch&&prefetch_buffered) :
              (runahead_debug.state==1&&(runahead_debug.acknowledged==(scenario!=4)))),
              "CPU15_RESET_EARLY_ROOT","root did not return on its scheduled pre-reset edge");
        timer_response_cycle=cycles;
      end else if(profile==RESET_DRAIN_TRIGGER)begin

        check(runahead_debug.state==3&&!restore_seen&&hold_prefetch&&prefetch_buffered&&canceled_prefetches==0,
          "CPU15_POLICY_RECOVERY_DRAIN_TRIGGER_RESPONSE","original trigger did not return while DRAIN retained its live prefetch");
        check(timer_irq[7]&&dut.irq_pending&&csrs.mstatus[3]&&csrs.mie[7]&&csrs.mtvec==HANDLER,
          "CPU15_RESET_TIMER_TRIGGER_NOT_PENDING","held machine timer was not eligible at the real DRAIN response");
        timer_response_cycle=cycles;
        drain_trigger_returns++;coverage.note(28);
      end else begin
        check(restore_seen&&cycles>restore_cycle&&timer_irq[7]&&dut.irq_pending,
          "CPU15_RESTORE_TIMER_TRIGGER_DRAIN","restored core did not keep the IRQ and warm hold while old trigger drained");
        timer_response_cycle=cycles;
      end
      old_trigger_response=response;trigger_returned=1;
    end
    if(reset_sample)begin
      check(reset_requested&&restore_seen&&trigger_returned&&canceled_prefetches==(profile>=RESET_HELD_EXPLORE?1:0)&&provider_outstanding==0&&
        !reset_debug.outstanding,"CPU15_POLICY_RECOVERY_EARLY","local reset asserted before controller, explorer and normal transport drained");
      foreach(owners[k])check(owners[k].returned,"CPU15_POLICY_RECOVERY_EARLY","local reset abandoned an accepted full physical owner");
      check(timer_irq[7]&&timer_response_cycle>0&&cycles>timer_response_cycle,
        "CPU15_RESET_TIMER_TRIGGER_DRAIN_ORDER","local reset occurred without the pending timer and prior physical return");
      local_reset_cycle=cycles;
      local_reset_seen=1;coverage.note(13);
    end

    #1;
    if(inject_duplicate&&duplicate_accepted)begin
      check(reset_debug.stale==duplicate_stale_before+1&&reset_debug.outstanding&&
        owners.exists(duplicate_fresh_owner)&&owners[duplicate_fresh_owner].sent&&
        !owners[duplicate_fresh_owner].returned,
        "CPU15_POLICY_RECOVERY_STALE_ACCOUNTING","old duplicate changed fresh ownership or did not increment the stale count exactly once");
      coverage.note(32);
    end
    if(barrier_sample||warm_sample)for(int n=0;n<WIDTH;n++)check(!retired[n].valid,
      "CPU15_POLICY_RECOVERY_RETIREMENT","architectural retirement escaped runahead/warm-reset barrier");
    for(int n=0;n<WIDTH;n++)if(retired[n].valid)begin
      string difference;
      check(phase==0||phase>=3,"CPU15_POLICY_RECOVERY_RETIREMENT","instruction retired during reset drainage");
      difference=model.check(retired[n]);check(difference=="","CPU15_POLICY_RECOVERY_ARCHITECTURE",difference);
      architectural_records++;if(phase==0)before_reset_records++;else after_reset_records++;
      if(retired[n].fp_write||(retired[n].insn[6:0]==7'h53))begin
        fp_records++;if(phase>=3)coverage.note(20);
      end
      if(phase>=3&&retired[n].pc==BASE+64'd24&&!retired[n].trap)begin
        check(timer_irq[7]&&restart_irq_count==0&&rearm_cycle==0,
          "CPU15_RESET_REARM_CSR","software rearm did not retire once with the external timer level held");
        rearm_cycle=cycles;
      end
      if(retired[n].interrupt_taken)begin
        check(phase==3&&timer_irq[7]&&warm_completion_seen&&restart_irq_count==0&&rearm_cycle>local_reset_cycle&&
          retired[n].pc==BASE+64'd28&&retired[n].next_pc==HANDLER&&retired[n].cause==64'h8000000000000007,
          "CPU15_RESET_REARM_PRECISE_IRQ","held-level timer did not trap exactly once after software rearm at the next instruction");
        restart_irq_count++;restart_irq_cycle=cycles;
      end
      if(retired[n].pc==HANDLER&&!retired[n].trap)begin
        check(restart_irq_count==1&&!timer_irq[7]&&retired[n].insn==32'h30200073&&retired[n].next_pc==BASE+64'd28,
          "CPU15_RESET_REARM_MRET","trap return did not resume the precise post-rearm program counter");
        restart_mret_count++;
      end
      if(retired[n].trap&&!retired[n].interrupt_taken)begin
        check(phase>=3&&retired[n].pc==finish_pc&&retired[n].cause==3,
          "CPU15_POLICY_RECOVERY_FINAL_TRAP","unexpected trap before reset or fresh program completion");done=1;coverage.note(19);
      end
    end
    if(restore_sample)begin
      check(architectural_image===saved_image,"CPU15_POLICY_RECOVERY_RESTORE","actual physical register storage differs after restoration");epoch_live=0;
    end
    if(reset_sample)begin
      check(!csrs.mstatus[3]&&!csrs.mie[7]&&csrs.mtvec==0&&csrs.mepc==0&&csrs.mcause==0,
        "CPU15_RESET_TIMER_TRIGGER_TRAP_STATE","warm reset retained an enabled IRQ or old trap CSRs");
      check(policy_debug.label==0&&policy_debug.control==3,"CPU15_POLICY_RECOVERY_POLICY_CLEAR","warm reset retained software policy state");
      check(architectural_image[2047:0]=='0,"CPU15_POLICY_RECOVERY_INTEGER_CLEAR","integer physical committed image did not reset");coverage.note(16);
      check(architectural_image[4095:2048]=='0&&csrs.fcsr==0&&csrs.mstatus[14:13]==0,
        "CPU15_POLICY_RECOVERY_FP_CLEAR","FP image/status did not reset");coverage.note(17);
      check(csrs.minstret==0,"CPU15_POLICY_RECOVERY_MINSTRET_CLEAR","architectural instruction count survived local reset");coverage.note(18);
    end
    if(warm_done&&!warm_completion_seen)begin
      check(local_reset_seen&&reset_debug.warm_resets==1&&core_reset&&admission_stop&&
        provider_outstanding==0&&provider_accepted==provider_returned,
        "CPU15_POLICY_RECOVERY_COMPLETION","warm completion did not follow complete drainage and exactly one epoch change");
      check(architectural_image=='0&&csrs.minstret==0,"CPU15_POLICY_RECOVERY_COMPLETION","fresh committed state was not reset at acknowledgement");
      check(memory.fabric.model_word(DATA+8)==85&&memory.fabric.model_word(TEMP)==TEMP_INITIAL&&
        memory.fabric.model_word(OUTPUT_DATA)==0&&memory.fabric.model_word(TRIGGER_ADDRESS)==7&&memory.fabric.model_word(READ_A)==11,
        "CPU15_POLICY_RECOVERY_MEMORY_PRESERVATION","warm reset erased committed memory or exposed temporary exploration stores");
      warm_completion_seen=1;warm_resets++;coverage.note(14);coverage.note(15);
    end
  end

  always @(negedge clk)if(rst_n&&active)begin
    if(restart_irq_count==1)timer_irq=0;
    if(memory.fabric.ev.valid&&!memory.fabric.ev.response.error&&memory.fabric.ev.request.kind==MEM_WRITE)begin
      check(memory.fabric.ev.master==0&&authorized_stores.exists(int'(memory.fabric.ev.request.id))&&
        !epoch_live&&!runahead_debug.active&&!warm_reset,
        "CPU15_POLICY_RECOVERY_COHERENT_STORE","coherent write lacks independently authorized architectural execution");
      authorized_stores.delete(int'(memory.fabric.ev.request.id));coherent_stores++;
      if(phase>=3)coverage.note(21);
    end
    if(phase==0&&!cancel_requested&&profile>=RESET_HELD_DRAIN&&
      runahead_debug.state==2&&temporary_seen&&prefetch_seen&&prefetch_buffered)begin
      check(trigger_buffered&&!trigger_returned,"CPU15_POLICY_RECOVERY_STIMULUS","cancel lacks both genuine buffered responses");
      cancel_requested=1;runahead_enable=0;
      // First drain through ordinary disable, then reset on actual RESTORE.
      if(profile==RESET_AT_RESTORE)begin
        if(empty_at_reset)hold_trigger=0;
        else hold_prefetch=0;
      end
    end
    if(phase==0&&scenario==7&&trigger_returned&&cycles>=timer_response_cycle+90&&
       provider_outstanding==1&&runahead_debug.adapter_occupancy==1)hold_prefetch=0;
    if(phase==0&&scenario==4&&!trigger_returned&&runahead_debug.state==1&&trigger_buffered)hold_trigger=0;
    if(phase==0)begin

      bit target;
      target=0;
      case(profile)
        RESET_ENTRY:target=runahead_debug.state==1&&(empty_at_reset ?
                           (capture_seen&&trigger_returned&&!ack_seen) : !capture_seen);
        RESET_EARLY_EXPLORE:target=pseudos==0&&prefetch_admissions==0&&
          (scenario==6 ? (runahead_debug.state==3&&runahead_debug.exit_reason==3'd1&&capture_seen&&trigger_returned&&ack_seen) :
          (runahead_debug.state==2&&(!empty_at_reset||(capture_seen&&trigger_returned&&ack_seen))));

        RESET_HELD_EXPLORE:target=runahead_debug.state==2&&temporary_seen&&prefetch_seen&&prefetch_buffered;
        RESET_HELD_DRAIN,RESET_DRAIN_TRIGGER:target=runahead_debug.state==3&&cancel_requested&&prefetch_buffered;
        RESET_AT_RESTORE:target=runahead_debug.state==4&&cancel_requested&&canceled_prefetches==1;
        default:target=0;
      endcase
      if(target)begin
        if(empty_at_reset)check(trigger_returned&&provider_outstanding==0&&
          runahead_debug.adapter_occupancy==0&&runahead_debug.exploration_occupancy==0,
          "CPU15_RESET_EMPTY_TARGET","drained profile has pending traffic");
        else check(trigger_buffered&&!trigger_returned,"CPU15_RESET_TRIGGER","expected a held original trigger");
        reset_target_state=int'(runahead_debug.state);
        if(profile>=RESET_HELD_EXPLORE)coverage.note(6);
        case(profile)
          RESET_ENTRY:coverage.note(24);
          RESET_EARLY_EXPLORE:if(scenario!=6)coverage.note(25);
          RESET_HELD_EXPLORE:coverage.note(7);
          RESET_HELD_DRAIN,RESET_DRAIN_TRIGGER:coverage.note(26);
          RESET_AT_RESTORE:coverage.note(27);
          default:begin end
        endcase
        cancel_requested=1;reset_requested=1;warm_reset=1;timer_irq[7]=1;warm_cycle=cycles;phase=1;
      end
    end
    if(phase==1)begin
      if(cycles>=warm_cycle+(profile==RESET_DRAIN_TRIGGER?20:12))hold_prefetch=0;
      if(profile==RESET_DRAIN_TRIGGER)begin
        if(cycles>=warm_cycle+3)begin hold_trigger=0;timer_irq[7]=1;end
      end else if(restore_seen&&cycles>=restore_cycle+8)hold_trigger=0;
    end
    if(inject_duplicate&&duplicate_accepted)begin
      inject_duplicate=0;duplicate_done=1;coverage.note(33);
    end else if(phase==3&&!duplicate_done&&!inject_duplicate&&reset_debug.outstanding&&!provider_rsp_valid)begin
      bit witness_found;
      request_owner_t candidate;
      witness_found=0;duplicate_fresh_owner='0;
      foreach(owners[k])begin
        candidate=request_owner_t'(k);
        if(!witness_found&&candidate.parent.epoch==1&&owners[k].sent&&!owners[k].returned&&
          owners[k].physical_id!=old_trigger_response.id)begin
          witness_found=1;duplicate_fresh_owner=k;
        end
      end
      check(witness_found&&provider_outstanding!=0,
        "CPU15_POLICY_RECOVERY_DUPLICATE_LIVE_OWNER","duplicate lacks an independently observed live fresh owner");
      check(old_trigger_response.id==trigger_id&&old_trigger_response.rdata==7,
        "CPU15_POLICY_RECOVERY_DUPLICATE_STIMULUS","duplicate was not saved from the genuine pre-reset trigger");
      inject_duplicate=1;
    end
  end

  task automatic initialize_case();
    active=0;rst_n=0;warm_reset=0;quiesce=0;commit_ready=0;runahead_enable=1;value_prediction_enable=0;
    hold_trigger=1;hold_prefetch=1;peer_valid=0;peer_request='0;provider_seed=32'(seed+profile);time_value=0;
    phase=0;next_external_id=0;reset_target_state=-1;done=0;
    timer_irq=0;timer_response_cycle=0;local_reset_cycle=0;restart_irq_cycle=0;rearm_cycle=0;restart_irq_count=0;restart_mret_count=0;
    epoch_live=0;capture_seen=0;ack_seen=0;temporary_seen=0;prefetch_seen=0;restore_seen=0;
    trigger_sent=0;trigger_returned=0;reset_requested=0;local_reset_seen=0;warm_completion_seen=0;
    cancel_requested=0;warm_edge_seen=0;inject_duplicate=0;duplicate_done=0;duplicate_accepted=0;
    old_trigger_response='0;duplicate_fresh_owner='0;epoch_owner='0;saved_image='0;saved_minstret=0;warm_cycle=0;restore_cycle=0;
    owners.delete();fetched.delete();authorized_stores.delete();
    checks=0;cycles=0;architectural_records=0;before_reset_records=0;after_reset_records=0;
    physical_reads=0;physical_writes=0;coherent_stores=0;entries=0;captures=0;acknowledgements=0;restores=0;pseudos=0;
    prefetch_admissions=0;canceled_prefetches=0;held_reset_cycles=0;reset_wait_cycles=0;warm_resets=0;fp_records=0;
    make_program();
    repeat(5)@(posedge clk);
    @(negedge clk);#1;
    reference_image=new();memory.fabric.physical.delete();memory.fabric.architectural.delete();
    foreach(image.bytes[a])begin
      reference_image.bytes[a]=image.bytes[a];memory.fabric.physical[a]=image.bytes[a];memory.fabric.architectural[a]=image.bytes[a];
    end
    model=new(reference_image,null);model.reset(BASE,0);
    memory.fabric.seed=32'(seed+profile);memory.fabric.max_delay=1+32'((seed+profile)%3);
    commit_ready=1;active=1;rst_n=1;
  endtask

  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_POLICY_RECOVERY_BEGIN seed=%0d width=%0d profiles=%0d",seed,WIDTH,PROFILES);
    matrix=new();
    for(scenario=0;scenario<PROFILES;scenario++)begin
      empty_at_reset=scenario>=4&&scenario<8;
      case(scenario)
        0,4: profile=RESET_ENTRY;
        1,5,6: profile=RESET_EARLY_EXPLORE;
        2: profile=RESET_DRAIN_TRIGGER;
        3,7: profile=RESET_AT_RESTORE;
        8: profile=RESET_HELD_EXPLORE;
        9: profile=RESET_HELD_DRAIN;
        default:$fatal(1,"CPU15_UNKNOWN_RESET_CASE");
      endcase
      initialize_case();
      wait(warm_completion_seen);@(negedge clk);#1;
      check(before_reset_records==20&&entries==1&&captures==1&&acknowledgements==1&&restores==1&&
        prefetch_admissions==(profile>=RESET_HELD_EXPLORE?1:0)&&
        canceled_prefetches==(profile>=RESET_HELD_EXPLORE?1:0)&&physical_writes==1&&coherent_stores==1,
        "CPU15_POLICY_RECOVERY_INVENTORY","reset scenario omitted its architectural, exploration or drainage obligations");
      if(profile==RESET_HELD_EXPLORE||profile==RESET_HELD_DRAIN||profile==RESET_DRAIN_TRIGGER)
        check(held_reset_cycles>=12,"CPU15_POLICY_RECOVERY_HELD_RESPONSE","warm reset was not held behind its genuine prefetch");
      if(profile<=RESET_EARLY_EXPLORE)check(pseudos==0,
        "CPU15_POLICY_RECOVERY_EARLY_RESET","early reset admitted exploratory execution");
      phase=2;runahead_enable=0;
      // Only the independent architectural model restarts. The DUT cold reset
      // and coherent provider remain untouched across this warm boundary.
      reference_image=new();
      foreach(memory.fabric.architectural[a])reference_image.bytes[a]=memory.fabric.architectural[a];
      model=new(reference_image,null);model.reset(BASE,0);
      check(timer_irq[7]&&local_reset_cycle>timer_response_cycle&&local_reset_cycle>restore_cycle&&
            ((restore_cycle>timer_response_cycle)==(empty_at_reset||profile==RESET_DRAIN_TRIGGER)),
            "CPU15_RESET_TIMER_TRIGGER_FINAL_ORDER","incorrect root, restore or local reset ordering");

      phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;
      wait(done);@(negedge clk);#1;phase=4;quiesce=1;
      wait(quiescent);@(negedge clk);#1;
      check(provider_outstanding==0&&provider_accepted==provider_returned&&authorized_stores.num()==0,
        "CPU15_POLICY_RECOVERY_FINAL_DRAIN","fresh execution did not drain its real memory obligations");
      foreach(owners[k])check(owners[k].returned,"CPU15_POLICY_RECOVERY_FINAL_DRAIN","full-owner ledger retained an accepted request");
      check(after_reset_records==47&&architectural_records==67&&physical_writes==4&&coherent_stores==4&&fp_records==3&&
        model.x[5]==7&&model.x[6]==18&&model.x[7]==85&&model.x[8]==11&&model.x[12]==85&&model.x[13]==85&&
        model.f[1]==85&&model.memory.read(OUTPUT_DATA,8)==18&&memory.fabric.model_word(OUTPUT_DATA)==18&&
        model.memory.read(TEMP,8)==85&&memory.fabric.model_word(TEMP)==85&&memory.fabric.model_word(DATA+8)==85,
        "CPU15_POLICY_RECOVERY_FINAL_ARCHITECTURE","fresh execution or physical memory differs from independent ISA execution");
      check(reset_debug.warm_resets==1&&warm_resets==1&&!failed&&warm_edge_seen,
        "CPU15_POLICY_RECOVERY_EPOCH_COUNT","warm reset repeated, missed its declared state, or final epoch changed");
      check(duplicate_done&&duplicate_accepted&&reset_debug.stale==1&&
        owners.exists(duplicate_fresh_owner)&&owners[duplicate_fresh_owner].returned,
        "CPU15_POLICY_RECOVERY_DUPLICATE_INVENTORY","pre-reset response was not rejected while a new epoch owner was live");
      coverage.note(23);completed_profiles++;
      total_checks+=checks;total_cycles+=cycles;total_architectural_records+=architectural_records;
      total_before_reset+=before_reset_records;total_after_reset+=after_reset_records;
      total_physical_reads+=physical_reads;total_physical_writes+=physical_writes;total_coherent_stores+=coherent_stores;
      total_entries+=entries;total_captures+=captures;total_acknowledgements+=acknowledgements;
      total_restores+=restores;total_pseudos+=pseudos;total_prefetch_admissions+=prefetch_admissions;
      total_canceled_prefetches+=canceled_prefetches;total_held_reset_cycles+=held_reset_cycles;total_reset_wait_cycles+=reset_wait_cycles;
      total_warm_resets+=warm_resets;total_fp_records+=fp_records;total_owners+=64'(owners.num());total_duplicates++;
      $display("CPU15_POLICY_RECOVERY_CASE profile=%0d target_state=%0d checks=%0d cycles=%0d architectural_records=%0d pseudo=%0d owners=%0d provider_accepted=%0d provider_returned=%0d prefetch_admissions=%0d canceled_prefetches=%0d held_reset_cycles=%0d duplicate_responses=1",
        profile,reset_target_state,checks,cycles,architectural_records,pseudos,owners.num(),provider_accepted,provider_returned,
        prefetch_admissions,canceled_prefetches,held_reset_cycles);
      check(restart_irq_count==1&&restart_mret_count==1&&rearm_cycle>local_reset_cycle&&restart_irq_cycle>=rearm_cycle,
        "CPU15_RESET_REARM_COVERAGE","missing precise timer delivery and MRET after software rearm");
      $display("CPU15_RESET_TIMER_LEVEL_CHECKED width=%0d seed=%0d profile=%0d rearm=%0d irq=%0d mret_count=%0d",
        WIDTH,seed,profile,rearm_cycle,restart_irq_cycle,restart_mret_count);
      $display("CPU15_RESET_CHECKED scenario=%0d width=%0d seed=%0d trigger=%0d restore=%0d local_reset=%0d records=%0d stale=%0d",
        scenario,WIDTH,seed,timer_response_cycle,restore_cycle,local_reset_cycle,architectural_records,reset_debug.stale);

      active=0;
    end
    check(completed_profiles==64'(PROFILES)&&drain_trigger_returns==1&&drain_trigger_acks==1,
      "CPU15_POLICY_RECOVERY_PROFILE_MATRIX","missing state-targeted reset or real trigger/DRAIN coincidence");
    coverage.note(31);
    check(coverage.hits()==RECOVERY_POINTS,"CPU15_RESET_NATIVE","incomplete recovery observations");
    $display("CPU15_POLICY_RECOVERY_PASS cases=%0d cycles=%0d checks=%0d architectural_records=%0d before_reset_records=%0d after_reset_records=%0d physical_reads=%0d physical_writes=%0d coherent_stores=%0d entries=%0d captures=%0d acknowledgements=%0d restores=%0d pseudo=%0d prefetch_admissions=%0d canceled_prefetches=%0d held_reset_cycles=%0d reset_wait_cycles=%0d warm_resets=%0d fp_records=%0d owners=%0d duplicate_responses=%0d drain_trigger_returns=%0d drain_trigger_acknowledgements=%0d coverage_hit=%0d coverage_defined=%0d",
      completed_profiles,total_cycles,total_checks,total_architectural_records,total_before_reset,total_after_reset,
      total_physical_reads,total_physical_writes,total_coherent_stores,total_entries,total_captures,total_acknowledgements,
      total_restores,total_pseudos,total_prefetch_admissions,total_canceled_prefetches,total_held_reset_cycles,total_reset_wait_cycles,
      total_warm_resets,total_fp_records,total_owners,total_duplicates,drain_trigger_returns,drain_trigger_acks,coverage.hits(),RECOVERY_POINTS);
    $finish;
  end
  initial begin #20000000;$fatal(1,"CPU15_POLICY_RECOVERY_WATCHDOG");end
endmodule
