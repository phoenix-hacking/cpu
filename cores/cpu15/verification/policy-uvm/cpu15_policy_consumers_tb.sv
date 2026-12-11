`timescale 1ns/1ps
// Actual fetched-program CPU15 campaign. All expectations come from accepted
// public events, an independent RV64 interpreter and coherent byte oracle.
module cpu15_policy_consumers_tb #(parameter int WIDTH=6,ENTRIES=16);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu14_scalable_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h80,ADD_PC=LOAD_PC+4,STORE_PC=LOAD_PC+8;
  localparam logic[63:0] POINTER_TARGET=DATA+64'h100,BRANCH_TARGET=LOAD_PC+12;
  localparam int HOLD_CYCLES=96;
  logic[7:0] operand_latency;
  logic prediction_input;
  bit cohort_closed;
  assign prediction_input=value_prediction_enable&&!cohort_closed;
  route_event_t route_launch[ENTRIES][3],route_cancel[ENTRIES][3];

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
  retire_t retired[WIDTH],baseline[8][$];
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

  cpu15_policy_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48)) dut(
    .policy_debug_o(),.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(prediction_input),
    .runahead_enable_i(1'b0),.runahead_debug_o(),.runahead_pseudo_o(),
    .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_admit_o(),
    .runahead_send_o(),.runahead_response_o(),.runahead_architectural_o(),
    .value_prediction_debug_o(prediction_debug),.value_prediction_use_o(prediction_use),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(1'b1),
    .transport_recycle_ack_i(1'b0),.transport_recycle_request_o(),.transport_recycles_o(),
    .quiescent_o(),.warm_reset_done_o(),.core_reset_no(core_reset),.admission_stop_o(),.dispatch_blocked_o(),
    .dispatch_offer_o(),.occupied_o(),.reset_debug_o(),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),
    .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(operand_latency),.remote_latency_i(8'd2),
    .durable_result_o(durable_results),.durable_accept_o(durable_accept),.completion_debug_o(),
    .launch_event_o(route_launch),.arrival_event_o(),.cancel_event_o(route_cancel),.wait_event_o(),.write_event_o(),.fabric_debug_o(),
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

  // The checker observes the public allocation, execution and retirement ports;
  // no internal busy/ready or expected-value image is poked into the processor.
  rv64_memory image,reference_image;
  rv64_model model;
  typedef struct packed {
    uop_t uop;
    logic[7:0] physical;
    logic[2:0][63:0] sources;
    bit killed,retired,actual_seen;
    logic[63:0] actual_value;
  } observed_owner_t;
  observed_owner_t owners[longint unsigned];
  longint unsigned pending[$];
  bit authorized_stores[int unsigned];
  value_prediction_owner_t predicted_owner;
  logic[63:0] victim_token,consumer_token,finish_pc,expected_prediction,expected_actual,expected_output;
  logic[63:0] next_token,history_value;
  bit history_valid,source_updated,held,hold_response,admitted,replayed,retried;
  bit value_validated,order_validated,prediction_retired,actual_response_seen;
  bit route_seen,capture_seen,consumer_seen,cancel_seen;
  logic[15:0] held_id;
  logic[63:0] physical_actual;
  int seed=1,case_id,kind,changed,early_validation,hold_ticks,history_confidence,trace_index;
  longint unsigned checks,cycles,records,trains,reads,writes,serial_stores,predictions,comparisons;
  longint unsigned case_checks,case_cycles,case_records,case_trains,case_predictions;
  longint unsigned case_routes,case_captures,case_consumers,case_replays,case_writes,case_serial;
  longint unsigned validation_cycle,route_cycle,capture_cycle,consumer_cycle,replay_cycle;
  int completed,coverage_count;
  bit cell_hit[16];
  covergroup matrix_cg with function sample(int cell_index);
    observed_consumer_timing: coverpoint cell_index { bins cells[]={[0:15]}; illegal_bins invalid=default; }
  endgroup
  matrix_cg matrix=new();

  assign rsp_valid=fabric_rsp_valid&&!hold_response;
  assign fabric_rsp_ready=rsp_ready&&!hold_response;
  assign response=fabric_response;

  task automatic check(input bit good,input string id,input string detail);
    checks++;case_checks++;
    if(!good)begin failed=1;$fatal(1,"%s case=%0d kind=%0d changed=%0d before=%0d cycle=%0d %s",
      id,case_id,kind,changed,early_validation,case_cycles,detail);end
  endtask
  function automatic logic[31:0] load64(input int offset,rs,rd);
    return ((32'(offset)&4095)<<20)|(32'(rs)<<15)|(32'd3<<12)|(32'(rd)<<7)|32'h03;
  endfunction
  function automatic logic[31:0] store64(input int offset,rs,base_reg);
    return ((32'(offset)&32'hfe0)<<20)|(32'(rs)<<20)|(32'(base_reg)<<15)|
      (32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  task automatic put(input logic[63:0] address,input logic[31:0] instruction);
    image.write(address,64'(instruction),4);
  endtask
  task automatic make_program();
    logic[63:0] pc;
    image=new();pc=BASE;
    image.write(DATA,expected_prediction,8);image.write(OUTPUT_DATA,0,8);
    image.write(POINTER_TARGET,41,8);image.write(POINTER_TARGET+64,59,8);
    put(pc,32'h00004517);pc+=4; // AUIPC x10,4: data base.
    put(pc,ref_i(64,10,0,11));pc+=4;
    put(pc,ref_i(3,0,0,7));pc+=4;
    put(pc,kind==2?ref_i(changed!=0?320:256,10,0,12):ref_i(changed!=0?9:7,0,0,12));pc+=4;
    put(pc,ref_i(7,0,0,13));pc+=4;
    repeat(3)begin put(pc,ref_jump(int'(LOAD_PC-pc),1));pc+=4;end
    put(pc,store64(0,12,10));pc+=4;
    put(pc,32'h0ff0000f);pc+=4; // Make the fourth load a real memory observation.
    put(pc,ref_jump(int'(LOAD_PC-pc),1));pc+=4;
    finish_pc=pc;put(pc,32'h00100073);
    put(LOAD_PC,load64(0,10,5));
    case(kind)
      0:begin
        put(ADD_PC,ref_r(0,7,5,0,6));put(STORE_PC,store64(0,6,11));put(STORE_PC+4,32'h00008067);
      end
      1:begin
        put(ADD_PC,ref_branch(12,5,0)|(32'd13<<20)); // BEQ x5,x13 -> value11.
        put(ADD_PC+4,ref_i(22,0,0,6));put(ADD_PC+8,ref_jump(8,0));
        put(ADD_PC+12,ref_i(11,0,0,6));put(ADD_PC+16,store64(0,6,11));put(ADD_PC+20,32'h00008067);
      end
      2:begin
        put(ADD_PC,load64(0,5,6));put(STORE_PC,store64(0,6,11));put(STORE_PC+4,32'h00008067);
      end
      3:begin
        put(ADD_PC,store64(0,5,11)); // Direct predicted store-data source.
        put(STORE_PC,ref_i(0,5,0,6));put(STORE_PC+4,32'h00008067);
      end
      default:$fatal(1,"CPU15_PC_BAD_KIND");
    endcase
  endtask

  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&
      expected.mem_mask==observed.wstrb&&observed.size==3,
      "CPU15_PC_STORE_AUTHORIZATION","physical write differs from next independent architectural instruction");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[8*b+:8]==observed.wdata[8*b+:8],
      "CPU15_PC_STORE_VALUE","physical store byte derives from an incorrect architectural value");
    check(!prediction_debug.active,"CPU15_PC_STORE_VISIBILITY","unretired prediction allowed architectural memory write");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_PC_STORE_ID","physical store ID duplicated");
    authorized_stores[int'(observed.id)]=1;
  endtask

  task automatic consumer_event(input logic[63:0] token,input logic[63:0] data);
    if(admitted&&owners.exists(token)&&token==consumer_token)begin
      check(!owners[token].killed,"CPU15_PC_CANCELED_CONSUMER","a killed consumer completed");
      check(data==(kind==0?expected_prediction+3:kind==1?ADD_PC+12:expected_prediction),
        "CPU15_PC_CONSUMER_VALUE","consumer result/AGU/store-data differs from independent predicted operands");
      if(!consumer_seen)consumer_cycle=case_cycles;
      consumer_seen=1;case_consumers++;
    end
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    allocation_t allocation_sample[WIDTH];
    value_prediction_debug_t dbg;
    bit recovery,inclusive,prediction_enabled_sample;
    logic[63:0] cutoff;
    longint unsigned token;
    int retire_loads,live_count;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<30000,"CPU15_PC_TIMEOUT","processor failed to finish the independent program");
    prediction_enabled_sample=prediction_input;dbg=prediction_debug;recovery=recover_valid;inclusive=recover_inclusive;cutoff=recover_token;
    for(int l=0;l<WIDTH;l++)allocation_sample[l]=allocated[l];
    live_count=0;
    for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
      live_count++;
      check(owners.exists(live[e].token)&&!owners[live[e].token].killed&&!owners[live[e].token].retired,
        "CPU15_PC_LIVE_IDENTITY","live ROB owner absent from independent allocation history");
      if(live[e].head)check(pending.size()>0&&live[e].token==pending[0],"CPU15_PC_HEAD","head differs from oldest accepted survivor");
    end
    check(live_count==pending.size(),"CPU15_PC_LIVE_COUNT","live count differs from independent history");
    if(held&&!actual_response_seen&&rsp_valid&&rsp_ready&&response.id==held_id)begin
      check(!response.error,"CPU15_PC_RESPONSE","authoritative load response faulted");
      actual_response_seen=1;physical_actual=response.rdata;
    end
    if(memory_result.valid&&memory_result_ready&&owners.exists(memory_result.token))begin
      token=memory_result.token;
      check(!owners[token].killed&&!owners[token].retired&&!owners[token].actual_seen,
        "CPU15_PC_ACTUAL_OWNER","completion targeted absent, killed, retired or completed owner");
      owners[token].actual_seen=1;owners[token].actual_value=memory_result.value;
    end
    if(dbg.admitted)begin
      check(value_prediction_enable&&!admitted&&pending.size()>0&&dbg.owner.token==pending[0]&&
        owners.exists(dbg.owner.token)&&owners[dbg.owner.token].uop.pc==LOAD_PC&&!owners[dbg.owner.token].actual_seen,
        "CPU15_PC_ADMISSION_OWNER","prediction did not name the true incomplete ROB-head load");
      check(history_valid&&history_confidence==2&&dbg.confidence==2&&dbg.predicted_value==history_value&&history_value==expected_prediction,
        "CPU15_PC_COMMITTED_CONFIDENCE","admission does not match independently retired confidence history");
      check(dbg.owner.epoch==0&&dbg.owner.hart==0&&dbg.owner.domain==16'h3000&&dbg.owner.generation==dbg.owner.token&&
        dbg.owner.physical==owners[dbg.owner.token].physical,"CPU15_PC_FULL_OWNER","prediction identity differs from accepted rename");
      admitted=1;predicted_owner=dbg.owner;victim_token=dbg.owner.token;predictions++;case_predictions++;
      foreach(pending[q])if(owners[pending[q]].uop.pc==ADD_PC&&owners[pending[q]].sources[kind==3?1:0]==victim_token)
        consumer_token=pending[q];
    end
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)begin
      if(route_launch[e][s].valid&&int'(route_launch[e][s].kind)==3)begin
        token=route_launch[e][s].consumer_token;
        check(admitted&&owners.exists(token)&&!owners[token].killed&&route_launch[e][s].generation==victim_token&&
          route_launch[e][s].physical==predicted_owner.physical&&owners[token].sources[s]==victim_token,
          "CPU15_PC_ROUTE_OWNER","predicted route has wrong dynamic source generation");
        check(route_launch[e][s].value==expected_prediction,"CPU15_PC_ROUTE_VALUE","predicted route changed the predictor value");
        if(owners[token].uop.pc==ADD_PC)begin
          consumer_token=token;route_seen=1;case_routes++;route_cycle=case_cycles;
          check(!value_validated,"CPU15_PC_ROUTE_BEFORE_VALIDATION","prediction route was not launched before authoritative validation");
        end
      end
      if(prediction_use[e][s].valid)begin
        token=prediction_use[e][s].consumer_token;
        check(admitted&&prediction_use[e][s].owner===predicted_owner&&owners.exists(token)&&
          !owners[token].killed&&owners[token].sources[s]==victim_token&&prediction_use[e][s].value==expected_prediction,
          "CPU15_PC_CAPTURE_VALUE","predicted capture identity/value differs from independent source history");
        if(token==consumer_token)begin capture_seen=1;capture_cycle=case_cycles;case_captures++;end
      end
      if(route_cancel[e][s].valid&&int'(route_cancel[e][s].kind)==3&&route_cancel[e][s].consumer_token==consumer_token)begin
        cancel_seen=1;
      end
    end
    if(dbg.actual_validated)begin
      check(admitted&&!value_validated&&dbg.owner===predicted_owner&&actual_response_seen&&
        owners[victim_token].actual_seen&&dbg.actual_value==physical_actual&&physical_actual==expected_actual&&
        dbg.actual_match==(changed==0)&&!dbg.actual_fault,
        "CPU15_PC_VALIDATION","value validation disagrees with independently observed physical response");
      value_validated=1;validation_cycle=case_cycles;
      if(trace_enabled)$display("CPU15_PC_TIMING case=%0d validation=%0d route=%0d capture=%0d consumer=%0d",case_id,validation_cycle,route_cycle,capture_cycle,consumer_cycle);
      if(early_validation!=0)check(!capture_seen&&!consumer_seen,"CPU15_PC_EARLY_VALIDATION","consumer completed before the requested validation-first observation");
      else check(capture_seen&&consumer_seen,"CPU15_PC_LATE_VALIDATION","actual response did not follow genuine consumer completion");
    end
    if(dbg.order_validated)begin
      check(admitted&&dbg.owner===predicted_owner&&actual_response_seen,"CPU15_PC_ORDER","order validation lacks matching physical response");
      order_validated=1;
    end
    if(dbg.replay_accepted)begin
      check(changed!=0&&admitted&&value_validated&&recovery&&inclusive&&cutoff==victim_token&&recover_pc==LOAD_PC&&
        dbg.replay_reason==1&&!dbg.tracker_commit&&!dbg.trained,
        "CPU15_PC_REPLAY","mismatch did not cause precise inclusive owner replay");
      replayed=1;case_replays++;replay_cycle=case_cycles;
    end
    if(dbg.retry_suppressed)retried=1;
    for(int p=0;p<FU_COUNT;p++)if(results[p].valid&&result_ready[p]&&owners.exists(results[p].token))begin
      if(kind==0)consumer_event(results[p].token,results[p].value);
      if(kind==1)consumer_event(results[p].token,results[p].next_pc);
    end
    for(int p=0;p<2;p++)if(kind==2&&agu_events[p].valid)consumer_event(agu_events[p].token,agu_events[p].address);
    if(kind==3&&store_data_events[0].valid)consumer_event(store_data_events[0].token,store_data_events[0].value);
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)begin authorize_store(request);writes++;case_writes++;end
      else begin
        check(request.kind==MEM_READ,"CPU15_PC_REQUEST_KIND","unexpected request kind");reads++;
        if(source_updated&&!held&&request.addr==DATA)begin
          check(pending.size()>0&&owners[pending[0]].uop.pc==LOAD_PC,"CPU15_PC_HELD_OWNER","held request not from independent head load");
          held=1;hold_response=1;hold_ticks=0;held_id=request.id;
          if(!value_prediction_enable)victim_token=pending[0];
        end
      end
    end
    #1;
    retire_loads=0;
    for(int l=0;l<WIDTH;l++)if(retired[l].valid)begin
      retire_t observed;
      string mismatch;
      observed=retired[l];token=retired_token[l];
      check(pending.size()>0&&token==pending[0]&&owners.exists(token)&&!owners[token].killed,
        "CPU15_PC_RETIRE_OWNER","retirement changed independent program order or exposed killed owner");
      mismatch=model.check(observed);check(mismatch=="","CPU15_PC_ARCHITECTURE",mismatch);
      if(!value_prediction_enable)baseline[kind*2+changed].push_back(observed);
      else begin
        check(trace_index<baseline[kind*2+changed].size()&&observed===baseline[kind*2+changed][trace_index],
          "CPU15_PC_BASELINE","enabled retirement differs from disabled execution of the same program");comparisons++;
      end
      if(token==victim_token&&value_prediction_enable)begin
        check(changed==0&&!replayed&&value_validated&&order_validated&&dbg.tracker_commit&&dbg.tracker_train,
          "CPU15_PC_RETIRE_VALIDATION","predicted load retired before both validations or after cancellation");prediction_retired=1;
      end
      if(!observed.trap&&observed.insn[6:0]==7'h03&&observed.insn[14:12]==3)begin
        retire_loads++;
        if(prediction_enabled_sample)check(dbg.trained&&dbg.train_token==token&&dbg.train_pc==observed.pc&&dbg.train_value==observed.rd_data,
          "CPU15_PC_RETIRE_TRAIN","training differs from actual eligible architectural retirement");
        if(observed.pc==LOAD_PC)begin
          if(history_valid&&history_value==observed.rd_data)history_confidence=history_confidence<3?history_confidence+1:3;
          else history_confidence=0;
          history_valid=1;history_value=observed.rd_data;
          if(value_prediction_enable&&source_updated)cohort_closed=1;
        end
      end
      owners[token].retired=1;void'(pending.pop_front());records++;case_records++;trace_index++;
      if(observed.trap)begin check(observed.pc==finish_pc&&observed.cause==3,"CPU15_PC_FINAL_TRAP","unexpected trap");done=1;end
    end
    if(dbg.trained)begin
      check(value_prediction_enable&&retire_loads==1,"CPU15_PC_GHOST_TRAIN","predictor trained without a unique authoritative retirement");trains++;case_trains++;
    end
    if(recovery)for(int q=pending.size();q>0;q--)begin
      token=pending[q-1];
      if(token>cutoff||(inclusive&&token==cutoff))begin owners[token].killed=1;pending.delete(q-1);end
    end
    if(dbg.replay_accepted)check(consumer_token!=0&&owners[victim_token].killed&&owners[consumer_token].killed,
      "CPU15_PC_REPLAY_CONSUMER","inclusive recovery did not kill the real predicted consumer");
    for(int l=0;l<WIDTH;l++)if(allocation_sample[l].valid)begin
      observed_owner_t o;
      token=allocation_sample[l].token;
      check(!recovery&&token==next_token&&!owners.exists(token),"CPU15_PC_ALLOCATION","new allocation reused dynamic identity");next_token++;
      o='0;o.uop=allocation_sample[l].uop;o.physical=allocation_sample[l].physical_destination;o.sources=allocation_sample[l].source_token;
      owners[token]=o;pending.push_back(token);
      if(admitted&&!replayed&&o.uop.pc==ADD_PC&&o.sources[kind==3?1:0]==victim_token)consumer_token=token;
    end
  end

  always @(negedge clk)if(rst_n&&active)begin
    if(fabric.ev.valid&&!fabric.ev.response.error&&fabric.ev.request.kind==MEM_WRITE)begin
      check(fabric.ev.master==0&&authorized_stores.exists(int'(fabric.ev.request.id)),
        "CPU15_PC_COHERENT_STORE","coherent store was not independently authorized");
      authorized_stores.delete(int'(fabric.ev.request.id));serial_stores++;case_serial++;
      if(fabric.ev.request.addr==DATA)begin
        check(fabric.ev.new_word==expected_actual,"CPU15_PC_DATA_UPDATE","source store has incorrect bytes");source_updated=1;
      end
    end
    if(hold_response)begin
      hold_ticks++;
      if((early_validation!=0&&hold_ticks>=1)||(early_validation==0&&hold_ticks>=HOLD_CYCLES))hold_response=0;
    end
  end

  task automatic run_case(input int consumer_kind,change_value,before_consumer,input bit enabled);
    int cell_index;
    @(negedge clk);active=0;rst_n=0;commit_ready=0;peer_valid=0;peer_request='0;
    kind=consumer_kind;changed=change_value;early_validation=before_consumer;value_prediction_enable=enabled;
    operand_latency=8'(before_consumer!=0?128:1); // Fixed for the entire cold-reset domain.
    expected_prediction=kind==2?POINTER_TARGET:64'd7;
    expected_actual=kind==2?(changed!=0?POINTER_TARGET+64:POINTER_TARGET):(changed!=0?64'd9:64'd7);
    expected_output=kind==0?expected_actual+3:kind==1?(changed!=0?64'd22:64'd11):kind==2?(changed!=0?64'd59:64'd41):expected_actual;
    done=0;cohort_closed=0;time_value=0;next_token=1;owners.delete();pending.delete();authorized_stores.delete();
    predicted_owner='0;victim_token=0;consumer_token=0;history_valid=0;history_value=0;history_confidence=0;
    source_updated=0;held=0;hold_response=0;admitted=0;replayed=0;retried=0;value_validated=0;order_validated=0;
    prediction_retired=0;actual_response_seen=0;physical_actual=0;held_id=0;hold_ticks=0;
    route_seen=0;capture_seen=0;consumer_seen=0;cancel_seen=0;
    case_checks=0;case_cycles=0;case_records=0;case_trains=0;case_predictions=0;case_routes=0;case_captures=0;
    case_consumers=0;case_replays=0;case_writes=0;case_serial=0;validation_cycle=0;route_cycle=0;capture_cycle=0;consumer_cycle=0;replay_cycle=0;trace_index=0;
    make_program();repeat(5)@(posedge clk);@(negedge clk);#1;
    reference_image=new();foreach(image.bytes[a])begin reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;
    check(held&&source_updated&&actual_response_seen&&case_writes==5&&case_serial==5&&authorized_stores.num()==0,
      "CPU15_PC_MEMORY_INVENTORY","independent physical/coherent program effects are incomplete");
    check(model.x[5]==expected_actual&&model.x[6]==expected_output&&model.memory.read(OUTPUT_DATA,8)==expected_output&&
      fabric.model_word(OUTPUT_DATA)==expected_output,"CPU15_PC_FINAL_STATE","architectural result or coherent memory bytes differ from independent expectation");
    if(enabled)begin
      check(case_predictions==1&&value_validated&&route_seen&&consumer_token!=0&&case_routes>=1&&
        case_trains==(kind==2?64'd7:64'd4),"CPU15_PC_REQUIRED_MECHANISM","prediction, real source route, validation or committed training missing");
      if(changed!=0)begin
        check(replayed&&retried&&case_replays==1&&!prediction_retired&&owners[victim_token].killed&&owners[consumer_token].killed,
          "CPU15_PC_REQUIRED_REPLAY","wrong prediction failed to cancel both dynamic owners and re-execute");
        if(before_consumer!=0)check(!capture_seen&&!consumer_seen&&cancel_seen&&validation_cycle<replay_cycle,
          "CPU15_PC_CANCEL_INFLIGHT","validation-first mismatch failed to cancel the in-flight speculative operand route");
      end else begin
        check(prediction_retired&&!replayed&&capture_seen&&consumer_seen,"CPU15_PC_REQUIRED_COMMIT","correct prediction did not finish its real consumer and validated retirement");
        if(before_consumer!=0)check(validation_cycle<capture_cycle&&capture_cycle<consumer_cycle,
          "CPU15_PC_VALIDATION_FIRST","correct actual validation did not precede delayed speculative capture and consumer completion");
      end
      if(before_consumer==0)check(route_cycle<capture_cycle&&capture_cycle<consumer_cycle&&consumer_cycle<validation_cycle,
        "CPU15_PC_CONSUMER_FIRST","consumer did not finish before actual validation");
      check(history_confidence==(changed!=0?0:3),"CPU15_PC_CONFIDENCE_END","committed truth failed to reset/saturate independent confidence model");
      cell_index=kind*4+changed*2+before_consumer;check(!cell_hit[cell_index],"CPU15_PC_DUPLICATE_CELL","matrix cell_index executed twice");
      cell_hit[cell_index]=1;coverage_count++;matrix.sample(cell_index);
    end else check(!admitted&&case_predictions==0&&case_routes==0&&case_captures==0&&!replayed&&case_trains==0,
      "CPU15_PC_DISABLED","disabled baseline guessed or trained values");
    check(prediction_debug.predictions==case_predictions&&prediction_debug.replays==case_replays&&prediction_debug.trains==case_trains,
      "CPU15_PC_COUNTERS","public mechanism counters differ from independently accepted events");
    $display("CPU15_PC_CASE case=%0d kind=%0d changed=%0d before=%0d enabled=%0d cycles=%0d checks=%0d records=%0d routes=%0d captures=%0d consumers=%0d replays=%0d validation_cycle=%0d route_cycle=%0d capture_cycle=%0d consumer_cycle=%0d replay_cycle=%0d canceled=%0d",
      case_id,kind,changed,before_consumer,enabled,case_cycles,case_checks,case_records,case_routes,case_captures,case_consumers,case_replays,
      validation_cycle,route_cycle,capture_cycle,consumer_cycle,replay_cycle,cancel_seen);
    $fflush();completed++;case_id++;active=0;
  endtask

  initial begin
    trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_POLICY_CONSUMERS_BEGIN seed=%0d width=%0d",seed,WIDTH);$fflush();
    for(int k=0;k<4;k++)for(int c=0;c<2;c++)run_case(k,c,0,0);
    for(int k=0;k<4;k++)for(int c=0;c<2;c++)for(int t=0;t<2;t++)run_case(k,c,t,1);
    if(failed||completed!=24||coverage_count!=16)$fatal(1,"CPU15_PC_MATRIX an observed consumer/timing matrix cell is missing");
    $display("CPU15_POLICY_CONSUMERS_PASS cases=%0d cells=%0d checks=%0d cycles=%0d records=%0d comparisons=%0d predictions=%0d trains=%0d reads=%0d writes=%0d coherent_stores=%0d",
      completed,coverage_count,checks,cycles,records,comparisons,predictions,trains,reads,writes,serial_stores);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU15_PC_WATCHDOG");end
endmodule
