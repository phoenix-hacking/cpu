`timescale 1ns/1ps
// Full-core warm-reset state/transport matrix. The coherent provider is never
// reset between warm epochs; each case restarts the actual program twice.
module cpu15_runahead_reset_matrix_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu05_ref_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu15_integration_pkg::*;import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;import cpu15_wave3_ref_pkg::*;
  localparam int WIDTH=6,ENTRIES=16;
  localparam logic[63:0] BASE=64'h80000000,DATA=BASE+64'h4000;
  localparam logic[63:0] TRIGGER_PC=BASE+64'h200,TRIGGER_ADDRESS=DATA+64'h200;
  localparam logic[63:0] READ_A=DATA+64'h300,TEMP=DATA+64'h400,OUTPUT_DATA=DATA+64'h600;
  localparam logic[63:0] TEMP_INITIAL=64'h1122334455667788;
  bit clk,rst_n,active,done,failed,trace_enabled;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready,value_prediction_enable;
  mem_req_t request;mem_rsp_t response;
  logic peer_valid,peer_ready,peer_rsp_valid;mem_req_t peer_request;mem_rsp_t peer_response;
  logic reservation_clear,snoop;logic[63:0] snoop_address,time_value;
  retire_t retired[WIDTH];logic[63:0] retired_token[WIDTH];allocation_t allocated[WIDTH];live_t live[ENTRIES];
  issue_t issues[FU_COUNT];logic[FU_COUNT-1:0] issue_ready,result_ready;
  result_t results[FU_COUNT],memory_result,durable_results[2];logic memory_result_ready;logic[1:0] durable_accept;
  logic recover_valid,recover_inclusive;logic[63:0] recover_pc,recover_token;
  cpu14_memory_pkg::stage_event_t agu_events[2],store_data_events[1],translation_enqueue,translation_accept,cache_accept;
  memory_event_t memory_event,memory_completion,memory_replay,memory_translation;memory_debug_t memory_debug;
  value_prediction_debug_t prediction_debug;value_prediction_use_t prediction_use[ENTRIES][3];csr_state_t csrs;
  logic core_reset,runahead_enable,hold_trigger,hold_prefetch,trigger_buffered,prefetch_buffered,release_trigger_now;
  logic[63:0] provider_accepted,provider_returned,provider_reordered;logic[15:0] provider_outstanding;
  runahead_debug_t runahead_debug;pseudo_event_t runahead_pseudo;
  logic[4095:0] checkpoint_image,restore_image,architectural_image;
  transport_event_t runahead_admit,runahead_send,runahead_response;
  logic[31:0] provider_seed;
  logic warm_reset,warm_done,quiesce,quiescent,coherent_idle,admission_stop;
  logic[7:0] occupied;cpu14_qualification_pkg::reset_debug_t reset_debug;
  cpu15_closure_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .policy_domain_o(policy_domain),.policy_control_o(policy_control),.policy_change_o(),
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
    .response_valid_o(rsp_valid),.response_ready_i(rsp_ready),.response_o(response),
    .reservation_clear_i(reservation_clear),.hold_trigger_i(hold_trigger),.hold_prefetch_i(hold_prefetch),
    .release_trigger_now_i(release_trigger_now),.trigger_address_i(TRIGGER_ADDRESS),.prefetch_address_i(READ_A),.seed_i(provider_seed),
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

  typedef bit[343:0] owner_key_t;
  typedef struct packed {
    logic[1:0] class_id;
    mem_req_t request;
    logic[15:0] physical_id;
    bit sent,returned;
  } owner_record_t;
  owner_record_t owners[owner_key_t];
  mem_rsp_t fetched[longint unsigned];
  bit authorized_stores[int unsigned];
  value_prediction_owner_t epoch_owner;
  logic[4095:0] saved_image;
  logic[63:0] saved_minstret,finish_pc,warm_cycle,restore_cycle;
  logic[15:0] trigger_id;
  bit epoch_live,capture_seen,ack_seen,temporary_seen,prefetch_seen,restore_seen;
  bit trigger_sent,trigger_returned,reset_requested,local_reset_seen,warm_completion_seen;
  int phase,seed=1,next_external_id,case_id=4,round_id;
  int target_state,observed_state;
  int reset_occupancy,reset_exploration_occupancy;
  logic[63:0] expected_epoch;
  logic[15:0] policy_domain,expected_domain,program_domain;
  logic[1:0] policy_control;
  longint unsigned domain_writes,domain_entries;
  bit stop_requested,release_requested,negative_checkpoint,negative_terminal;
  longint unsigned active_round_records,pending_at_reset,late_responses;
  bit[4:0] observed_states;
  bit[10:0] case_hits;
  covergroup reset_matrix_cg with function sample(int case_number);
    selected_case:coverpoint case_number {bins cases[]={[0:10]};illegal_bins invalid=default;}
  endgroup
  reset_matrix_cg matrix_coverage=new;
  longint unsigned checks,cycles,architectural_records,before_reset_records,after_reset_records;
  longint unsigned physical_reads,physical_writes,coherent_stores,entries,captures,acknowledgements,restores,pseudos;
  longint unsigned prefetch_admissions,canceled_prefetches,held_reset_cycles,reset_wait_cycles,warm_resets,fp_records;

  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s phase=%0d cycle=%0d %s",id,phase,cycles,detail);end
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
    emit(32'h00004517,pc); // AUIPC x10,4 -> physical data base.
    emit(ref_i(program_domain==16'hffff ? -1 : 17,0,0,12),pc);
    emit(32'h7c161073,pc); // CSRRW x0,mvaluedomain,x12: actual privileged domain transition.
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
  endtask
  // Only the new machine-domain CSR is interpreted here. All ordinary RISC-V
  // instructions retain the inherited independent ISA reference implementation.
  task automatic check_retirement(input retire_t observed);
    logic[31:0] instruction;string difference;
    instruction=32'(model.memory.read(model.pc,4));
    if(instruction==32'h7c161073)begin
      check(model.state.privilege==PRIV_M&&observed.pc==model.pc&&observed.insn==instruction&&
        observed.order==model.order&&observed.length==4&&observed.next_pc==model.pc+4&&
        observed.privilege==PRIV_M,"CPU15_CLOSURE_RESET_CSR_IDENTITY", "domain CSR differs from the independent program stream");
      check(!observed.trap&&!observed.interrupt_taken&&!observed.rd_write&&!observed.fp_write&&
        observed.fflags==0&&!observed.mem_valid,"CPU15_CLOSURE_RESET_CSR_EFFECT", "domain CSR produced an unrelated architectural effect");
      expected_domain=model.x[12][15:0];domain_writes++;
      model.pc+=4;model.order++;model.state.minstret++;model.integer_events++;model.csr_events++;
      model.previous_cycle=model.sampled_cycle;model.time_interval_valid=0;
    end else begin
      difference=model.check(observed);check(difference=="","CPU15_CLOSURE_RESET_ARCHITECTURE",difference);
    end
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!epoch_live&&!runahead_debug.active&&!runahead_debug.entry&&core_reset&&
      (!warm_reset||observed_state==0),
      "CPU15_CLOSURE_RESET_STORE_VISIBILITY","architectural write escaped the runahead/reset barrier");
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&
      expected.mem_mask==observed.wstrb,"CPU15_CLOSURE_RESET_STORE_ORACLE","physical write is not the next independently decoded architectural store");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[8*b+:8]==observed.wdata[8*b+:8],
      "CPU15_CLOSURE_RESET_STORE_ORACLE","physical bytes differ from independent architectural operands");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_CLOSURE_RESET_STORE_OWNER","physical store identity reused");
    authorized_stores[int'(observed.id)]=1;
  endtask
  task automatic check_pseudo();
    shadow_event_t expected;
    logic[63:0] word;logic[31:0] instruction;
    check(epoch_live&&capture_seen&&ack_seen&&!warm_reset&&runahead_debug.state==2,
      "CPU15_CLOSURE_RESET_PSEUDO_BOUNDARY","pseudo-retirement escaped its acknowledged live epoch");
    check(runahead_pseudo.context_owner===280'(epoch_owner)&&fetched.exists(runahead_pseudo.fetch_sequence),
      "CPU15_CLOSURE_RESET_PSEUDO_OWNER","pseudo event lacks its actual instruction response");
    word=fetched[runahead_pseudo.fetch_sequence].rdata;
    instruction=shadow.pc[2]?word[63:32]:word[31:0];
    check(instruction==32'(image.read(shadow.pc,4)),"CPU15_CLOSURE_RESET_FETCH_BYTES","instruction bytes differ from independent program image");
    expected=shadow.step(instruction);
    check(expected.supported&&runahead_pseudo.pc==expected.pc&&runahead_pseudo.insn==instruction&&
      runahead_pseudo.next_pc==expected.next_pc&&runahead_pseudo.kind==expected.kind&&
      runahead_pseudo.rd_write==expected.rd_write&&runahead_pseudo.poison==expected.poison,
      "CPU15_CLOSURE_RESET_PSEUDO_ORACLE","exploration differs from independent decoded dependency semantics");
    if(expected.rd_write)check(runahead_pseudo.rd==expected.rd&&runahead_pseudo.value==expected.value,
      "CPU15_CLOSURE_RESET_PSEUDO_ORACLE","exploratory register value/poison differs from the independent model");
    if(expected.kind==RA_STORE)begin
      check(expected.address==TEMP&&expected.store_data==85&&expected.temporary_store&&
        runahead_pseudo.temporary_store&&runahead_pseudo.address==TEMP&&runahead_pseudo.store_data==85&&
        runahead_pseudo.mask==8'hff,"CPU15_CLOSURE_RESET_TEMPORARY_STORE","temporary store differs from independently decoded bytes");
      temporary_seen=1;
    end
    if(expected.kind==RA_LOAD)check(runahead_pseudo.address==expected.address&&
      runahead_pseudo.prefetched==expected.prefetched&&runahead_pseudo.forward_mask==expected.forward_mask,
      "CPU15_CLOSURE_RESET_LOAD_ORACLE","exploratory load differs from independent temporary-byte model");
    pseudos++;
  endtask
  always @(posedge clk)if(rst_n&&active)begin : monitor
    bit barrier_sample,restore_sample,reset_sample,warm_sample;
    owner_key_t key;
    cycles++;time_value++;model.tick(time_value,12'b0);
    check(cycles<100000,"CPU15_CLOSURE_RESET_TIMEOUT","reset matrix did not finish");
    barrier_sample=runahead_debug.active||runahead_debug.entry;restore_sample=runahead_debug.restore;
    reset_sample=!core_reset;warm_sample=warm_reset;
    if(trace_enabled&&(runahead_debug.entry||runahead_debug.capture||runahead_debug.restore||reset_sample||warm_done))
      $display("CPU15_CLOSURE_RESET_TRACE case=%0d round=%0d cycle=%0d phase=%0d state=%0d entry=%0d restore=%0d local_reset=%0d warm_done=%0d outstanding=%0d",
        case_id,round_id,cycles,phase,runahead_debug.state,runahead_debug.entry,runahead_debug.restore,reset_sample,warm_done,provider_outstanding);
    if(phase>=3)check(!runahead_debug.active&&!runahead_debug.entry&&!runahead_pseudo.valid,
      "CPU15_CLOSURE_RESET_DISABLED","fresh disabled execution started exploration");
    if(runahead_debug.entry)begin
      check(phase==0&&!epoch_live&&trigger_sent&&!trigger_returned&&model.pc==TRIGGER_PC&&
        runahead_debug.pc==TRIGGER_PC&&runahead_debug.address==TRIGGER_ADDRESS&&runahead_debug.owner.epoch==expected_epoch&&runahead_debug.owner.domain==program_domain&&
        expected_domain==program_domain,
        "CPU15_CLOSURE_RESET_ENTRY","entry lacks an independently oldest unresolved physical load");
      epoch_live=1;epoch_owner=runahead_debug.owner;entries++;domain_entries++;
    end
    if(runahead_debug.capture)begin
      check(epoch_live&&!capture_seen,"CPU15_CLOSURE_RESET_CHECKPOINT","checkpoint has no unique accepted epoch");
      for(int r=0;r<32;r++)begin
        check(checkpoint_image[r*64+:64]==model.x[r],"CPU15_CLOSURE_RESET_CHECKPOINT","integer checkpoint differs from retired ISA model");
        check(checkpoint_image[2048+r*64+:64]==model.f[r],"CPU15_CLOSURE_RESET_CHECKPOINT","FP checkpoint differs from retired ISA model");
      end
      check(model.x[25]==85&&model.f[1]==85&&model.x[13]==85,
        "CPU15_CLOSURE_RESET_CHECKPOINT_NONZERO","checkpoint lacks actual nonzero integer/FP/memory state");
      saved_image=checkpoint_image;saved_minstret=csrs.minstret;capture_seen=1;captures++;
      if(negative_checkpoint)saved_image[64]=!saved_image[64];
      shadow=new();shadow.reset(model.x,TRIGGER_PC+4,5);
    end
    if(runahead_debug.acknowledged)begin
      check(epoch_live&&capture_seen&&!ack_seen,"CPU15_CLOSURE_RESET_ACK","checkpoint was not acknowledged exactly once");
      ack_seen=1;acknowledgements++;
    end
    if(epoch_live&&capture_seen)begin
      check(architectural_image===saved_image&&csrs.minstret==saved_minstret,
        "CPU15_CLOSURE_RESET_ARCHITECTURAL_HOLD","architectural registers/instruction count changed during exploration/drain");
      check(memory.fabric.model_word(TEMP)==TEMP_INITIAL&&memory.fabric.model_word(OUTPUT_DATA)==0,
        "CPU15_CLOSURE_RESET_STORE_VISIBILITY","exploration changed coherent architectural memory");
    end
    if(warm_reset)for(int n=0;n<WIDTH;n++)check(!allocated[n].valid,
      "CPU15_CLOSURE_RESET_NEW_DISPATCH","new owner dispatched after warm-reset admission stop");
    if(warm_reset&&!warm_completion_seen)begin
      reset_wait_cycles++;
      if(provider_outstanding!=0)begin
        held_reset_cycles++;
        check(core_reset&&!warm_done&&reset_debug.warm_resets==expected_epoch,
          "CPU15_CLOSURE_RESET_EARLY","reset/epoch change abandoned a genuine pending response");
      end
    end
    if(runahead_admit.valid)begin
      owner_record_t record;
      key=owner_key_t'(runahead_admit.owner);
      check(!owners.exists(key),"CPU15_CLOSURE_RESET_TRANSPORT_OWNER","full physical owner reused across warm epochs");
      record='0;record.class_id=runahead_admit.class_id;record.request=runahead_admit.request;owners[key]=record;
      check(runahead_admit.owner.parent.epoch==expected_epoch,
        "CPU15_CLOSURE_RESET_NEW_EPOCH","accepted memory owner retained an earlier reset epoch");
      if(runahead_admit.class_id!=0)begin
        check(epoch_live&&ack_seen&&!warm_reset&&runahead_admit.owner.parent===epoch_owner&&
          runahead_admit.request.kind==MEM_READ&&runahead_admit.request.wstrb==0,
          "CPU15_CLOSURE_RESET_EXPLORATION_ADMISSION","exploration admitted after cancellation or under another owner");
        if(runahead_admit.class_id==1)check(runahead_admit.request.instruction&&
          runahead_admit.request.addr==(shadow.pc&~64'd7),"CPU15_CLOSURE_RESET_FETCH_OWNER","fetch address differs from independent explorer PC");
        else begin
          cpu15_runahead_shadow preview;shadow_event_t expected;
          preview=new shadow;expected=preview.step(32'(image.read(shadow.pc,4)));
          check(expected.prefetched&&expected.address==READ_A&&runahead_admit.request.addr==READ_A&&
            !runahead_admit.request.instruction&&!prefetch_seen,
            "CPU15_CLOSURE_RESET_PREFETCH_OWNER","read does not follow an independently decoded known-address load");
          prefetch_seen=1;prefetch_admissions++;
        end
      end
    end
    if(runahead_send.valid)begin
      mem_req_t wanted,observed;
      key=owner_key_t'(runahead_send.owner);
      check(owners.exists(key)&&!owners[key].sent,"CPU15_CLOSURE_RESET_TRANSPORT_SEND","physical send lacks a unique accepted owner");
      wanted=owners[key].request;wanted.id=0;observed=request;observed.id=0;
      check(req_valid&&req_ready&&wanted===observed,"CPU15_CLOSURE_RESET_TRANSPORT_SEND","physical bytes differ from their queued owner");
      owners[key].sent=1;owners[key].physical_id=request.id;
    end
    if(runahead_response.valid)begin
      key=owner_key_t'(runahead_response.owner);
      if(negative_terminal&&reset_requested&&runahead_response.class_id!=0)owners[key].returned=1;
      check(owners.exists(key)&&owners[key].sent&&!owners[key].returned&&owners[key].class_id==runahead_response.class_id&&
        rsp_valid&&rsp_ready&&response.id==owners[key].physical_id&&response.rdata==runahead_response.response.rdata&&
        response.error==runahead_response.response.error,"CPU15_CLOSURE_RESET_TRANSPORT_RESPONSE","response changed/duplicated/abandoned its physical/full owner");
      owners[key].returned=1;
      if(trace_enabled)$display("CPU15_CLOSURE_RESET_RESPONSE cycle=%0d class=%0d address=%h state=%0d killed=%0d",
        cycles,runahead_response.class_id,owners[key].request.addr,runahead_debug.state,runahead_response.killed);
      if(reset_requested&&phase==1)late_responses++;
      if(runahead_response.class_id==1&&!runahead_response.killed)begin
        check(!fetched.exists(runahead_response.owner.serial),"CPU15_CLOSURE_RESET_FETCH_OWNER","fetch serial reused");
        fetched[runahead_response.owner.serial]=runahead_response.response;
      end
      if(runahead_response.class_id!=0&&warm_reset)check(runahead_response.killed,
        "CPU15_CLOSURE_RESET_CANCEL_OWNER","canceled engine response revived during drainage");
      if(runahead_response.class_id==2&&runahead_response.killed)begin
        check(!response.error&&response.rdata==11,"CPU15_CLOSURE_RESET_GENUINE_RESPONSE","canceled exploratory response changed its coherent value");
        check(!runahead_debug.fill_accepted&&!runahead_debug.fill_rejected,
          "CPU15_CLOSURE_RESET_CANCELED_FILL","canceled response reached the cache-fill interface");
        canceled_prefetches++;
      end
    end
    if(runahead_pseudo.valid)check_pseudo();
    if(runahead_debug.restore)begin
      check(epoch_live&&restore_image===saved_image,
        "CPU15_CLOSURE_RESET_RESTORE","restoration differs from the independent committed checkpoint");
      if(reset_requested&&observed_state!=4)check(runahead_debug.exit_reason==4,
        "CPU15_CLOSURE_RESET_PRIORITY","reset failed to dominate an earlier trigger/cancel reason");
      foreach(owners[k])if(owners[k].class_id!=0)check(owners[k].returned,
        "CPU15_CLOSURE_RESET_RESTORE_DRAIN","restoration abandoned an exploratory physical obligation");
      restore_seen=1;restore_cycle=cycles;restores++;
    end
    if(req_valid&&req_ready)begin
      check(request.id==16'(next_external_id),"CPU15_CLOSURE_RESET_EXTERNAL_TAG","external identity reused/skipped across reset");next_external_id++;
      if(request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;end
      else begin
        check(request.kind==MEM_READ,"CPU15_CLOSURE_RESET_BUS_KIND","unsupported bus operation");physical_reads++;
        if(phase==0&&!request.instruction&&request.addr==TRIGGER_ADDRESS)begin
          check(!trigger_sent,"CPU15_CLOSURE_RESET_TRIGGER_OWNER","original trigger duplicated its physical request");trigger_sent=1;trigger_id=request.id;
        end
      end
    end
    if(rsp_valid&&rsp_ready&&trigger_sent&&response.id==trigger_id)begin
      check(!trigger_returned&&response.rdata==7&&!response.error,
        "CPU15_CLOSURE_RESET_TRIGGER_RESPONSE","trigger returned twice or with incorrect coherent bytes");trigger_returned=1;
    end
    if(reset_sample)begin
      check(reset_requested&&(!capture_seen||restore_seen)&&(!trigger_sent||trigger_returned)&&provider_outstanding==0&&
        !reset_debug.outstanding,"CPU15_CLOSURE_RESET_EARLY","reset asserted before controller and real transport drained");
      foreach(owners[k])check(owners[k].returned,"CPU15_CLOSURE_RESET_EARLY","reset abandoned an accepted full owner");
      local_reset_seen=1;
    end
    #1;
    if(barrier_sample||(warm_sample&&observed_state!=0))for(int n=0;n<WIDTH;n++)check(!retired[n].valid,
      "CPU15_CLOSURE_RESET_RETIREMENT","architectural retirement escaped runahead/reset barrier");
    for(int n=0;n<WIDTH;n++)if(retired[n].valid)begin
      check(phase==0||phase>=3||(phase==1&&observed_state==0),
        "CPU15_CLOSURE_RESET_RETIREMENT","instruction retired during runahead cancellation drainage");
      check_retirement(retired[n]);
      architectural_records++;if(phase<3)begin before_reset_records++;active_round_records++;end else after_reset_records++;
      if(retired[n].fp_write||(retired[n].insn[6:0]==7'h53))fp_records++;
      if(retired[n].trap)begin
        check((phase>=3||(phase==1&&observed_state==0))&&retired[n].pc==finish_pc&&retired[n].cause==3,
          "CPU15_CLOSURE_RESET_FINAL_TRAP","unexpected trap before final fresh execution");if(phase>=3)done=1;
      end
    end
    if(restore_sample)begin
      check(architectural_image===saved_image,"CPU15_CLOSURE_RESET_RESTORE","physical committed image differs after restoration");epoch_live=0;
    end
    if(reset_sample)begin
      expected_domain=0;
      check(policy_domain==0&&policy_control==3,"CPU15_CLOSURE_RESET_POLICY_CLEAR","privileged policy state survived local reset");
      check(architectural_image[2047:0]=='0,"CPU15_CLOSURE_RESET_INTEGER_CLEAR","integer committed state survived reset");
      check(architectural_image[4095:2048]=='0&&csrs.fcsr==0&&csrs.mstatus[14:13]==0,
        "CPU15_CLOSURE_RESET_FP_CLEAR","FP state/status survived reset");
      check(csrs.minstret==0,"CPU15_CLOSURE_RESET_MINSTRET_CLEAR","instruction count survived reset");
    end
    check(policy_domain==expected_domain&&policy_control==3,"CPU15_CLOSURE_RESET_POLICY_ORACLE",
      "committed domain/control differs from independent CSR interpretation");
    if(warm_done&&!warm_completion_seen)begin
      check(local_reset_seen&&reset_debug.warm_resets==expected_epoch+1&&core_reset&&admission_stop&&
        provider_outstanding==0&&provider_accepted==provider_returned,
        "CPU15_CLOSURE_RESET_COMPLETION","reset acknowledgement lacks full drainage and exactly one epoch change");
      check(architectural_image=='0&&csrs.minstret==0,"CPU15_CLOSURE_RESET_COMPLETION","fresh state did not reset at acknowledgement");
      check(memory.fabric.model_word(TEMP)==model.memory.read(TEMP,8)&&
        memory.fabric.model_word(OUTPUT_DATA)==model.memory.read(OUTPUT_DATA,8)&&
        memory.fabric.model_word(TRIGGER_ADDRESS)==7&&memory.fabric.model_word(READ_A)==11&&
        memory.fabric.model_word(DATA+8)==model.memory.read(DATA+8,8),
        "CPU15_CLOSURE_RESET_MEMORY_PRESERVATION","reset erased committed memory or exposed temporary stores");
      warm_completion_seen=1;warm_resets++;
    end
  end
  task automatic request_reset();
    observed_state=int'(runahead_debug.state);reset_occupancy=int'(provider_outstanding);
    reset_exploration_occupancy=int'(runahead_debug.exploration_occupancy);
    check(observed_state==target_state,"CPU15_CLOSURE_RESET_STIMULUS","reset was not applied in the declared controller state");
    if(case_id==0||case_id==6||case_id==8||case_id==9||case_id==10)check(reset_occupancy==0,
      "CPU15_CLOSURE_RESET_STIMULUS","empty-transport case retained a real external response");
    else check(reset_occupancy!=0,"CPU15_CLOSURE_RESET_STIMULUS","pending-transport case had no real external response");
    if(case_id==4||case_id==5)check(prefetch_buffered&&trigger_buffered,
      "CPU15_CLOSURE_RESET_STIMULUS","dual-pending case lacked genuine trigger and prefetch responses");
    $display("CPU15_CLOSURE_RESET_APPLY case=%0d round=%0d state=%0d outstanding=%0d exploration=%0d records=%0d",
      case_id,round_id,observed_state,reset_occupancy,reset_exploration_occupancy,active_round_records);
    observed_states[observed_state]=1;case_hits[case_id]=1;matrix_coverage.sample(case_id);
    pending_at_reset+=64'(reset_occupancy);reset_requested=1;warm_reset=1;warm_cycle=cycles;phase=1;
  endtask
  always @(negedge clk)if(rst_n&&active)begin
    if(memory.fabric.ev.valid&&!memory.fabric.ev.response.error&&memory.fabric.ev.request.kind==MEM_WRITE)begin
      check(memory.fabric.ev.master==0&&authorized_stores.exists(int'(memory.fabric.ev.request.id))&&
        !epoch_live&&!runahead_debug.active&&(!warm_reset||observed_state==0),
        "CPU15_CLOSURE_RESET_COHERENT_STORE","coherent write lacks independently authorized architectural execution");
      authorized_stores.delete(int'(memory.fabric.ev.request.id));coherent_stores++;
    end
    if(phase==0&&!warm_done)begin
      case(case_id)
        0:if(quiescent&&provider_outstanding==0)request_reset();
        1:if(trigger_buffered&&runahead_debug.state==0)request_reset();
        2:if(runahead_debug.state==1)request_reset();
        3:if(runahead_debug.state==2&&ack_seen)request_reset();
        4:if(runahead_debug.state==2&&temporary_seen&&prefetch_seen&&prefetch_buffered)request_reset();
        5:begin
          if(!stop_requested&&runahead_debug.state==2&&prefetch_buffered)begin runahead_enable=0;stop_requested=1;end
          else if(stop_requested&&runahead_debug.state==3)request_reset();
        end
        6,8:begin
          if(!release_requested&&runahead_debug.state==2&&prefetch_buffered)begin
            hold_trigger=0;release_requested=1;
          end else if(release_requested)begin
            if(trigger_returned&&occupied[6:0]==0&&provider_outstanding==1&&
              runahead_debug.adapter_occupancy==1)hold_prefetch=0;
            if(int'(runahead_debug.state)==target_state&&provider_outstanding==0)request_reset();
          end
        end
        7:begin
          if(!stop_requested&&runahead_debug.state==2&&prefetch_buffered)begin
            runahead_enable=0;hold_prefetch=0;stop_requested=1;
          end else if(stop_requested&&runahead_debug.state==4)request_reset();
        end
        9,10:begin
          if(!release_requested&&int'(runahead_debug.state)==target_state&&trigger_buffered)begin
            release_trigger_now=1;release_requested=1;
          end else if(release_requested&&trigger_returned&&int'(runahead_debug.state)==target_state&&provider_outstanding==0)begin
            release_trigger_now=0;request_reset();
          end
        end
        default:check(0,"CPU15_CLOSURE_RESET_CASE","unsupported case");
      endcase
    end
    if(phase==1&&cycles>=warm_cycle+12)hold_prefetch=0;
    if(phase==1&&cycles>=warm_cycle+24)hold_trigger=0;
  end
  task automatic reset_model();
    reference_image=new();
    foreach(memory.fabric.architectural[a])reference_image.bytes[a]=memory.fabric.architectural[a];
    model=new(reference_image,null);model.reset(BASE,0);expected_domain=0;
  endtask
  task automatic prepare_round();
    epoch_live=0;capture_seen=0;ack_seen=0;temporary_seen=0;prefetch_seen=0;restore_seen=0;
    trigger_sent=0;trigger_returned=0;reset_requested=0;local_reset_seen=0;warm_completion_seen=0;
    stop_requested=0;release_requested=0;release_trigger_now=0;active_round_records=0;fetched.delete();
    expected_epoch=64'(round_id);hold_trigger=1;hold_prefetch=1;runahead_enable=1;quiesce=case_id==0;
  endtask
  initial begin
    trace_enabled=$test$plusargs("TRACE");negative_checkpoint=$test$plusargs("NEG_CHECKPOINT");
    negative_terminal=$test$plusargs("NEG_TERMINAL");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    if(!$value$plusargs("CASE=%d",case_id))case_id=4;
    check(case_id>=0&&case_id<=10,"CPU15_CLOSURE_RESET_CASE","unsupported case");
    case(case_id)0,1:target_state=0;2,9:target_state=1;3,4,10:target_state=2;5,6:target_state=3;7,8:target_state=4;default:target_state=-1;endcase
    program_domain=seed==42?16'hffff:16'd17;
    $display("CPU15_CLOSURE_RESET_BEGIN seed=%0d width=%0d case=%0d target_state=%0d domain=%0d",seed,WIDTH,case_id,target_state,program_domain);
    active=0;rst_n=0;warm_reset=0;quiesce=0;commit_ready=0;runahead_enable=1;value_prediction_enable=0;
    hold_trigger=1;hold_prefetch=1;peer_valid=0;peer_request='0;provider_seed=32'(seed);time_value=0;
    phase=0;make_program();
    repeat(5)@(posedge clk);
    @(negedge clk);#1;
    foreach(image.bytes[a])begin memory.fabric.physical[a]=image.bytes[a];memory.fabric.architectural[a]=image.bytes[a];end
    reset_model();memory.fabric.seed=32'(seed);memory.fabric.max_delay=1+32'(seed%3);
    round_id=0;prepare_round();commit_ready=1;active=1;rst_n=1;
    repeat(2)begin
      wait(warm_completion_seen);@(negedge clk);#1;
      check(!epoch_live&&(!capture_seen||restore_seen)&&authorized_stores.num()==0,
        "CPU15_CLOSURE_RESET_ROUND_DRAIN","warm round retained checkpoint/store ownership");
      foreach(owners[k])check(owners[k].returned,"CPU15_CLOSURE_RESET_ROUND_DRAIN","warm round abandoned a transport owner");
      phase=2;round_id++;expected_epoch=64'(round_id);reset_model();
      if(round_id<2)begin prepare_round();warm_reset=0;phase=0;end
    end
    runahead_enable=0;quiesce=0;phase=3;warm_reset=0;hold_trigger=0;hold_prefetch=0;
    wait(done);@(negedge clk);#1;phase=4;quiesce=1;
    wait(quiescent);@(negedge clk);#1;
    check(provider_outstanding==0&&provider_accepted==provider_returned&&authorized_stores.num()==0,
      "CPU15_CLOSURE_RESET_FINAL_DRAIN","fresh execution retained memory obligations");
    foreach(owners[k])check(owners[k].returned,"CPU15_CLOSURE_RESET_FINAL_DRAIN","final full-owner ledger retained an accepted request");
    check(after_reset_records==39&&model.x[5]==7&&model.x[6]==18&&model.x[7]==85&&model.x[8]==11&&
      model.x[12]==85&&model.x[13]==85&&model.f[1]==85&&model.memory.read(OUTPUT_DATA,8)==18&&
      memory.fabric.model_word(OUTPUT_DATA)==18&&model.memory.read(TEMP,8)==85&&memory.fabric.model_word(TEMP)==85&&
      memory.fabric.model_word(DATA+8)==85,
      "CPU15_CLOSURE_RESET_FINAL_ARCHITECTURE","fresh program/physical memory differs from independent RV64 execution");
    check(domain_writes==(case_id==0?1:3)&&domain_entries==((case_id==0||case_id==1)?0:2),
      "CPU15_CLOSURE_RESET_DOMAIN_COVERAGE","missing committed domain write or nonzero-domain runahead entry");
    check(reset_debug.warm_resets==2&&warm_resets==2&&!failed,"CPU15_CLOSURE_RESET_EPOCH_COUNT","warm epoch count incorrect");
    check(case_hits[case_id]&&observed_states[target_state],"CPU15_CLOSURE_RESET_COVERAGE","declared reset state case was not observed");
    if(case_id!=0&&case_id!=6&&case_id!=8&&case_id!=9&&case_id!=10)check(late_responses>=2,
      "CPU15_CLOSURE_RESET_COVERAGE","pending transport matrix failed to observe delayed genuine responses after reset requests");
    active=0;
    $display("CPU15_CLOSURE_RESET_PASS case=%0d resets=%0d cycles=%0d checks=%0d architectural_records=%0d before_records=%0d after_records=%0d physical_reads=%0d physical_writes=%0d coherent_stores=%0d entries=%0d captures=%0d acknowledgements=%0d restores=%0d pseudo=%0d prefetch_admissions=%0d canceled_prefetches=%0d held_reset_cycles=%0d reset_wait_cycles=%0d late_responses=%0d pending_at_reset=%0d state=%0d domain=%0d domain_writes=%0d domain_entries=%0d case_hit=1",
      case_id,warm_resets,cycles,checks,architectural_records,before_reset_records,after_reset_records,physical_reads,physical_writes,
      coherent_stores,entries,captures,acknowledgements,restores,pseudos,prefetch_admissions,canceled_prefetches,held_reset_cycles,
      reset_wait_cycles,late_responses,pending_at_reset,target_state,program_domain,domain_writes,domain_entries);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU15_CLOSURE_RESET_WATCHDOG");end
endmodule
