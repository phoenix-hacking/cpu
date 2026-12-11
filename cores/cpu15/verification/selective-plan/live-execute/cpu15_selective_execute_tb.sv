`timescale 1ns/1ps
// One real wrong-value and dependent-branch profile executes three warm epochs.
// Two real warm resets drain prediction and transport before architectural reset.
// Genuine old responses are replayed while a fresh prediction owner is live.
module cpu15_selective_execute_tb #(parameter int WIDTH=6);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu15_policy_ref_pkg::*;import cpu15_policy_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu15_integration_pkg::*;import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;import cpu15_wave3_ref_pkg::*;import cpu15_policy_active_cov_pkg::*;
  localparam int ENTRIES=16;
  localparam logic[63:0] BASE=64'h80000000,DATA=BASE+64'h4000;
  localparam logic[63:0] TRIGGER_PC=BASE+64'h200,TRIGGER_ADDRESS=DATA;
  localparam logic[63:0] READ_A=DATA+64'h300,TEMP=DATA+64'h400,OUTPUT_DATA=DATA+64'h600;
  localparam logic[63:0] TEMP_INITIAL=64'h1122334455667788;
  bit clk,rst_n,active,done,failed,trace_enabled;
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
  logic [ENTRIES-1:0] plan_valid,plan_head,plan_pure,plan_unsafe,plan_replay,plan_retain;
  logic [ENTRIES-1:0][63:0] plan_token;
  logic [ENTRIES-1:0][2:0] plan_used;
  logic [ENTRIES-1:0][2:0][63:0] plan_sources;
  logic plan_quiet,plan_has_chain,plan_has_independent,plan_selective;
  logic chain1,chain2,independent1,independent2;
  always_comb begin
    plan_quiet=1;chain1=0;chain2=0;independent1=0;independent2=0;
    for(int i=0;i<ENTRIES;i++)begin
      plan_valid[i]=live[i].valid;
      plan_head[i]=live[i].head;
      plan_token[i]=live[i].token;
      plan_used[i]=live[i].uop.source_used;
      plan_sources[i]=live[i].source_token;
      plan_pure[i]=(live[i].uop.kind==OP_ALU||live[i].uop.kind==OP_MDU)&&
        !live[i].uop.serializing&&!live[i].uop.destination_fp&&
        !(|(live[i].uop.source_fp&live[i].uop.source_used));
      plan_unsafe[i]=live[i].uop.fault||live[i].uop.interrupt_taken;
      if(live[i].valid&&!live[i].head&&!live[i].done)plan_quiet=0;
      if(live[i].valid&&live[i].done)begin
        if(live[i].uop.pc==LOAD_PC+4)chain1=1;
        if(live[i].uop.pc==LOAD_PC+8)chain2=1;
        if(live[i].uop.pc==LOAD_PC+12)independent1=1;
        if(live[i].uop.pc==LOAD_PC+16)independent2=1;
      end
    end
  end
  assign plan_has_chain=chain1&&chain2;
  assign plan_has_independent=independent1&&independent2;
  // Passive observation only. Neither the plan nor its masks feed the DUT.
  cpu15_selective_replay_plan #(.N(ENTRIES)) planner(
    .replay_i(prediction_debug.replay_requested),.root_value_mismatch_only_i(actual_seen),
    .quiescent_i(plan_quiet),.competing_redirect_i(1'b0),
    .root_token_i(prediction_debug.owner.token),.valid_i(plan_valid),.head_i(plan_head),
    .pure_integer_i(plan_pure),.unsafe_i(plan_unsafe),.token_i(plan_token),
    .source_used_i(plan_used),.source_token_i(plan_sources),.selective_o(plan_selective),
    .replay_mask_o(plan_replay),.retain_mask_o(plan_retain));
  longint unsigned issue_count[longint unsigned];
  logic [63:0] repaired_tokens[2],independent_tokens[2];
  logic [1:0] repair_retired, independent_retired;
  logic root_retired;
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
  cpu15_selective_policy_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .policy_debug_o(policy_debug),.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(value_prediction_enable),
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
    .memory_capacity_o(),.prediction_enable_i(1'b0),.gshare_i(1'b1),.commit_ready_i(commit_ready),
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
    .release_trigger_now_i(1'b0),.trigger_address_i(TRIGGER_ADDRESS),.prefetch_address_i(READ_A),.seed_i(provider_seed),
    .peer_valid_i(peer_valid),.peer_ready_o(peer_ready),.peer_request_i(peer_request),
    .peer_response_valid_o(peer_rsp_valid),.peer_response_o(peer_response),
    .trigger_buffered_o(trigger_buffered),.prefetch_buffered_o(prefetch_buffered),
    .outstanding_o(provider_outstanding),.accepted_o(provider_accepted),.returned_o(provider_returned),.reordered_o(provider_reordered));
  assign snoop=memory.fabric.ev.valid&&memory.fabric.ev.master==1&&
    memory.fabric.ev.request.kind==MEM_WRITE&&!memory.fabric.ev.response.error;
  assign snoop_address=memory.fabric.ev.request.addr;
  assign coherent_idle=provider_outstanding==0;

  // The oracle tracks only decoded architectural instructions and coherent bytes.
  // Neither warm reset nor replay edits the provider's accepted obligations.
  rv64_memory image,reference_image;
  rv64_model model;
  cpu15_policy_active_coverage coverage;
  localparam logic[63:0] LOAD_PC=BASE+64'h100,OUT=DATA+64;
  typedef bit[343:0] owner_key_t;
  typedef struct packed {
    mem_req_t request;
    logic[15:0] physical_id;
    bit sent,returned;
  } owner_record_t;
  owner_record_t owners[owner_key_t];
  bit predicted_owners[value_prediction_owner_t];
  bit authorized_stores[int unsigned];
  mem_rsp_t saved_responses[$];
  owner_key_t duplicate_fresh_owner;
  value_prediction_owner_t first_prediction,current_prediction;
  logic[63:0] finish_pc,warm_cycle,prediction_cycle,stale_before;
  logic[15:0] current_load_id;
  int seed=1,profile,epoch,phase,next_external_id,duplicate_index,hold_ticks;
  bit prediction_seen,actual_seen,reset_requested,reset_seen,local_reset_seen,load_sent,load_returned;
  bit duplicate_accepted,branch_seen,final_quiet;
  longint unsigned cycles,checks,records,predictions,uses,validations,replays,branches,warm_resets,duplicates;
  longint unsigned stores,completed_profiles,total_owners,reused_owners,case_records,case_predictions,case_uses;
  longint unsigned case_validations,case_replays,case_branches,case_duplicates,epoch_records;

  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s profile=%0d epoch=%0d phase=%0d cycle=%0d %s",id,profile,epoch,phase,cycles,detail);end
  endtask
  function automatic bit[31:0] ld(input int offset,base_register,destination);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'd3<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] sd(input int offset,source,base_register);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
      (32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] cursor);
    image.write(cursor,64'(instruction),4);cursor+=4;
  endtask
  task automatic make_program();
    logic[63:0] cursor;
    image=new();image.write(DATA,7,8);image.write(OUT,0,8);cursor=BASE;
    emit(32'h00004517,cursor);emit(ref_i(3,0,0,7),cursor);emit(ref_i(7,0,0,12),cursor);
    emit(ref_i(17,0,0,13),cursor);emit(32'h7c169073,cursor); // CSRRW machine label17.
    emit(sd(0,12,10),cursor);emit(32'h0ff0000f,cursor);
    repeat(3)emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    if(profile==1)emit(ref_i(9,0,0,12),cursor);
    emit(sd(0,12,10),cursor);emit(32'h0ff0000f,cursor);
    emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(sd(64,6,10),cursor);finish_pc=cursor;emit(32'h00100073,cursor);
    cursor=LOAD_PC;emit(ld(0,10,5),cursor);
    emit(ref_r(0,7,5,0,6),cursor); // direct producer dependence
    emit(ref_i(3,6,0,16),cursor); // transitive dependence
    emit(ref_i(41,0,0,20),cursor); // independent chain
    emit(ref_i(1,20,0,21),cursor);
    repeat(24)emit(32'h00000013,cursor);
    emit(32'h00008067,cursor);
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!prediction_debug.active&&!expected.trap&&expected.mem_valid&&expected.mem_write&&
      expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&expected.mem_wdata==observed.wdata,
      "CPU15_ACTIVE_STORE_ORACLE","physical write differs from next independently decoded architectural store or bypasses validation");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_ACTIVE_STORE_OWNER","physical store ID reused");
    authorized_stores[int'(observed.id)]=1;stores++;
  endtask
  task automatic restart_oracle();
    reference_image=new();
    foreach(memory.fabric.architectural[a])reference_image.bytes[a]=memory.fabric.architectural[a];
    model=new(reference_image,null);model.reset(BASE,0);
    epoch_records=0;prediction_seen=0;actual_seen=0;reset_requested=0;reset_seen=0;local_reset_seen=0;
    load_sent=0;load_returned=0;duplicate_accepted=0;branch_seen=0;duplicate_index=0;
    hold_trigger=0;hold_prefetch=0;hold_ticks=0;prediction_cycle=0;warm_cycle=0;done=0;
    inject_duplicate=0;phase=0;current_prediction='0;
    issue_count.delete();repaired_tokens='{default:0};independent_tokens='{default:0};repair_retired=0;independent_retired=0;root_retired=0;
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    bit reset_sample;
    value_prediction_debug_t observed;
    owner_key_t key;
    observed=prediction_debug;reset_sample=!core_reset;
    cycles++;time_value++;model.tick(time_value,12'b0);
    for(int port=0;port<FU_COUNT;port++)if(issues[port].valid&&issue_ready[port])
      begin
        issue_count[issues[port].token]++;
        if(branch_seen&&issues[port].token==repaired_tokens[0])
          check(issues[port].operand[0]==64'd9,"CPU15_SELECTIVE_EXECUTE_DIRECT_OPERAND",
            "reissued dependent did not recapture the corrected load operand");
        if(branch_seen&&issues[port].token==repaired_tokens[1])
          check(issues[port].operand[0]==64'd12,"CPU15_SELECTIVE_EXECUTE_TRANSITIVE_OPERAND",
            "reissued transitive dependent did not recapture the corrected intermediate operand");
      end
    check(cycles<60000,"CPU15_ACTIVE_TIMEOUT","prediction, warm drainage or final execution failed to progress");
    check(!runahead_debug.active&&!runahead_debug.entry&&!runahead_pseudo.valid,
      "CPU15_ACTIVE_ADMISSION_EXCLUSION","active value prediction admitted runahead");coverage.note(25);
    if(core_reset&&!reset_seen)begin
      check(policy_debug.label==12'(model.policy_label)&&policy_debug.control==2'(model.policy_control),
        "CPU15_ACTIVE_POLICY_STATE","policy differs from retired architectural model");
    end
    if(warm_reset&&hold_trigger&&trigger_buffered)begin
      check(core_reset&&!warm_done&&reset_debug.warm_resets==64'(epoch)&&reset_debug.outstanding,
        "CPU15_ACTIVE_EARLY_RESET","warm reset discarded an unresolved true predicted-load owner");coverage.note(3);
    end
    if(observed.admitted)begin
      check(!prediction_seen&&observed.pc==LOAD_PC&&model.pc==LOAD_PC&&observed.predicted_value==7&&
        observed.confidence==2&&observed.owner.epoch==64'(epoch)&&observed.owner.domain==16'h3011&&
        observed.owner.hart==0&&observed.owner.token==observed.owner.generation,
        "CPU15_ACTIVE_PREDICTION_OWNER","prediction lacks independent trained value/domain/current warm epoch");
      check(!predicted_owners.exists(observed.owner),"CPU15_ACTIVE_PREDICTION_OWNER","full prediction identity reused");
      predicted_owners[observed.owner]=1;current_prediction=observed.owner;
      if(epoch==0)first_prediction=observed.owner;
      else begin
        check(observed.owner.epoch!=first_prediction.epoch,
          "CPU15_ACTIVE_REUSED_LOCAL_IDENTITY","post-warm prediction retained the original epoch");
        // Variable transport timing can change wrong-path allocation depth.
        // Count exact local tuple reuse only when observed; the archived two-seed
        // campaign separately requires four real instances of this stronger case.
        if(observed.owner.token==first_prediction.token&&observed.owner.generation==first_prediction.generation&&
          observed.owner.physical==first_prediction.physical)reused_owners++;
        coverage.note(8);
      end
      prediction_seen=1;prediction_cycle=cycles;predictions++;case_predictions++;coverage.note(0);coverage.note(2);
    end
    for(int q=0;q<ENTRIES;q++)for(int src=0;src<3;src++)if(prediction_use[q][src].valid)begin
      check(observed.active&&prediction_use[q][src].owner==current_prediction&&
        prediction_use[q][src].consumer_token>current_prediction.token&&prediction_use[q][src].value==7,
        "CPU15_ACTIVE_DEPENDENT_OWNER","actual consumer used another or non-older prediction owner");
      uses++;case_uses++;coverage.note(1);
    end
    if(observed.actual_validated)begin
      check(prediction_seen&&!actual_seen&&observed.owner==current_prediction&&
        observed.actual_value==(profile==0?64'd7:64'd9)&&observed.actual_match==(profile==0),
        "CPU15_ACTIVE_VALUE_ORACLE","real validation differs from the independently stored coherent value");
      $display("CPU15_AGE_VALIDATION epoch=%0d cycle=%0d token=%0d",epoch,cycles,observed.owner.token);
      actual_seen=1;validations++;case_validations++;
      if(epoch<2&&warm_reset)begin
        check(warm_reset&&reset_requested,"CPU15_ACTIVE_RESET_VALUE_COINCIDENCE","validation missed active warm drainage");
        coverage.note(profile==0?4:5);
      end
    end
    if(observed.replay_requested&&!dut.backend.selective_wait)begin
      logic [ENTRIES-1:0] expected,expected_retain;
      $display("CPU15_SELECTIVE_EXECUTE_PRECONDITION value=%0d root_ready=%0d settled=%0d plan=%0d context=%0d",
        dut.backend.repair_value_safe,dut.backend.repair_root_ready,dut.backend.repair_settled,
        dut.backend.repair_plan,dut.backend.selective_context_ok_i);
      expected='0;
      for(int i=0;i<ENTRIES;i++)
        if(live[i].valid&&(live[i].uop.pc==LOAD_PC||live[i].uop.pc==LOAD_PC+4||live[i].uop.pc==LOAD_PC+8))
          expected[i]=1;
      expected_retain=plan_valid&~expected;
      check(plan_selective&&plan_quiet&&plan_has_chain&&plan_has_independent&&
        plan_replay==expected&&plan_retain==expected_retain&&$countones(expected)==3&&
        $countones(expected_retain)>=2&&observed.replay_accepted&&dut.backend.selective_fire&&
        dut.backend.repair_mask==expected&&dut.backend.repair_retain==expected_retain&&!recover_valid,
        "CPU15_SELECTIVE_LIVE_MASK","passive plan differs from direct/transitive PC oracle or no fresh completed work");
      for(int i=0;i<ENTRIES;i++)if(live[i].valid)begin
        if(live[i].uop.pc==LOAD_PC+4)repaired_tokens[0]=live[i].token;
        if(live[i].uop.pc==LOAD_PC+8)repaired_tokens[1]=live[i].token;
        if(live[i].uop.pc==LOAD_PC+12)independent_tokens[0]=live[i].token;
        if(live[i].uop.pc==LOAD_PC+16)independent_tokens[1]=live[i].token;
      end
      $display("CPU15_SELECTIVE_EXECUTE_MASK cycle=%0d root=%0d replay_count=%0d retain_count=%0d",
        cycles,current_prediction.token,$countones(plan_replay),$countones(plan_retain));
      branch_seen=1;branches++;case_branches++;coverage.note(7);
    end
    if(dut.backend.selective_wait)begin
      for(int l=0;l<WIDTH;l++)check(!retired[l].valid,
        "CPU15_SELECTIVE_WAIT_NO_RETIRE","retirement escaped bounded repair wait");
      check(!recover_valid,"CPU15_SELECTIVE_WAIT_NO_REDIRECT","repair wait exposed global redirect");
      $display("CPU15_SELECTIVE_EXECUTE_WAIT cycle=%0d deferral=%0d",cycles,dut.backend.repair_deferral_q);
    end
    if(observed.replay_accepted)begin
      check(profile==1&&actual_seen&&!recover_valid&&dut.backend.selective_fire,
        "CPU15_ACTIVE_VALUE_PRIORITY","value failure did not restart the older true producer with inclusive age priority");
      replays++;case_replays++;
      if(epoch<2&&warm_reset)begin check(warm_reset,"CPU15_ACTIVE_REPLAY_RESET_COINCIDENCE","replay escaped declared warm interval");coverage.note(6);end
    end
    if(runahead_admit.valid)begin
      owner_record_t record;
      key=owner_key_t'(runahead_admit.owner);
      check(!owners.exists(key)&&runahead_admit.class_id==0&&runahead_admit.owner.parent.epoch==64'(epoch),
        "CPU15_ACTIVE_TRANSPORT_OWNER","full transport identity reused or belongs to another warm epoch");
      record='0;record.request=runahead_admit.request;owners[key]=record;
    end
    if(runahead_send.valid)begin
      mem_req_t wanted,actual;
      key=owner_key_t'(runahead_send.owner);
      check(owners.exists(key)&&!owners[key].sent,"CPU15_ACTIVE_TRANSPORT_SEND","physical send lacks unique admitted owner");
      wanted=owners[key].request;wanted.id=0;actual=request;actual.id=0;
      check(req_valid&&req_ready&&wanted===actual,"CPU15_ACTIVE_TRANSPORT_SEND","request bytes changed between owner admission and physical send");
      owners[key].sent=1;owners[key].physical_id=request.id;
    end
    if(runahead_response.valid)begin
      key=owner_key_t'(runahead_response.owner);
      check(!inject_duplicate&&owners.exists(key)&&owners[key].sent&&!owners[key].returned&&
        response.id==owners[key].physical_id&&rsp_valid&&rsp_ready&&response.rdata==runahead_response.response.rdata,
        "CPU15_ACTIVE_TRANSPORT_RESPONSE","response resurrected an old, duplicated or incorrect physical owner");
      owners[key].returned=1;
      if(key==duplicate_fresh_owner&&epoch>0)coverage.note(15);
    end
    if(req_valid&&req_ready)begin
      check(request.id==16'(next_external_id),"CPU15_ACTIVE_EXTERNAL_TAG","physical tag reused across warm epochs");next_external_id++;
      if(request.kind==MEM_WRITE)authorize_store(request);
      else begin
        check(request.kind==MEM_READ,"CPU15_ACTIVE_BUS_KIND","unexpected physical operation");
        if(!request.instruction&&request.addr==DATA&&model.x[5]==7)begin
          check(!load_sent,"CPU15_ACTIVE_LOAD_OWNER","multiple physical fourth-load owners before recovery");
          load_sent=1;current_load_id=request.id;hold_trigger=1;
        end
      end
    end
    if(rsp_valid&&rsp_ready&&!inject_duplicate&&load_sent&&response.id==current_load_id)begin
      check(!load_returned&&response.rdata==(profile==0?64'd7:64'd9)&&!response.error,
        "CPU15_ACTIVE_GENUINE_RETURN","held true-load response lost its accepted ID or coherent bytes");
      load_returned=1;
      if(epoch<2&&warm_reset)saved_responses.push_back(response);
    end
    if(inject_duplicate&&rsp_valid&&rsp_ready)begin
      check(observed.active&&prediction_seen&&!actual_seen&&response===saved_responses[duplicate_index]&&
        owners.exists(duplicate_fresh_owner)&&owners[duplicate_fresh_owner].sent&&!owners[duplicate_fresh_owner].returned&&
        owners[duplicate_fresh_owner].physical_id==current_load_id&&response.id!=current_load_id&&
        !runahead_response.valid&&!observed.actual_validated&&!observed.replay_accepted,
        "CPU15_ACTIVE_STALE_OWNER","pre-reset duplicate altered a live fresh prediction/transport owner");
      duplicate_accepted=1;stale_before=reset_debug.stale;coverage.note(12);
      if(epoch==2&&duplicate_index==0)coverage.note(14);
    end
    if(reset_sample)begin
      check(reset_requested&&actual_seen&&load_returned&&provider_outstanding==0&&
        provider_accepted==provider_returned&&!observed.active&&!reset_debug.outstanding,
        "CPU15_ACTIVE_RESET_DRAIN","local reset abandoned a predicted value or physical response");
      foreach(owners[k])check(owners[k].returned,"CPU15_ACTIVE_RESET_DRAIN","full owner ledger still live at local reset");
      local_reset_seen=1;coverage.note(10);
    end
    #1;
    if(inject_duplicate&&duplicate_accepted)begin
      check(reset_debug.stale==stale_before+1&&prediction_debug.active&&prediction_debug.owner==current_prediction&&
        !owners[duplicate_fresh_owner].returned&&reset_debug.outstanding,
        "CPU15_ACTIVE_STALE_ACCOUNTING","stale response failed exact rejection or damaged live owner");coverage.note(13);
    end
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      string difference;
      if(branch_seen)begin
        for(int n=0;n<2;n++)begin
          if(retired_token[lane]==repaired_tokens[n])repair_retired[n]=1;
          if(retired_token[lane]==independent_tokens[n])independent_retired[n]=1;
        end
        if(retired_token[lane]==current_prediction.token)
          root_retired=(retired[lane].pc==LOAD_PC&&retired[lane].rd_data==64'd9);
      end
      difference=model.check(retired[lane]);check(difference=="","CPU15_ACTIVE_ARCHITECTURE",difference);
      records++;case_records++;epoch_records++;

      if(trace_enabled)$display("CPU15_ACTIVE_TRACE profile=%0d epoch=%0d cycle=%0d pc=%h insn=%h rd=%0d value=%0d warm=%0d",profile,epoch,cycles,retired[lane].pc,retired[lane].insn,retired[lane].rd,retired[lane].rd_data,warm_reset);
      if(retired[lane].trap)begin
        check(retired[lane].pc==finish_pc&&retired[lane].cause==3,"CPU15_ACTIVE_FINAL_TRAP","unexpected architectural trap");
        done=1;
      end
    end
    if(reset_sample)begin
      check(architectural_image=='0&&csrs.minstret==0&&csrs.fcsr==0,
        "CPU15_ACTIVE_STORAGE_CLEAR","actual integer/FP/CSR state retained stale warm-epoch state");coverage.note(9);
      check(policy_debug.label==0&&policy_debug.control==3,
        "CPU15_ACTIVE_POLICY_RESET","actual retired policy label survived warm reset");coverage.note(11);
    end
    if(warm_done&&!reset_seen)begin
      check(local_reset_seen&&reset_debug.warm_resets==64'(epoch+1)&&core_reset&&admission_stop&&
        provider_outstanding==0&&provider_accepted==provider_returned&&
        memory.fabric.model_word(DATA)==(profile==0?64'd7:64'd9),
        "CPU15_ACTIVE_WARM_COMPLETE","warm epoch advanced without drained owners and preserved architectural memory");
      check(policy_debug.label==0&&policy_debug.control==3&&architectural_image=='0,
        "CPU15_ACTIVE_POLICY_RESET","warm completion did not expose reset policy and architecture");
      reset_seen=1;warm_resets++;coverage.note(epoch==0?20:21);
    end
  end

  always @(negedge clk)if(rst_n&&active)begin
    if(memory.fabric.ev.valid&&!memory.fabric.ev.response.error&&memory.fabric.ev.request.kind==MEM_WRITE)begin
      check(memory.fabric.ev.master==0&&authorized_stores.exists(int'(memory.fabric.ev.request.id)),
        "CPU15_ACTIVE_COHERENT_STORE","coherent memory changed without independent architectural store authorization");
      authorized_stores.delete(int'(memory.fabric.ev.request.id));coverage.note(17);
    end
    if(inject_duplicate&&duplicate_accepted)begin
      inject_duplicate=0;duplicate_accepted=0;duplicate_index++;duplicates++;case_duplicates++;
    end else if(prediction_seen&&!actual_seen&&load_sent&&trigger_buffered&&
                duplicate_index<epoch&&!inject_duplicate&&!provider_rsp_valid)begin
      bit found;request_owner_t decoded;
      found=0;
      foreach(owners[k])begin
        decoded=request_owner_t'(k);
        if(owners[k].sent&&!owners[k].returned&&owners[k].physical_id==current_load_id&&decoded.parent.epoch==64'(epoch))begin
          found=1;duplicate_fresh_owner=k;
        end
      end
      check(found&&saved_responses.size()>=epoch,"CPU15_ACTIVE_DUPLICATE_STIMULUS","no genuine prior response and live current predicted-load owner");
      old_trigger_response=saved_responses[duplicate_index];inject_duplicate=1;
    end
    if(phase==0&&prediction_seen&&trigger_buffered&&duplicate_index==epoch&&
      cycles>=prediction_cycle+16&&plan_quiet&&plan_has_chain&&plan_has_independent&&(!inject_duplicate))begin
      check(prediction_debug.active&&!actual_seen&&load_sent&&!load_returned,
        "CPU15_ACTIVE_RESET_STIMULUS","warm reset did not target an unresolved actual prediction");
      hold_trigger=0;phase=2;
    end
    if(phase==1&&cycles>=warm_cycle+16)hold_trigger=0;
  end

  task automatic run_profile(input int which);
    @(negedge clk);active=0;rst_n=0;profile=which;epoch=0;warm_reset=0;quiesce=0;
    commit_ready=0;value_prediction_enable=1;runahead_enable=1;peer_valid=0;peer_request='0;
    time_value=0;provider_seed=32'(seed+profile);next_external_id=0;first_prediction='0;duplicate_fresh_owner='0;
    case_records=0;case_predictions=0;case_uses=0;case_validations=0;case_replays=0;case_branches=0;case_duplicates=0;
    owners.delete();predicted_owners.delete();authorized_stores.delete();saved_responses.delete();make_program();
    repeat(5)@(posedge clk);@(negedge clk);#1;
    memory.fabric.physical.delete();memory.fabric.architectural.delete();
    foreach(image.bytes[a])begin memory.fabric.physical[a]=image.bytes[a];memory.fabric.architectural[a]=image.bytes[a];end
    memory.fabric.seed=32'(seed+profile);memory.fabric.max_delay=1+32'((seed+profile)%3);restart_oracle();
    rst_n=1;active=1;commit_ready=1;coverage.note(profile==0?18:19);
    wait(done);@(negedge clk);#1;quiesce=1;
    wait(quiescent);@(negedge clk);#1;
    foreach(owners[k])check(owners[k].returned,"CPU15_ACTIVE_FINAL_DRAIN","accepted owner did not return");
    check(provider_outstanding==0&&provider_accepted==provider_returned&&authorized_stores.num()==0&&
      reset_debug.warm_resets==0&&reset_debug.stale==0&&saved_responses.size()==0&&
      case_predictions==1&&case_validations==1&&case_replays==1&&case_uses>=1&&case_duplicates==0&&case_branches==1,
      "CPU15_ACTIVE_FINAL_INVENTORY","repeated reset/validation/duplicate product incomplete");
    check(model.x[5]==(profile==0?64'd7:64'd9)&&model.x[6]==(profile==0?64'd10:64'd12)&&model.x[16]==15&&model.x[20]==41&&model.x[21]==42&&model.x[19]==0&&
      model.memory.read(OUT,8)==model.x[6]&&memory.fabric.model_word(OUT)==model.x[6]&&model.policy_label==17,
      "CPU15_ACTIVE_FINAL_ARCHITECTURE","restarted final architecture differs from independently executed coherent program");
    check(root_retired&&(&repair_retired)&&(&independent_retired),
      "CPU15_SELECTIVE_EXECUTE_RETIRE_OWNERS","original repaired, root or retained owner did not retire");
    for(int n=0;n<2;n++)begin
      check(repaired_tokens[n]!=0&&independent_tokens[n]!=0&&
        issue_count[repaired_tokens[n]]==2&&issue_count[independent_tokens[n]]==1,
        "CPU15_SELECTIVE_EXECUTE_ISSUE_COUNTS","repaired owner was not reissued or retained owner was reissued");
      $display("CPU15_SELECTIVE_EXECUTE_ISSUE repaired=%0d kept=%0d reissued=%0d kept_issues=%0d",
        repaired_tokens[n],independent_tokens[n],issue_count[repaired_tokens[n]],issue_count[independent_tokens[n]]);
    end
    coverage.note(16);coverage.note(22);completed_profiles++;total_owners+=64'(owners.num());
    $display("CPU15_SELECTIVE_EXECUTE_CASE profile=%0d records=%0d predictions=%0d uses=%0d validations=%0d replays=%0d branches=%0d duplicates=%0d owners=%0d warm_resets=0 epochs=1",profile,case_records,case_predictions,case_uses,case_validations,case_replays,case_branches,case_duplicates,owners.num());
    active=0;
  endtask
  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_SELECTIVE_EXECUTE_BEGIN seed=%0d width=%0d profiles=1 epochs=1",seed,WIDTH);
    run_profile(1);
    coverage.note(23);
    check(!failed&&completed_profiles==1&&branches==1,
      "CPU15_ACTIVE_COVERAGE","unobserved declared active-prediction recovery event");
    $display("CPU15_SELECTIVE_EXECUTE_PASS cases=%0d cycles=%0d checks=%0d records=%0d predictions=%0d uses=%0d validations=%0d replays=%0d branches=%0d warm_resets=%0d duplicate_responses=%0d owners=%0d reused_owners=%0d stores=%0d coverage_hit=%0d coverage_defined=%0d",completed_profiles,cycles,checks,records,predictions,uses,validations,replays,branches,warm_resets,duplicates,total_owners,reused_owners,stores,coverage.hits(),ACTIVE_POINTS);
    $finish;
  end
  initial begin #30000000;$fatal(1,"CPU15_ACTIVE_WATCHDOG");end
endmodule
