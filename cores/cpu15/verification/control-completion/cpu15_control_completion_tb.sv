`timescale 1ns/1ps
// Actual privileged/control instructions, coherent fabric and independent retirement oracle.
module cpu15_control_completion_tb #(parameter int WIDTH=6,ENTRIES=16);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_control_cov_pkg::*;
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
  cpu15_runahead_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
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
  cpu15_control_coverage coverage;
  localparam int PROFILES=7,CASES=2*PROFILES;
  localparam logic[63:0] CONTINUE_PC=BASE+64'h200;
  logic[63:0] boundary_pc,finish_pc;
  int seed=1,profile,case_id,hold_ticks,trace_index;
  bit boundary_seen,post_load_seen,history_valid;
  int history_confidence;
  logic[63:0] history_value;
  longint unsigned case_cycles,case_checks,case_records,case_trains,case_predictions,case_uses;
  longint unsigned case_before_predictions,case_after_predictions,case_before_uses,case_after_uses;
  longint unsigned case_preload_retired,case_postload_retired,case_stores,case_data_reads;
  longint unsigned cycles,checks,records,comparisons,predictions,uses,trains,completed_cases;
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
  function automatic bit[31:0] csrw(input int address,source);
    return (32'(address)<<20)|(32'(source)<<15)|(32'd1<<12)|32'h73;
  endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] cursor);
    image.write(cursor,64'(instruction),4);cursor+=4;
  endtask
  task automatic make_program();
    logic[63:0] cursor;
    image=new();image.write(DATA,7,8);cursor=BASE;
    emit(32'h00004517,cursor); // x10 = DATA.
    emit(ref_i(3,0,0,7),cursor);emit(ref_i(7,0,0,12),cursor);
    if(profile inside {4,6})begin
      // Real machine CSR instructions grant a bounded executable RAM window to
      // the lower-privilege continuation before any predictor training.
      emit(ref_i(-1,0,0,13),cursor);emit(csrw('h3b0,13),cursor);
      emit(ref_i(31,0,0,13),cursor);emit(csrw('h3a0,13),cursor);
      // Form CONTINUE_PC from AUIPC without changing any DUT state.
      emit(32'h00000697,cursor); // AUIPC x13,0 at the current instruction PC.
      emit(ref_i(int'(CONTINUE_PC-(cursor-4)),13,0,13),cursor);
      emit(csrw(profile==4?'h341:'h141,13),cursor);
      emit(ref_i(profile==6?256:0,0,0,13),cursor);emit(csrw('h300,13),cursor);
    end else if(profile==5)begin
      emit(32'h00000697,cursor);
      emit(ref_i(int'(CONTINUE_PC-(cursor-4)),13,0,13),cursor);emit(csrw('h305,13),cursor);
    end
    repeat(3)emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(store64(0,12,10),cursor);emit(32'h0ff0000f,cursor);
    emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    emit(store64(0,12,10),cursor);emit(32'h0ff0000f,cursor);
    boundary_pc=cursor;
    case(profile)
      0:emit(32'h0ff0000f,cursor); // Plain FENCE preserves predictor context.
      1:emit(32'h0000100f,cursor); // FENCE.I invalidates.
      2:emit(32'h12000073,cursor); // SFENCE.VMA invalidates.
      3:emit(csrw('h180,0),cursor); // SATP write invalidates even for bare->bare.
      4:begin emit(32'h30200073,cursor);cursor=CONTINUE_PC;end // MRET to U.
      5:begin emit(32'h00000073,cursor);cursor=CONTINUE_PC;end // M ECALL -> trap target.
      6:begin emit(32'h10200073,cursor);cursor=CONTINUE_PC;end // SRET from M to S.
      default:$fatal(1,"CPU15_CTL_PROFILE");
    endcase
    emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);
    finish_pc=cursor;emit(32'h00100073,cursor);
    cursor=LOAD_PC;emit(load64(0,10,5),cursor);emit(ref_r(0,7,5,0,6),cursor);emit(32'h00008067,cursor);
  endtask

  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&
      expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&observed.size==3,
      "CPU15_CTL_STORE_AUTHORIZATION","physical store differs from independent next architectural instruction");
    check(expected.mem_wdata==observed.wdata&&!prediction_debug.active,
      "CPU15_CTL_STORE_AUTHORIZATION","unvalidated or incorrectly valued physical store");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_CTL_STORE_IDENTITY","duplicate physical store");
    authorized_stores[int'(observed.id)]=1;case_stores++;
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    value_prediction_debug_t observed_debug;
    int eligible_retired;
    observed_debug=prediction_debug;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<20000,"CPU15_CTL_TIMEOUT","architectural program did not complete");
    check(!runahead_debug.entry&&!runahead_pseudo.valid,"CPU15_CTL_UNREQUESTED_RUNAHEAD","runahead is disabled in this control campaign");
    if(!value_prediction_enable)check(!observed_debug.admitted&&!observed_debug.trained,
      "CPU15_CTL_DISABLED_ACTIVITY","disabled predictor admitted or trained");
    if(boundary_seen&&!post_load_seen&&profile!=0&&observed_debug.pc==LOAD_PC)
      check(!observed_debug.lookup_hit&&!observed_debug.prediction_eligible&&!observed_debug.admitted,
        "CPU15_CTL_CONTEXT_LOOKUP","first same-PC lookup reused trained state after an architectural invalidation");
    if(observed_debug.admitted)begin
      check(value_prediction_enable&&observed_debug.pc==LOAD_PC&&history_valid&&history_confidence>=2&&
        observed_debug.predicted_value==history_value&&observed_debug.confidence==2'(history_confidence),
        "CPU15_CTL_COMMITTED_HISTORY","prediction differs from independent committed and flushed history");
      check(observed_debug.owner.domain==0&&observed_debug.owner.hart==0,
        "CPU15_CTL_SCOPE","fixed integration domain/hart changed");
      predictions++;case_predictions++;
      if(boundary_seen)case_after_predictions++;else case_before_predictions++;
      coverage.note_mechanism(0);
    end
    for(int e=0;e<ENTRIES;e++)for(int source=0;source<3;source++)if(prediction_use[e][source].valid)begin
      check(value_prediction_enable&&observed_debug.active&&prediction_use[e][source].owner==observed_debug.owner&&
        prediction_use[e][source].value==7,"CPU15_CTL_REAL_USE","real speculative capture has wrong current owner/value");
      uses++;case_uses++;
      if(boundary_seen)case_after_uses++;else case_before_uses++;
      coverage.note_mechanism(1);
    end
    check(!observed_debug.replay_requested,"CPU15_CTL_UNEXPECTED_REPLAY","equal-value no-probe fixture replayed");
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)authorize_store(request);
      else begin
        check(request.kind==MEM_READ,"CPU15_CTL_BUS_KIND","unexpected request in integer fixture");
        if(request.addr==DATA)begin hold_response=1;hold_ticks=0;case_data_reads++;end
      end
    end
    #1;
    eligible_retired=0;
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      string error_text;
      error_text=model.check(retired[lane]);
      check(error_text=="","CPU15_CTL_ARCH_MISMATCH",error_text);
      if(!value_prediction_enable)baseline_trace.push_back(retired[lane]);
      else begin
        check(trace_index<baseline_trace.size()&&retired[lane]===baseline_trace[trace_index],
          "CPU15_CTL_ABLATION_TRACE","enabled and disabled architectural records differ");comparisons++;
      end
      if(trace_enabled)$display("CPU15_CTL_TRACE case=%0d cycle=%0d pc=%h mode=%0d trap=%0d rd=%0d value=%0d",case_id,case_cycles,
        retired[lane].pc,retired[lane].privilege,retired[lane].trap,retired[lane].rd,retired[lane].rd_data);
      trace_index++;records++;case_records++;
      if(retired[lane].pc==LOAD_PC&&!retired[lane].trap)begin
        eligible_retired++;
        if(boundary_seen)begin
          case_postload_retired++;post_load_seen=1;
          check(retired[lane].privilege==(profile==4?PRIV_U:(profile==6?PRIV_S:PRIV_M)),
            "CPU15_CTL_POST_MODE","same-PC load executed in the wrong privilege");
          if(value_prediction_enable)coverage.note_mechanism(5);
          if(profile==4)coverage.note_mechanism(6);
          if(profile==6)coverage.note_mechanism(7);
        end else case_preload_retired++;
        if(value_prediction_enable)begin
          check(observed_debug.trained&&observed_debug.train_token==retired_token[lane]&&
            observed_debug.train_pc==LOAD_PC&&observed_debug.train_value==retired[lane].rd_data,
            "CPU15_CTL_TRAIN_RETIREMENT","predictor training is not its real committed load");
          if(history_valid&&history_value==retired[lane].rd_data)history_confidence=history_confidence<3?history_confidence+1:3;
          else history_confidence=0;
          history_valid=1;history_value=retired[lane].rd_data;
        end
      end
      if(retired[lane].pc==boundary_pc)begin
        check(!boundary_seen&&case_preload_retired==4,"CPU15_CTL_BOUNDARY_ORDER","boundary preceded the four completed warmup calls");
        boundary_seen=1;
        if(profile!=0)begin
          history_valid=0;history_confidence=0;
          coverage.note_mechanism(3);
        end else if(value_prediction_enable)coverage.note_mechanism(2);
        if(profile==5)begin
          check(retired[lane].trap&&retired[lane].cause==11&&retired[lane].next_pc==CONTINUE_PC,
            "CPU15_CTL_TRAP_BOUNDARY","ECALL did not take the real machine trap target");coverage.note_mechanism(8);
        end
      end
      if(retired[lane].trap&&retired[lane].pc!=boundary_pc)begin
        check(retired[lane].pc==finish_pc&&retired[lane].cause==3,
          "CPU15_CTL_FINAL_TRAP","unexpected trap during boundary fixture");done=1;
      end
    end
    if(observed_debug.trained)begin
      check(value_prediction_enable&&eligible_retired==1,"CPU15_CTL_TRAIN_RETIREMENT","training without unique retiring load");
      trains++;case_trains++;
    end
  end
  always @(negedge clk)if(rst_n&&active)begin
    if(fabric.ev.valid&&!fabric.ev.response.error&&fabric.ev.request.kind==MEM_WRITE)begin
      check(fabric.ev.master==0&&authorized_stores.exists(int'(fabric.ev.request.id))&&
        fabric.ev.request.addr==DATA&&fabric.ev.new_word==7,
        "CPU15_CTL_COHERENT_STORE","coherent store lacks independent architectural authorization");
      authorized_stores.delete(int'(fabric.ev.request.id));
    end
    if(hold_response)begin hold_ticks++;if(hold_ticks>=64)hold_response=0;end
  end

  task automatic run_case(input int which);
    @(negedge clk);active=0;rst_n=0;case_id=which;profile=which/2;value_prediction_enable=1'(which%2);
    runahead_enable=0;commit_ready=0;peer_valid=0;peer_request='0;done=0;time_value=0;
    hold_response=0;hold_ticks=0;boundary_seen=0;post_load_seen=0;history_valid=0;history_value=0;history_confidence=0;
    trace_index=0;case_cycles=0;case_checks=0;case_records=0;case_trains=0;case_predictions=0;case_uses=0;
    case_before_predictions=0;case_after_predictions=0;case_before_uses=0;case_after_uses=0;
    case_preload_retired=0;case_postload_retired=0;case_stores=0;case_data_reads=0;authorized_stores.delete();
    if(!value_prediction_enable)baseline_trace.delete();make_program();
    repeat(5)@(posedge clk);
    @(negedge clk);#1;reference_image=new();
    foreach(image.bytes[a])begin reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;
    check(boundary_seen&&case_preload_retired==4&&case_postload_retired==1&&case_stores==2&&case_data_reads==3&&
      authorized_stores.num()==0&&model.x[5]==7&&model.x[6]==10&&fabric.model_word(DATA)==7,
      "CPU15_CTL_ARCH_INVENTORY","architectural loads, held reads, stores, or final values missing");
    if(value_prediction_enable)begin
      check(case_before_predictions==1&&case_before_uses>=1&&case_trains==5,
        "CPU15_CTL_NONVACUOUS_WARMUP","pre-boundary trained prediction was not actually admitted and consumed");
      check(case_after_predictions==(profile==0?64'd1:64'd0)&&
        (profile==0?case_after_uses>=1:case_after_uses==0),
        "CPU15_CTL_BOUNDARY_POLICY","post-boundary mechanism behavior differs from retention/flush policy");
      check(prediction_debug.predictions==case_predictions&&prediction_debug.uses==case_uses&&prediction_debug.trains==case_trains,
        "CPU15_CTL_EVENT_COUNTS","public counters differ from independent event accounting");
      if(profile!=0)coverage.note_mechanism(4);
    end else begin
      check(case_predictions==0&&case_uses==0&&case_trains==0,
        "CPU15_CTL_DISABLED_ACTIVITY","disabled run generated prediction, capture or training");coverage.note_mechanism(9);
    end
    coverage.note_case(which);completed_cases++;
    $display("CPU15_CTL_CASE case=%0d profile=%0d enabled=%0d records=%0d checks=%0d cycles=%0d before_predictions=%0d after_predictions=%0d uses=%0d trains=%0d data_reads=%0d stores=%0d",
      which,profile,value_prediction_enable,case_records,case_checks,case_cycles,case_before_predictions,case_after_predictions,case_uses,case_trains,case_data_reads,case_stores);
    active=0;
  endtask
  initial begin
    coverage=new();trace_enabled=$test$plusargs("TRACE");if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_CTL_BEGIN seed=%0d width=%0d",seed,WIDTH);
    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==64'(CASES)&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_CTL_COVERAGE","missing finite control-completion observation");
    $display("CPU15_CTL_PASS cases=%0d cycles=%0d checks=%0d records=%0d comparisons=%0d predictions=%0d uses=%0d trains=%0d coverage_hit=%0d coverage_defined=%0d",
      completed_cases,cycles,checks,records,comparisons,predictions,uses,trains,coverage.hits(),REQUIRED_POINTS);
    $finish;
  end
endmodule
