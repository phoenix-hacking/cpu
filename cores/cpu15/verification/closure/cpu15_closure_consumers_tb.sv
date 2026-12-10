`timescale 1ns/1ps
// Actual fetched-program CPU15 campaign. All expectations come from accepted
// public events, an independent RV64 interpreter and coherent byte oracle.
module cpu15_closure_consumers_tb #(parameter int WIDTH=6,ENTRIES=16);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h80,ADD_PC=LOAD_PC+4,STORE_PC=LOAD_PC+8;
  localparam logic[63:0] POINTER_TARGET=DATA+64'h100,BRANCH_TARGET=LOAD_PC+12;
  localparam int CASES=24;
  logic[7:0] operand_latency;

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

  cpu15_closure_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(1'b0),.runahead_debug_o(),.runahead_pseudo_o(),
    .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_architectural_o(),
    .runahead_admit_o(),.runahead_send_o(),.runahead_response_o(),
    .policy_domain_o(),.policy_control_o(),.policy_change_o(),
    .value_prediction_debug_o(prediction_debug),.value_prediction_use_o(prediction_use),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(1'b1),
    .transport_recycle_ack_i(1'b0),.transport_recycle_request_o(),.transport_recycles_o(),
    .quiescent_o(),.warm_reset_done_o(),.core_reset_no(core_reset),.admission_stop_o(),.dispatch_blocked_o(),
    .dispatch_offer_o(),.occupied_o(),.reset_debug_o(),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),
    .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(operand_latency),.remote_latency_i(operand_latency),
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
  assign snoop=fabric.ev.valid&&fabric.ev.master==1&&fabric.ev.request.kind==MEM_WRITE&&!fabric.ev.response.error;
  assign snoop_address=fabric.ev.request.addr;

  rv64_memory image,reference_image; rv64_model model;
  typedef struct packed {uop_t uop; logic[2:0][63:0] source; bit killed,retired;} owner_t;
  owner_t owners[longint unsigned]; longint unsigned pending[$]; bit authorized_stores[int unsigned];
  value_prediction_owner_t predicted_owner;
  bit prediction_live,validated,ordered,replayed,retry_seen,source_updated,hold_seen,hold_response;
  bit consumer_seen,predicted_capture,consumer_canceled;
  logic[63:0] prediction_token,consumer_token,expected_value,actual_value,finish_pc;
  logic[63:0] validation_cycle,consumer_cycle,admission_cycle;
  int seed=1,case_id,kind,wrong,late,enabled,trace_index,retired_loads,completed_cases;
  longint unsigned checks,cycles,case_cycles,records,comparisons,physical_writes,coherent_stores;
  longint unsigned predictions,validations,replays,captures,early_consumers,late_consumers,canceled_consumers;
  bit matrix_hit[4][2][2];
  function automatic bit archived_cell(input int k,w,l);
    return l==0&&(k==0||(k==1&&w==1)||(k==2&&w==0));
  endfunction
  covergroup consumer_matrix;
    option.per_instance=1;
    c_kind: coverpoint kind {bins alu={0};bins branch={1};bins address={2};bins store_data={3};}
    c_wrong: coverpoint wrong {bins equal_value={0};bins unequal_value={1};}
    c_late: coverpoint late {bins consumer_before={0};bins validation_first={1};}
    all_cells: cross c_kind,c_wrong,c_late {
      ignore_bins archived_alu=binsof(c_kind.alu)&&binsof(c_late.consumer_before);
      ignore_bins archived_branch=binsof(c_kind.branch)&&binsof(c_wrong.unequal_value)&&binsof(c_late.consumer_before);
      ignore_bins archived_address=binsof(c_kind.address)&&binsof(c_wrong.equal_value)&&binsof(c_late.consumer_before);
    }
  endgroup
  consumer_matrix coverage=new();
  assign rsp_valid=fabric_rsp_valid&&!hold_response;
  assign fabric_rsp_ready=rsp_ready&&!hold_response;
  assign response=fabric_response;
  task automatic check(input bit good,input string id,input string detail);
    checks++;
    if(!good)begin failed=1;$fatal(1,"%s case=%0d kind=%0d wrong=%0d late=%0d cycle=%0d %s",id,case_id,kind,wrong,late,case_cycles,detail);end
  endtask
  function automatic bit[31:0] ld(input int rs,rd);return (32'(rs)<<15)|(32'd3<<12)|(32'(rd)<<7)|32'h03;endfunction
  function automatic bit[31:0] sd(input int rs,base_reg);return (32'(rs)<<20)|(32'(base_reg)<<15)|(32'd3<<12)|32'h23;endfunction
  task automatic put(input logic[63:0] pc,input logic[31:0] insn);image.write(pc,64'(insn),4);endtask
  task automatic make_program();
    logic[63:0] pc;
    image=new();pc=BASE;expected_value=kind==2?POINTER_TARGET:64'd7;
    actual_value=wrong!=0?(kind==2?POINTER_TARGET+64:64'd9):expected_value;
    image.write(DATA,expected_value,8);image.write(OUTPUT_DATA,0,8);
    image.write(POINTER_TARGET,7,8);image.write(POINTER_TARGET+64,9,8);
    put(pc,32'h00004517);pc+=4;put(pc,ref_i(64,10,0,11));pc+=4;
    put(pc,ref_i(3,0,0,7));pc+=4;put(pc,ref_i(7,0,0,13));pc+=4;
    put(pc,kind==2?ref_i(wrong!=0?320:256,10,0,12):ref_i(wrong!=0?9:7,0,0,12));pc+=4;
    repeat(3)begin put(pc,ref_jump(int'(LOAD_PC-pc),1));pc+=4;end
    put(pc,sd(12,10));pc+=4;put(pc,32'h0ff0000f);pc+=4;
    put(pc,ref_jump(int'(LOAD_PC-pc),1));pc+=4;finish_pc=pc;put(pc,32'h00100073);
    put(LOAD_PC,ld(10,5));
    case(kind)
      0:begin put(ADD_PC,ref_r(0,7,5,0,6));put(STORE_PC,sd(6,11));put(STORE_PC+4,32'h00008067);end
      1:begin put(ADD_PC,ref_branch(8,5,0)|(32'd13<<20));put(STORE_PC,ref_i(99,0,0,6));put(STORE_PC+4,sd(5,11));put(STORE_PC+8,32'h00008067);end
      2:begin put(ADD_PC,ld(5,6));put(STORE_PC,sd(6,11));put(STORE_PC+4,32'h00008067);end
      3:begin put(ADD_PC,sd(5,11));put(STORE_PC,ref_r(0,7,5,0,6));put(STORE_PC+4,32'h00008067);end
      default:$fatal(1,"CPU15_CONSUMER_CONFIGURATION");
    endcase
  endtask
  task automatic authorize(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb,
      "CPU15_CONSUMER_STORE_AUTH","physical store differs from next independent architectural instruction");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[b*8+:8]==observed.wdata[b*8+:8],"CPU15_CONSUMER_STORE_VALUE","guessed or stale store bytes escaped");
    check(!prediction_live,"CPU15_CONSUMER_STORE_BARRIER","unretired prediction permitted physical store");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_CONSUMER_STORE_ID","duplicate physical store ID");authorized_stores[int'(observed.id)]=1;
  endtask
  task automatic consumer(input logic[63:0] token,input logic[63:0] parent,input string observation);
    if(prediction_token!=0&&parent==prediction_token&&!replayed)begin
      check(owners.exists(token)&&!owners[token].killed,"CPU15_CONSUMER_OWNER","consumer lacks live accepted owner");consumer_token=token;
      if(!consumer_seen)begin
        consumer_seen=1;consumer_cycle=case_cycles;
        if(late==0)begin check(!validated,"CPU15_CONSUMER_EARLY",{observation," followed validation"});early_consumers++;end
        else begin check(validated,"CPU15_CONSUMER_LATE",{observation," preceded validation"});late_consumers++;end
      end
    end
  endtask
  always @(posedge clk)if(rst_n&&active)begin:observe
    allocation_t allocations[WIDTH]; value_prediction_debug_t pred;
    bit recovery,inclusive;logic[63:0] cutoff;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<30000,"CPU15_CONSUMER_TIMEOUT","core failed to reach EBREAK");
    for(int n=0;n<WIDTH;n++)allocations[n]=allocated[n];
    pred=prediction_debug;recovery=recover_valid;inclusive=recover_inclusive;cutoff=recover_token;
    if(pred.admitted)begin
      check(enabled!=0&&source_updated&&retired_loads>=3&&!prediction_live&&pred.pc==LOAD_PC&&pending.size()!=0&&pending[0]==pred.owner.token&&owners.exists(pred.owner.token),"CPU15_CONSUMER_ADMISSION","prediction was not a trained actual ROB-head load");
      check(pred.predicted_value==expected_value&&pred.owner.domain==0&&pred.owner.epoch==0,"CPU15_CONSUMER_HISTORY","prediction differs from independent history");
      predicted_owner=pred.owner;prediction_token=pred.owner.token;prediction_live=1;predictions++;admission_cycle=case_cycles;
    end
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)if(prediction_use[e][s].valid)begin
      logic[63:0] t;t=prediction_use[e][s].consumer_token;
      check(prediction_live&&prediction_use[e][s].owner===predicted_owner&&owners.exists(t)&&!owners[t].killed&&owners[t].source[s]==prediction_token&&prediction_use[e][s].value==expected_value,"CPU15_CONSUMER_CAPTURE","capture lost parent/consumer identity");
      captures++;if(owners[t].uop.pc==ADD_PC)begin predicted_capture=1;consumer_token=t;end
    end
    if(pred.actual_validated)begin
      check(prediction_live&&pred.owner===predicted_owner&&pred.actual_value==actual_value&&!pred.actual_fault&&pred.actual_match==(wrong==0)&&!validated,"CPU15_CONSUMER_VALIDATION","actual value differs from memory oracle");
      validated=1;validation_cycle=case_cycles;validations++;
    end
    if(pred.order_validated)ordered=1;
    if(pred.replay_accepted)begin
      check(prediction_live&&wrong!=0&&validated&&pred.replay_reason==1&&recovery&&inclusive&&cutoff==prediction_token&&recover_pc==LOAD_PC,"CPU15_CONSUMER_REPLAY","wrong prediction lacked precise recovery");
      replayed=1;replays++;
      if(late!=0)begin check(!consumer_seen,"CPU15_CONSUMER_LATE_CANCEL","failed delayed consumer completed before cancellation");consumer_canceled=1;canceled_consumers++;end
    end
    if(pred.retry_suppressed)retry_seen=1;
    for(int p=0;p<FU_COUNT;p++)if(results[p].valid&&result_ready[p]&&owners.exists(results[p].token)&&owners[results[p].token].uop.pc==ADD_PC&&(kind==0||kind==1))begin
      check(!results[p].fault,"CPU15_CONSUMER_RESULT","unexpected dependent fault");consumer(results[p].token,owners[results[p].token].source[0],kind==0?"ALU result":"branch result");
    end
    if(kind==2)for(int p=0;p<2;p++)if(agu_events[p].valid&&owners.exists(agu_events[p].token)&&owners[agu_events[p].token].uop.pc==ADD_PC)consumer(agu_events[p].token,agu_events[p].source_token,"dependent AGU");
    if(kind==3&&store_data_events[0].valid&&owners.exists(store_data_events[0].token)&&owners[store_data_events[0].token].uop.pc==ADD_PC)consumer(store_data_events[0].token,store_data_events[0].source_token,"direct store data");
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)begin authorize(request);physical_writes++;end
      else if(source_updated&&!hold_seen&&request.kind==MEM_READ&&request.addr==DATA)begin hold_seen=1;hold_response=1;end
    end
    #1;
    for(int n=0;n<WIDTH;n++)if(retired[n].valid)begin
      longint unsigned token;string mismatch;token=retired_token[n];
      check(pending.size()!=0&&token==pending[0]&&owners.exists(token)&&!owners[token].killed&&!owners[token].retired,"CPU15_CONSUMER_RETIRE_ID","canceled, duplicate, or out-of-order retirement");
      mismatch=model.check(retired[n]);check(mismatch=="","CPU15_CONSUMER_ISA",mismatch);
      if(enabled==0)baseline_trace.push_back(retired[n]);
      else begin check(trace_index<baseline_trace.size()&&retired[n]===baseline_trace[trace_index],"CPU15_CONSUMER_ABLATION_TRACE","enabled trace differs from same-program baseline");comparisons++;end
      trace_index++;records++;owners[token].retired=1;void'(pending.pop_front());
      if(retired[n].pc==LOAD_PC&&!retired[n].trap)retired_loads++;
      if(token==prediction_token)begin check(wrong==0&&validated&&ordered&&pred.tracker_commit&&!replayed,"CPU15_CONSUMER_RETIRE_VALIDATION","producer retired before validation");prediction_live=0;end
      if(retired[n].trap)begin check(retired[n].pc==finish_pc&&retired[n].cause==3,"CPU15_CONSUMER_TRAP","unexpected exception");done=1;end
    end
    if(recovery)begin
      for(int q=pending.size()-1;q>=0;q--)if(pending[q]>cutoff||(inclusive&&pending[q]==cutoff))begin owners[pending[q]].killed=1;pending.delete(q);end
      if(prediction_live&&owners[prediction_token].killed)begin check(replayed,"CPU15_CONSUMER_LOST_PREDICTION","parent canceled without tracker recovery");prediction_live=0;end
    end
    for(int n=0;n<WIDTH;n++)if(allocations[n].valid)begin
      owner_t row;check(!owners.exists(allocations[n].token),"CPU15_CONSUMER_ALLOC_ID","token reused");row='0;row.uop=allocations[n].uop;row.source=allocations[n].source_token;owners[allocations[n].token]=row;pending.push_back(allocations[n].token);
    end
    if(fabric.ev.valid&&fabric.ev.master==0&&fabric.ev.request.kind==MEM_WRITE)begin
      check(authorized_stores.exists(int'(fabric.ev.request.id))&&!fabric.ev.response.error,"CPU15_CONSUMER_COHERENCE","unapproved coherent store");authorized_stores.delete(int'(fabric.ev.request.id));coherent_stores++;
      if(fabric.ev.request.addr==DATA)source_updated=1;
    end
    if(hold_response)begin
      if(enabled==0)hold_response=0;
      else if(prediction_token!=0)begin
        if(late!=0&&case_cycles>=admission_cycle+2)hold_response=0;
        else if(late==0&&consumer_seen&&case_cycles>=consumer_cycle+8)hold_response=0;
      end
    end
    // Hold a correctly validated parent until its delayed consumer is observed.
    // Actual validation and architectural retirement are separate boundaries.
    // Wrong predictions remain recoverable while commit is backpressured.
    commit_ready=!(enabled!=0&&hold_seen&&(!validated||(wrong==0&&!consumer_seen)));
    // This matrix targets the first trained producer. A dependent LD also
    // acquires training during the warmup calls; after the selected producer's
    // terminal event, stop new admissions so that it cannot start a second,
    // unrelated prediction experiment when it subsequently reaches the head.
    if(replayed||pred.tracker_commit)value_prediction_enable=0;
  end
  task automatic run_case();
    @(negedge clk);active=0;rst_n=0;commit_ready=0;peer_valid=0;peer_request='0;
    value_prediction_enable=enabled!=0;operand_latency=late!=0?8'd48:8'd1;
    done=0;time_value=0;case_cycles=0;trace_index=0;retired_loads=0;
    owners.delete();pending.delete();authorized_stores.delete();if(enabled==0)baseline_trace.delete();
    prediction_live=0;validated=0;ordered=0;replayed=0;retry_seen=0;source_updated=0;hold_seen=0;hold_response=0;
    consumer_seen=0;predicted_capture=0;consumer_canceled=0;predicted_owner='0;prediction_token=0;consumer_token=0;
    validation_cycle=0;consumer_cycle=0;admission_cycle=0;
    make_program();repeat(5)@(posedge clk);@(negedge clk);#1;
    reference_image=new();foreach(image.bytes[a])begin reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;
    check(retired_loads==4&&authorized_stores.num()==0&&source_updated&&hold_seen,"CPU15_CONSUMER_PROGRAM","missing actual training/victim/store events");
    check(model.x[5]==actual_value&&model.memory.read(OUTPUT_DATA,8)==fabric.model_word(OUTPUT_DATA),"CPU15_CONSUMER_FINAL_STATE","final state differs from oracle");
    if(enabled!=0)begin
      check(prediction_token!=0&&validated&&((wrong==0&&!replayed)||(wrong!=0&&replayed&&retry_seen)),"CPU15_CONSUMER_MECHANISM","missing admission/validation/recovery");
      if(late==0)check(predicted_capture&&consumer_seen&&consumer_cycle<validation_cycle,"CPU15_CONSUMER_EARLY_INVENTORY","consumer did not use guess before validation");
      else if(wrong==0)check(consumer_seen&&consumer_cycle>validation_cycle,"CPU15_CONSUMER_LATE_INVENTORY","correct consumer did not complete after validation");
      else check(consumer_canceled&&!consumer_seen,"CPU15_CONSUMER_CANCEL_INVENTORY","failed delayed consumer was not canceled");
      check(!matrix_hit[kind][wrong][late],"CPU15_CONSUMER_DUPLICATE_CELL","duplicate coverage credit");matrix_hit[kind][wrong][late]=1;coverage.sample();
    end else check(prediction_token==0&&!prediction_live,"CPU15_CONSUMER_DISABLED","prediction while disabled");
    completed_cases++;$display("CPU15_CONSUMER_CASE case=%0d kind=%0d wrong=%0d late=%0d enabled=%0d cycles=%0d validation=%0d consumer=%0d canceled=%0d records=%0d",case_id,kind,wrong,late,enabled,case_cycles,validation_cycle,consumer_cycle,consumer_canceled,trace_index);
    active=0;case_id++;
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_CONSUMERS_BEGIN seed=%0d width=%0d",seed,WIDTH);
    for(kind=0;kind<4;kind++)for(wrong=0;wrong<2;wrong++)for(late=0;late<2;late++)if(!archived_cell(kind,wrong,late))for(enabled=0;enabled<2;enabled++)run_case();
    foreach(matrix_hit[k,w,l])if(!archived_cell(k,w,l))check(matrix_hit[k][w][l],"CPU15_CONSUMER_MATRIX","missing new cross cell");
    check(completed_cases==24&&!failed,"CPU15_CONSUMER_CASES","incomplete new architectural campaign");
    $display("CPU15_CONSUMERS_PASS cases=%0d cells=12 checks=%0d cycles=%0d records=%0d comparisons=%0d predictions=%0d validations=%0d replays=%0d captures=%0d early=%0d late=%0d canceled=%0d writes=%0d coherent=%0d",completed_cases,checks,cycles,records,comparisons,predictions,validations,replays,captures,early_consumers,late_consumers,canceled_consumers,physical_writes,coherent_stores);
    $finish;
  end
  initial begin #30000000;$fatal(1,"CPU15_CONSUMER_WATCHDOG");end
endmodule
