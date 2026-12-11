`timescale 1ns/1ps
// Actual privileged/control instructions, coherent fabric and independent retirement oracle.
module cpu15_policy_uvm_fixture #(parameter int WIDTH=6,ENTRIES=16)(cpu15_policy_uvm_if controls);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu15_policy_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_policy_cov_pkg::*; import cpu15_policy_pkg::*;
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

  logic runahead_enable;
  runahead_debug_t runahead_debug;
  pseudo_event_t runahead_pseudo;
  logic[4095:0] checkpoint_image,restore_image,architectural_image;
  transport_event_t runahead_admit,runahead_send,runahead_response;
  policy_debug_t policy_debug; cpu15_policy_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .policy_debug_o(policy_debug),.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(runahead_enable),.runahead_debug_o(runahead_debug),.runahead_pseudo_o(runahead_pseudo),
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
    .retire_o(retired),.retire_token_o(retired_token),.csr_state_o(csrs),.halted_o(),.debug_o(),
    .allocation_o(allocated),.live_o(live),.issue_o(issues),.issue_ready_o(issue_ready),
    .result_o(results),.result_ready_o(result_ready),.memory_result_o(memory_result),.memory_result_ready_o(memory_result_ready),
    .memory_issue_o(),.memory_token_o(),.memory_event_o(memory_event),.memory_completion_o(memory_completion),
    .memory_replay_o(memory_replay),.memory_translation_o(memory_translation),.memory_debug_o(memory_debug),
    .recover_valid_o(recover_valid),.recover_pc_o(recover_pc),.recover_token_o(recover_token),.recover_inclusive_o(recover_inclusive),
    .predictor_debug_o(),.frontend_debug_o(),.front_event_o(),.fusion_issue_o(),.fusion_issue_ready_o(),
    .fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(),.opcache_debug_o(),.opcache_events_o(),
    .fused_operations_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());


  cpu11_serial_fabric_model fabric(
    .clk,.rst_n,.core_valid(req_valid),.core_ready(req_ready),.core_req(request),
    .core_rsp_valid(fabric_rsp_valid),.core_rsp_ready(fabric_rsp_ready),.core_rsp(fabric_response),
    .peer_valid,.peer_ready,.peer_req(peer_request),.peer_rsp_valid,.peer_rsp_ready(1'b1),.peer_rsp(peer_response),
    .core_reservation_clear(reservation_clear));
  assign snoop=1'b0;assign snoop_address=0;
  logic hold_response;
  assign rsp_valid=fabric_rsp_valid&&!hold_response;
  assign fabric_rsp_ready=rsp_ready&&!hold_response;
  assign response=fabric_response;
  rv64_memory image,reference_image;
  rv64_model model;
  cpu15_policy_coverage coverage;
  localparam int CASES=10;
  localparam logic[63:0] LOWER_PC=BASE+64'h800,HANDLER_PC=BASE+64'h900;
  logic[63:0] finish_pc,stall_pc;
  int seed=1,profile,case_id,hold_ticks,trace_index,stall_ticks;
  bit history_valid,stall_seen;
  int history_confidence;
  logic[63:0] history_value;
  logic[15:0] history_domain;
  longint unsigned case_cycles,case_checks,case_records,case_trains,case_predictions,case_uses;
  longint unsigned case_writes,case_readonly,case_loads,case_stores,case_data_reads,case_denied,case_stall_cycles;
  longint unsigned cycles,checks,records,comparisons,predictions,uses,trains,writes,denied,completed_cases;
  bit authorized_stores[int unsigned];
  task automatic check(input bit good,input string id,input string detail);
    checks++;case_checks++;
    if(!good)begin failed=1;$fatal(1,"%s case=%0d cycle=%0d %s",id,case_id,case_cycles,detail);end
  endtask
  function automatic bit[31:0] load64(input int offset,base_register,destination);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'd3<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] store64(input int offset,source,base_register);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
           (32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] csr(input int address,source,form,destination);
    return (32'(address)<<20)|(32'(source)<<15)|(32'(form)<<12)|(32'(destination)<<7)|32'h73;
  endfunction
  function automatic logic[15:0] expected_domain();
    logic[1:0] mode;
    mode=model.state.privilege;
    if(mode==PRIV_M&&model.state.mstatus[17])mode=model.state.mstatus[12:11];
    return {2'b00,mode,12'(model.policy_label)};
  endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] cursor);
    image.write(cursor,64'(instruction),4);cursor+=4;
  endtask
  task automatic set_csr(input int address,value,inout logic[63:0] cursor);
    emit(ref_i(value,0,0,13),cursor);emit(csr(address,13,1,0),cursor);
  endtask
  task automatic grant_pmp(inout logic[63:0] cursor);
    set_csr('h3b0,-1,cursor);set_csr('h3a0,31,cursor);
  endtask
  task automatic set_address(input int address,input logic[63:0] destination,inout logic[63:0] cursor);
    logic signed[63:0] delta,upper;
    delta=$signed(destination-cursor);upper=(delta+64'sd2048)>>>12;
    emit((32'(upper)<<12)|(32'd13<<7)|32'h17,cursor);
    emit(ref_i(int'(delta-(upper<<<12)),13,0,13),cursor);emit(csr(address,13,1,0),cursor);
  endtask
  task automatic train_block(inout logic[63:0] cursor);
    repeat(3)emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(store64(0,12,10),cursor);emit(32'h0ff0000f,cursor);emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
  endtask
  task automatic make_program();
    logic[63:0] cursor;
    image=new();image.write(DATA,7,8);cursor=BASE;stall_pc=0;
    emit(32'h00004517,cursor);emit(ref_i(3,0,0,7),cursor);emit(ref_i(7,0,0,12),cursor);
    case(profile)
      0:begin
        emit(ref_i(2,0,0,13),cursor);stall_pc=cursor;emit(csr('h7c0,13,1,5),cursor);
        emit(csr('h7c0,0,2,6),cursor);emit(csr('h7c0,0,3,8),cursor);
        emit(ref_i(1,0,0,13),cursor);emit(csr('h7c0,13,2,9),cursor);emit(csr('h7c0,13,3,10),cursor);
        emit(csr('h7c0,3,5,11),cursor);emit(csr('h7c0,1,6,14),cursor);emit(csr('h7c0,2,7,15),cursor);
        emit(csr('h7c0,0,5,0),cursor);emit(csr('h7c0,0,6,16),cursor);emit(csr('h7c0,0,7,17),cursor);
        emit(ref_i(0,0,0,13),cursor);emit(csr('h7c0,13,2,18),cursor);
        set_csr('h7c1,-1,cursor);emit(csr('h7c1,1,7,19),cursor);emit(csr('h7c1,1,6,20),cursor);
        emit(csr('h7c1,17,5,21),cursor);emit(csr('h7c0,12,1,22),cursor);
      end
      1:begin
        set_csr('h7c1,1,cursor);train_block(cursor);set_csr('h7c1,16,cursor);train_block(cursor);
        set_csr('h7c1,1,cursor);train_block(cursor);
      end
      2,8:begin
        train_block(cursor);set_csr('h7c0,2,cursor);train_block(cursor);set_csr('h7c0,3,cursor);train_block(cursor);
      end
      3,4,5,6:begin
        grant_pmp(cursor);set_csr('h7c1,17,cursor);set_csr('h7c0,1,cursor);
        set_address('h305,HANDLER_PC,cursor);set_address('h341,LOWER_PC,cursor);
        if(profile>=5)begin emit(32'h000016b7,cursor);emit(ref_i(-2048,13,0,13),cursor);end
        else emit(ref_i(0,0,0,13),cursor);
        emit(csr('h300,13,1,0),cursor);emit(32'h30200073,cursor);cursor=LOWER_PC;
        if(profile inside {3,5})emit(csr('h7c0,0,2,5),cursor);else emit(csr('h7c1,12,1,0),cursor);
        cursor=HANDLER_PC;emit(csr('h7c0,0,2,23),cursor);emit(csr('h7c1,0,2,24),cursor);
      end
      7:begin
        grant_pmp(cursor);emit(32'h000206b7,cursor);emit(csr('h300,13,1,0),cursor);
        train_block(cursor);emit(csr('h300,0,1,0),cursor);train_block(cursor);
      end
      9:begin set_csr('h7c1,-1,cursor);train_block(cursor);end
      default:$fatal(1,"CPU15_POLICY_PROFILE");
    endcase
    finish_pc=cursor;emit(32'h00100073,cursor);
    cursor=LOAD_PC;emit(load64(0,10,5),cursor);emit(ref_r(0,7,5,0,6),cursor);emit(32'h00008067,cursor);
  endtask
  task automatic policy_state_check(input string id);
    check(policy_debug.control==2'(model.policy_control)&&policy_debug.label==12'(model.policy_label),
      id,"public policy state differs from independently retired CSR state");
    check(policy_debug.domain==expected_domain()&&policy_debug.domain!=16'hffff,
      "CPU15_POLICY_DOMAIN","domain differs from architectural privilege, MPRV and software label");
    check(policy_debug.value_enable==(value_prediction_enable&&model.policy_control[0])&&
      policy_debug.runahead_enable==(runahead_enable&&model.policy_control[1]),
      "CPU15_POLICY_HARD_CAP","effective enable differs from software bit and external cap");
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&
      expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&observed.size==3,
      "CPU15_POLICY_STORE_AUTHORIZATION","physical store differs from independent next architectural instruction");
    check(expected.mem_wdata==observed.wdata&&!prediction_debug.active,
      "CPU15_POLICY_STORE_AUTHORIZATION","unvalidated or incorrectly valued physical store");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_POLICY_STORE_IDENTITY","duplicate physical store");
    authorized_stores[int'(observed.id)]=1;case_stores++;
  endtask
  always @(posedge clk)if(rst_n&&active)begin : monitor
    value_prediction_debug_t observed_debug;
    policy_debug_t observed_policy;
    int eligible_retired,committed_writes;
    bit lookup_expected;
    observed_debug=prediction_debug;observed_policy=policy_debug;
    controls.policy_before=policy_debug;controls.store_accepted=req_valid&&req_ready&&request.kind==MEM_WRITE;
    controls.store_request=request;controls.prediction_admitted=int'(prediction_debug.admitted);
    controls.prediction_uses=0;
    for(int e=0;e<ENTRIES;e++)for(int source=0;source<3;source++)
      if(prediction_use[e][source].valid)controls.prediction_uses++;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<30000,"CPU15_POLICY_TIMEOUT","architectural program did not complete");
    policy_state_check("CPU15_POLICY_STATE_BEFORE_RETIREMENT");
    check(!runahead_debug.entry&&!runahead_pseudo.valid,"CPU15_POLICY_UNREQUESTED_RUNAHEAD","RA cap is disabled in control campaign");
    if(!policy_debug.value_enable)check(!observed_debug.admitted&&!observed_debug.trained,
      "CPU15_POLICY_DISABLED_ACTIVITY","disabled predictor admitted or trained");
    if(observed_debug.pc==LOAD_PC)begin
      lookup_expected=policy_debug.value_enable&&history_valid&&history_domain==expected_domain();
      check(observed_debug.lookup_hit==lookup_expected,"CPU15_POLICY_LOOKUP_HISTORY",
        "same-PC lookup disagrees with independent committed/flushed domain history");
      if(lookup_expected)check(observed_debug.confidence==2'(history_confidence),
        "CPU15_POLICY_CONFIDENCE","confidence disagrees with independent committed history");
    end
    if(observed_debug.admitted)begin
      check(policy_debug.value_enable&&observed_debug.pc==LOAD_PC&&history_valid&&history_confidence>=2&&
        observed_debug.predicted_value==history_value&&observed_debug.confidence==2'(history_confidence),
        "CPU15_POLICY_COMMITTED_HISTORY","prediction differs from independent committed and flushed history");
      check(observed_debug.owner.domain==expected_domain()&&observed_debug.owner.hart==0,
        "CPU15_POLICY_OWNER","head prediction owner is not current architectural domain");
      predictions++;case_predictions++;coverage.note_mechanism(8);
      if(profile==1)coverage.note_mechanism(9);
      if(profile==7&&expected_domain()==0)coverage.note_mechanism(5);
      if(profile==2&&case_loads>=8)coverage.note_mechanism(6);
    end
    for(int e=0;e<ENTRIES;e++)for(int source=0;source<3;source++)if(prediction_use[e][source].valid)begin
      check(policy_debug.value_enable&&observed_debug.active&&prediction_use[e][source].owner==observed_debug.owner&&
        prediction_use[e][source].owner.domain==expected_domain()&&prediction_use[e][source].value==7,
        "CPU15_POLICY_REAL_USE","real speculative capture has wrong current owner/value");uses++;case_uses++;
    end
    check(!observed_debug.replay_requested,"CPU15_POLICY_UNEXPECTED_REPLAY","equal-value no-probe fixture replayed");
    if(profile==0&&!stall_seen&&issues[FU_SERIAL].valid&&issue_ready[FU_SERIAL]&&issues[FU_SERIAL].uop.pc==stall_pc)begin
      stall_seen=1;stall_ticks=12;
    end
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)authorize_store(request);
      else begin
        check(request.kind==MEM_READ,"CPU15_POLICY_BUS_KIND","unexpected request in integer fixture");
        if(request.addr==DATA)begin hold_response=1;hold_ticks=0;case_data_reads++;end
      end
    end
    #1;eligible_retired=0;committed_writes=0;
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      string error_text;
      bit is_custom,write_intent;
      int form,source;
      logic[15:0] retired_domain;
      retired_domain=expected_domain();
      is_custom=retired[lane].insn[6:0]==7'h73&&retired[lane].insn[14:12]!=0&&
        (retired[lane].insn[31:20]==12'h7c0||retired[lane].insn[31:20]==12'h7c1);
      form=int'(retired[lane].insn[14:12]);source=int'(retired[lane].insn[19:15]);
      write_intent=(form==1||form==5)||source!=0;
      error_text=model.check(retired[lane]);check(error_text=="","CPU15_POLICY_ARCH_MISMATCH",error_text);
      if(profile==2)baseline_trace.push_back(retired[lane]);
      if(profile==8)begin
        check(trace_index<baseline_trace.size()&&retired[lane]===baseline_trace[trace_index],
          "CPU15_POLICY_ABLATION_TRACE","software program changed architecture with external cap");comparisons++;
      end
      if(trace_enabled)$display("CPU15_POLICY_TRACE case=%0d cycle=%0d pc=%h insn=%h mode=%0d trap=%0d rd=%0d value=%0d",case_id,case_cycles,
        retired[lane].pc,retired[lane].insn,retired[lane].privilege,retired[lane].trap,retired[lane].rd,retired[lane].rd_data);
      trace_index++;records++;case_records++;
      if(is_custom&&!retired[lane].trap)begin
        coverage.note_form(form);
        if(write_intent)begin
          committed_writes++;case_writes++;writes++;
          check(observed_policy.write_commit&&observed_policy.address==retired[lane].insn[31:20]&&
            retired[lane].privilege==PRIV_M&&!observed_debug.active&&!observed_debug.admitted&&!observed_debug.trained,
            "CPU15_POLICY_WRITE_RETIREMENT","legal write lacks exact empty speculative retirement boundary");
          if(retired[lane].rd==0)coverage.note_mechanism(3);
        end else begin
          check(!observed_policy.write_commit,"CPU15_POLICY_ZERO_SOURCE_WRITE","zero-source readonly instruction generated write");
          case_readonly++;coverage.note_mechanism(2);
        end
      end
      if(retired[lane].pc==LOAD_PC&&!retired[lane].trap)begin
        eligible_retired++;case_loads++;
        if(observed_policy.value_enable)begin
          check(observed_debug.trained&&observed_debug.train_token==retired_token[lane]&&
            observed_debug.train_pc==LOAD_PC&&observed_debug.train_value==retired[lane].rd_data,
            "CPU15_POLICY_TRAIN_RETIREMENT","predictor training is not its real committed load");
          if(history_valid&&history_domain==retired_domain&&history_value==retired[lane].rd_data)
            history_confidence=history_confidence<3?history_confidence+1:3;
          else history_confidence=0;
          history_valid=1;history_domain=retired_domain;history_value=retired[lane].rd_data;
          coverage.note_mechanism(4);
        end
      end
      if(retired[lane].trap||retired[lane].insn[6:0]==7'h73)begin history_valid=0;history_confidence=0;end
      if(retired[lane].trap)begin
        if(retired[lane].pc==LOWER_PC)begin
          check(profile inside {3,4,5,6}&&retired[lane].cause==2&&retired[lane].next_pc==HANDLER_PC&&
            retired[lane].privilege==(profile<5?PRIV_U:PRIV_S)&&!observed_policy.write_commit,
            "CPU15_POLICY_DENIED_ACCESS","lower privilege did not take a side-effect-free illegal-instruction trap");
          case_denied++;denied++;coverage.note_mechanism(1);
        end else begin
          check(retired[lane].pc==finish_pc&&retired[lane].cause==3,
            "CPU15_POLICY_FINAL_TRAP","unexpected trap during policy fixture");done=1;
        end
      end
    end
    check(observed_policy.write_commit==(committed_writes==1),
      "CPU15_POLICY_WRITE_RETIREMENT","policy write did not correspond to exactly one real retirement");
    if(observed_debug.trained)begin
      check(observed_policy.value_enable&&eligible_retired==1,"CPU15_POLICY_TRAIN_RETIREMENT","training without unique retiring load");
      trains++;case_trains++;
    end
    policy_state_check("CPU15_POLICY_STATE_AFTER_RETIREMENT");
    controls.sample_kind=1;controls.profile=profile;controls.sample_time=time_value;
    controls.policy_after=policy_debug;
    for(int lane=0;lane<6;lane++)controls.retire_record[lane]=lane<WIDTH?retired[lane]:'0;
    ->controls.sample;
  end
  always @(negedge clk)if(rst_n&&active)begin
    if(fabric.ev.valid&&!fabric.ev.response.error&&fabric.ev.request.kind==MEM_WRITE)begin
      check(fabric.ev.master==0&&authorized_stores.exists(int'(fabric.ev.request.id))&&
        fabric.ev.request.addr==DATA&&fabric.ev.new_word==7,
        "CPU15_POLICY_COHERENT_STORE","coherent store lacks independent architectural authorization");
      authorized_stores.delete(int'(fabric.ev.request.id));
    end
    if(hold_response)begin hold_ticks++;if(hold_ticks>=64)hold_response=0;end
    if(stall_ticks>0)begin commit_ready=0;stall_ticks--;case_stall_cycles++;end
    else commit_ready=1;
  end
  task automatic run_case(input int which);
    int expected_loads,expected_predictions,expected_trains;
    @(negedge clk);active=0;rst_n=0;case_id=which;profile=which;value_prediction_enable=which!=8;
    runahead_enable=0;commit_ready=0;peer_valid=0;peer_request='0;done=0;time_value=0;
    hold_response=0;hold_ticks=0;stall_ticks=0;stall_seen=0;history_valid=0;history_value=0;history_domain=0;history_confidence=0;
    trace_index=0;case_cycles=0;case_checks=0;case_records=0;case_trains=0;case_predictions=0;case_uses=0;
    case_writes=0;case_readonly=0;case_loads=0;case_stores=0;case_data_reads=0;case_denied=0;case_stall_cycles=0;
    authorized_stores.delete();if(which==2)baseline_trace.delete();make_program();
    repeat(5)@(posedge clk);@(negedge clk);#1;reference_image=new();
    foreach(image.bytes[a])begin reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    controls.initial_image=new();foreach(image.bytes[a])controls.initial_image.bytes[a]=image.bytes[a];
    controls.sample_kind=0;controls.profile=profile;controls.sample_time=0;->controls.sample;#1;
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;
    expected_loads=profile inside {1,2,8}?12:(profile==7?8:(profile==9?4:0));
    expected_predictions=profile==1?3:(profile inside {2,7}?2:(profile==9?1:0));
    expected_trains=profile==1?12:(profile inside {2,7}?8:(profile==9?4:0));
    check(case_loads==64'(expected_loads)&&case_predictions==64'(expected_predictions)&&
      case_trains==64'(expected_trains)&&case_uses>=case_predictions&&authorized_stores.num()==0,
      "CPU15_POLICY_ARCH_INVENTORY","actual loads, prediction use, committed training, or drained stores missing");
    check(prediction_debug.predictions==case_predictions&&prediction_debug.uses==case_uses&&prediction_debug.trains==case_trains,
      "CPU15_POLICY_EVENT_COUNTS","public counters differ from independent event accounting");
    if(profile==0)begin
      check(stall_seen&&case_stall_cycles==12&&case_readonly==4&&model.policy_control==3&&model.policy_label==17,
        "CPU15_POLICY_CSR_FORMS","CSR suppression, WARL or real delayed commit was not exercised");coverage.note_mechanism(0);
    end
    if(profile inside {3,4,5,6})check(case_denied==1&&model.policy_control==1&&model.policy_label==17&&model.x[23]==1&&model.x[24]==17,
      "CPU15_POLICY_DENIED_STATE","denied access changed machine policy");
    else check(case_denied==0,"CPU15_POLICY_DENIED_STATE","unexpected illegal policy access");
    if(profile==8)begin
      check(trace_index==baseline_trace.size()&&case_trains==0&&case_predictions==0,
        "CPU15_POLICY_HARD_CAP_TRACE","capped run did not preserve exact program trace");coverage.note_mechanism(7);
    end
    coverage.note_case(which);completed_cases++;
    $display("CPU15_POLICY_CASE case=%0d records=%0d checks=%0d cycles=%0d predictions=%0d uses=%0d trains=%0d writes=%0d readonly=%0d loads=%0d stores=%0d data_reads=%0d denied=%0d stall_cycles=%0d",
      which,case_records,case_checks,case_cycles,case_predictions,case_uses,case_trains,case_writes,case_readonly,case_loads,case_stores,case_data_reads,case_denied,case_stall_cycles);
    active=0;controls.sample_kind=2;controls.profile=profile;->controls.sample;#1;
  endtask
  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    forever begin
      wait(controls.request);controls.done=0;
      run_case(controls.command);
      controls.done=1;wait(!controls.request);controls.done=0;
    end
  end
endmodule
