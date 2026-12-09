`timescale 1ns/1ps
// Actual fetched-program CPU15 campaign. All expectations come from accepted
// public events, an independent RV64 interpreter and coherent byte oracle.
module cpu15_runahead_inherited_prediction_tb #(parameter int WIDTH=6,ENTRIES=16);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_wave2_cov_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h80,ADD_PC=LOAD_PC+4,STORE_PC=LOAD_PC+8;
  localparam logic[63:0] POINTER_TARGET=DATA+64'h100,BRANCH_TARGET=LOAD_PC+12;
  localparam int EXPECTED_ARCH_RECORDS=27,HOLD_CYCLES=64;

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
  retire_t retired[WIDTH],baseline_correct[$],baseline_changed[$],baseline_branch[$],baseline_address[$];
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

  cpu15_runahead_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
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
  assign snoop=fabric.ev.valid&&fabric.ev.master==1&&fabric.ev.request.kind==MEM_WRITE&&!fabric.ev.response.error;
  assign snoop_address=fabric.ev.request.addr;

  rv64_memory image,reference_image;
  rv64_model model;
  cpu15_wave2_coverage coverage;
  typedef struct packed {
    uop_t uop;
    logic[7:0] physical;
    logic[2:0][63:0] source_token;
    bit killed,retired,actual_seen,actual_fault;
    logic[63:0] actual_value;
  } owner_record_t;
  owner_record_t owners[longint unsigned];
  longint unsigned pending_owners[$];
  // A separate architectural-to-physical lifetime ledger. Its only inputs
  // are accepted rename, retirement and recovery events, never DUT readiness.
  logic[63:0] renamed_token[32],committed_token[32];
  logic[7:0] renamed_physical[32],committed_physical[32];
  bit physical_free[48];
  bit authorized_stores[int unsigned];
  value_prediction_owner_t prediction_owner;
  bit prediction_live,actual_validated,order_validated,early_issue,early_result,early_store_data;
  bit hold_response,hold_seen,source_updated,peer_sent,peer_returned,snoop_seen,replayed,retry_seen;
  bit victim_retired,history_valid,victim_response_seen;
  logic[15:0] victim_request_id;
  logic[63:0] victim_response_value;
  logic[63:0] victim_token,victim_add_token,victim_store_token,retry_token,history_value;
  logic[63:0] expected_final_value,expected_final_consumer,expected_prediction_value,finish_pc,next_token;
  logic[63:0] victim_branch_token,victim_child_token,expected_branch_next[longint unsigned];
  bit early_branch_issue,early_branch_result,branch_preserved,branch_preserved_pending;
  bit early_child_agu,early_child_cache,child_physical_seen,child_actual_seen,retry_child_actual_seen;
  bit child_response_buffered,child_late_delivered,child_capture_pending,release_child_response;
  logic[15:0] child_request_id;
  mem_rsp_t buffered_child_response;
  logic intercept_child_response;
  int history_confidence,seed=1,case_id,hold_ticks,trace_index;
  longint unsigned checks,cycles,architectural_records,trace_comparisons,physical_reads,physical_writes,coherent_stores;
  longint unsigned predictions,predicted_captures,early_issues,early_results,early_store_captures,validations,replays,trains,suppressed_retries;
  longint unsigned branch_issues,branch_results,branch_redirects,address_agu,address_cache,address_physical,late_responses,memory_after_validation;
  longint unsigned case_cycles,case_checks,case_records,case_predictions,case_uses,case_validations,case_replays,case_trains;
  longint unsigned case_physical_writes,case_coherent_stores,retired_loads;
  int completed_cases;

  // Only the address-replay case uses a real one-entry transport delay. The
  // payload is copied from an accepted coherent response without alteration;
  // this releases the serialized fabric so its peer can generate a real snoop.
  assign intercept_child_response=case_id==9&&child_physical_seen&&!child_late_delivered&&
    !child_response_buffered&&fabric_rsp_valid&&fabric_response.id==child_request_id;
  assign rsp_valid=child_response_buffered?release_child_response:(fabric_rsp_valid&&!hold_response&&!intercept_child_response);
  assign fabric_rsp_ready=intercept_child_response?!child_response_buffered:
    (rsp_ready&&!hold_response&&!child_response_buffered);
  assign response=child_response_buffered?buffered_child_response:fabric_response;

  function automatic bit branch_case();return case_id==5||case_id==6;endfunction
  function automatic bit address_case();return case_id>=7;endfunction
  function automatic bit mismatch_case();return case_id==3||case_id==6;endfunction
  function automatic bit order_case();return case_id==4||case_id==9;endfunction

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
  task automatic put_instruction(input logic[63:0] address,input logic[31:0] instruction);
    image.write(address,64'(instruction),4);
  endtask
  task automatic make_program(input bit changed);
    logic[63:0] cursor;
    image=new();cursor=BASE;
    image.write(DATA,expected_prediction_value,8);image.write(OUTPUT_DATA,0,8);
    if(address_case())image.write(POINTER_TARGET,7,8);
    put_instruction(cursor,32'h00004517);cursor+=4; // AUIPC x10,4.
    put_instruction(cursor,ref_i(64,10,0,11));cursor+=4;
    put_instruction(cursor,ref_i(3,0,0,7));cursor+=4;
    put_instruction(cursor,address_case()?ref_i(256,10,0,12):ref_i(changed?9:7,0,0,12));cursor+=4;
    if(branch_case())begin put_instruction(cursor,ref_i(7,0,0,13));cursor+=4;end
    repeat(3)begin put_instruction(cursor,ref_jump(int'(LOAD_PC-cursor),1));cursor+=4;end
    put_instruction(cursor,store64(0,12,10));cursor+=4;
    // Prevent the victim from completing by older-store forwarding before it
    // reaches the head. This is a real architectural fence, not a DUT poke.
    put_instruction(cursor,32'h0ff0000f);cursor+=4;
    put_instruction(cursor,ref_jump(int'(LOAD_PC-cursor),1));cursor+=4;
    finish_pc=cursor;put_instruction(cursor,32'h00100073); // EBREAK.
    put_instruction(LOAD_PC,load64(0,10,5));
    if(branch_case())begin
      put_instruction(ADD_PC,ref_branch(8,5,0)|(32'd13<<20)); // BEQ x5,x13 skips the add on predicted7.
      put_instruction(STORE_PC,ref_r(0,7,5,0,6));
      put_instruction(BRANCH_TARGET,store64(0,6,11));
      put_instruction(BRANCH_TARGET+4,32'h00008067);
    end else begin
      put_instruction(ADD_PC,address_case()?load64(0,5,6):ref_r(0,7,5,0,6));
      put_instruction(STORE_PC,store64(0,6,11));
      put_instruction(STORE_PC+4,32'h00008067); // JALR x0,0(x1).
    end
  endtask

  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write,
      "CPU15_W2_STORE_AUTHORIZATION","physical write is not the next independent architectural instruction");
    check(expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&observed.size==3,
      "CPU15_W2_STORE_AUTHORIZATION","physical address, size or mask differs from decoded instruction");
    for(int b=0;b<8;b++)if(observed.wstrb[b])check(expected.mem_wdata[8*b+:8]==observed.wdata[8*b+:8],
      "CPU15_W2_STORE_AUTHORIZATION","physical bytes differ from independent architectural operands");
    check(!prediction_live,"CPU15_W2_STORE_VISIBILITY","store escaped an unretired head prediction");
    check(!authorized_stores.exists(int'(observed.id)),"CPU15_W2_STORE_IDENTITY","physical store ID reused within epoch");
    authorized_stores[int'(observed.id)]=1;
  endtask

  task automatic verify_public_live_set();
    int count,found;
    count=0;
    for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
      count++;
      check(owners.exists(live[e].token)&&!owners[live[e].token].killed&&!owners[live[e].token].retired,
        "CPU15_W2_LIVE_OWNER","live ROB token was not an independently accepted surviving allocation");
      check(live[e].uop.pc==owners[live[e].token].uop.pc,"CPU15_W2_LIVE_OWNER","live owner changed its PC");
      if(live[e].head)check(pending_owners.size()>0&&live[e].token==pending_owners[0],
        "CPU15_W2_HEAD_OWNER","head differs from independent allocation/retirement/recovery queue");
    end
    check(count==pending_owners.size(),"CPU15_W2_LIVE_POPULATION","ROB population differs from independent live queue");
    foreach(pending_owners[q])begin
      found=0;for(int e=0;e<ENTRIES;e++)if(live[e].valid&&live[e].token==pending_owners[q])found++;
      check(found==1,"CPU15_W2_LIVE_IDENTITY","accepted owner missing or duplicated in live ROB");
    end
  endtask

  task automatic rebuild_rename_ledger();
    for(int p=0;p<48;p++)physical_free[p]=1;
    for(int r=0;r<32;r++)begin
      // Public source_token identifies an unretired producer. A committed
      // architectural source has token zero while retaining its physical map.
      renamed_token[r]=0;renamed_physical[r]=committed_physical[r];
      physical_free[int'(committed_physical[r])]=0;
    end
    foreach(pending_owners[q])begin
      longint unsigned token;
      token=pending_owners[q];
      if(owners[token].uop.destination_valid&&!owners[token].uop.destination_fp&&owners[token].uop.destination!=0)begin
        renamed_token[owners[token].uop.destination]=token;
        renamed_physical[owners[token].uop.destination]=owners[token].physical;
        physical_free[int'(owners[token].physical)]=0;
      end
    end
  endtask

  always @(posedge clk)if(rst_n&&active)begin : monitor
    allocation_t allocation_sample[WIDTH];
    value_prediction_debug_t debug_sample;
    logic recovery_sample,inclusive_sample;
    logic[63:0] cutoff_sample,recovery_pc_sample;
    bit predicted_commit,order_collision;
    int retired_eligible,removed;
    longint unsigned token;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);
    check(case_cycles<20000,"CPU15_W2_TIMEOUT","actual core did not reach terminal architectural trap");
    verify_public_live_set();
    for(int lane=0;lane<WIDTH;lane++)allocation_sample[lane]=allocated[lane];
    debug_sample=prediction_debug;recovery_sample=recover_valid;inclusive_sample=recover_inclusive;
    cutoff_sample=recover_token;recovery_pc_sample=recover_pc;
    if(trace_enabled)begin
      if(debug_sample.admitted||debug_sample.actual_validated||debug_sample.order_validated||
        debug_sample.order_revoked||debug_sample.replay_accepted||debug_sample.trained)
        $display("CPU15_W2_TRACE case=%0d cycle=%0d prediction=%0d admit=%0d actual=%0d order=%0d revoke=%0d replay=%0d train=%0d value=%0d",
          case_id,case_cycles,debug_sample.owner.token,debug_sample.admitted,debug_sample.actual_validated,
          debug_sample.order_validated,debug_sample.order_revoked,debug_sample.replay_accepted,debug_sample.trained,debug_sample.actual_value);
      for(int lane=0;lane<WIDTH;lane++)if(allocation_sample[lane].valid)
        $display("CPU15_W2_TRACE case=%0d cycle=%0d allocation=%0d pc=%h src0=%0d src1=%0d physical=%0d",
          case_id,case_cycles,allocation_sample[lane].token,allocation_sample[lane].uop.pc,
          allocation_sample[lane].source_token[0],allocation_sample[lane].source_token[1],allocation_sample[lane].physical_destination);
      if(req_valid&&req_ready)$display("CPU15_W2_TRACE case=%0d cycle=%0d request=%0d kind=%0d address=%h data=%0d",
        case_id,case_cycles,request.id,request.kind,request.addr,request.wdata);
      if(memory_result.valid&&memory_result_ready)$display("CPU15_W2_TRACE case=%0d cycle=%0d actual_owner=%0d data=%0d",
        case_id,case_cycles,memory_result.token,memory_result.value);
      if(recovery_sample)$display("CPU15_W2_TRACE case=%0d cycle=%0d recover=%0d inclusive=%0d pc=%h",
        case_id,case_cycles,cutoff_sample,inclusive_sample,recovery_pc_sample);
    end
    predicted_commit=debug_sample.tracker_commit;
    // The coherence oracle creates this obligation without consulting the
    // DUT's verdict. Equal data cannot legalize an invalidated load order.
    order_collision=order_case()&&prediction_live&&actual_validated&&order_validated&&
      snoop&&snoop_address==DATA;
    if(order_collision)check(commit_ready&&debug_sample.order_revoked&&
      !debug_sample.tracker_commit&&!debug_sample.tracker_train&&!debug_sample.trained,
      "CPU15_W2_ORDER_COMMIT_GATE","real coherent revocation was not acknowledged before simultaneous commit eligibility");
    if(branch_preserved_pending)begin
      check(prediction_live&&debug_sample.active&&debug_sample.owner===prediction_owner&&
        !owners[victim_token].killed&&!owners[victim_token].retired,
        "CPU15_W2_BRANCH_PRESERVES_PREDICTION","younger branch recovery lost or replaced its older live prediction");
      branch_preserved_pending=0;branch_preserved=1;branch_redirects++;coverage.note_extension(2);
    end

    if(intercept_child_response&&fabric_rsp_valid&&fabric_rsp_ready)begin
      check(case_id==9&&!child_capture_pending&&!child_response_buffered&&
        fabric_response.id==child_request_id&&!fabric_response.error&&fabric_response.rdata==7,
        "CPU15_W2_CHILD_RESPONSE_ORIGIN","delayed response was not the genuine accepted coherent child read");
      buffered_child_response=fabric_response;child_capture_pending=1;
    end
    if(child_response_buffered&&rsp_valid&&rsp_ready)begin
      check(replayed&&owners[victim_child_token].killed&&!child_actual_seen&&!child_late_delivered&&
        response===buffered_child_response&&response.id==child_request_id&&response.rdata==7,
        "CPU15_W2_KILLED_RESPONSE_DRAIN","old physical read did not return unchanged after its architectural owner was killed");
      child_late_delivered=1;late_responses++;coverage.note_extension(9);
    end

    if(hold_seen&&!victim_response_seen&&rsp_valid&&rsp_ready&&response.id==victim_request_id)begin
      check(!response.error,"CPU15_W2_VICTIM_RESPONSE","held data response unexpectedly faulted");
      victim_response_seen=1;victim_response_value=response.rdata;
    end

    if(memory_result.valid&&memory_result_ready&&owners.exists(memory_result.token))begin
      if(case_id==9&&replayed)check(memory_result.token!=victim_child_token,
        "CPU15_W2_STALE_CHILD_COMPLETION","killed physical child response became an accepted architectural completion");
      if(!owners[memory_result.token].killed&&!owners[memory_result.token].retired)begin
        check(!owners[memory_result.token].actual_seen,"CPU15_W2_ACTUAL_DUPLICATE","live memory owner completed more than once");
        owners[memory_result.token].actual_seen=1;owners[memory_result.token].actual_value=memory_result.value;
        owners[memory_result.token].actual_fault=memory_result.fault;
        if(address_case()&&hold_seen&&owners[memory_result.token].uop.pc==ADD_PC)begin
          check(!memory_result.fault&&memory_result.value==7,
            "CPU15_W2_CHILD_ACTUAL_VALUE","dependent load actual data differs from the independent external byte image");
          if(owners[memory_result.token].source_token[0]==victim_token)begin
            check(!replayed,"CPU15_W2_STALE_CHILD_COMPLETION","old child completed after inclusive recovery");
            victim_child_token=memory_result.token;child_actual_seen=1;
            if(value_prediction_enable)begin
              check(actual_validated&&prediction_live&&!victim_retired,
                "CPU15_W2_ADDRESS_VALIDATION_TIMING","dependent memory completed outside the validated but unretired parent window");
              memory_after_validation++;coverage.note_extension(7);
            end
          end else if(replayed)retry_child_actual_seen=1;
        end
      end
    end
    if(debug_sample.admitted)begin
      check(value_prediction_enable&&pending_owners.size()>0&&debug_sample.owner.token==pending_owners[0],
        "CPU15_W2_PREDICTION_OWNER","prediction does not belong to independently oldest accepted owner");
      token=debug_sample.owner.token;
      check(owners.exists(token)&&owners[token].uop.pc==LOAD_PC&&!owners[token].actual_seen,
        "CPU15_W2_PREDICTION_ADMISSION","prediction admitted without the intended live incomplete LD");
      check(debug_sample.owner.epoch==0&&debug_sample.owner.hart==0&&debug_sample.owner.domain==0&&debug_sample.owner.generation==token&&
        debug_sample.owner.physical==owners[token].physical,"CPU15_W2_PREDICTION_IDENTITY","full producer identity differs from real rename allocation");
      check(!prediction_live&&history_valid&&retired_loads>=3&&history_confidence>=2&&debug_sample.lookup_hit&&
        debug_sample.prediction_eligible&&debug_sample.predicted_value==history_value&&debug_sample.confidence==2'(history_confidence),
        "CPU15_W2_COMMITTED_HISTORY","prediction differs from independently committed same-PC observations");
      prediction_owner=debug_sample.owner;prediction_live=1;victim_token=token;
      case_predictions++;predictions++;coverage.note_mechanism(0);coverage.note_mechanism(1);coverage.note_identity(0);
    end
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)if(prediction_use[e][s].valid)begin
      token=prediction_use[e][s].consumer_token;
      check(value_prediction_enable&&prediction_live&&prediction_use[e][s].owner===prediction_owner,
        "CPU15_W2_CAPTURE_OWNER","speculative capture changed complete producer ownership");
      check(owners.exists(token)&&!owners[token].killed&&owners[token].source_token[s]==victim_token&&
        prediction_use[e][s].source_index==2'(s)&&prediction_use[e][s].value==expected_prediction_value,
        "CPU15_W2_CAPTURE_SOURCE","capture is not an allocated matching source generation/value");
      check(!owners[victim_token].actual_seen,"CPU15_W2_CAPTURE_AFTER_ACTUAL","claimed prediction use followed authoritative completion");
      case_uses++;predicted_captures++;coverage.note_identity(1);
      if(owners[token].uop.pc==ADD_PC)begin
        if(case_id<5)victim_add_token=token;
        else if(branch_case())victim_branch_token=token;
        else victim_child_token=token;
      end
    end
    for(int p=0;p<FU_COUNT;p++)if(issues[p].valid&&issue_ready[p])begin
      token=issues[p].token;
      check(owners.exists(token)&&!owners[token].killed&&!owners[token].retired,
        "CPU15_W2_ISSUE_OWNER","execution accepted a nonexistent or canceled owner");
      if(case_id<5&&issues[p].uop.pc==ADD_PC&&issues[p].source_token[0]==victim_token&&victim_token!=0&&!owners[victim_token].actual_seen)begin
        check(value_prediction_enable&&prediction_live&&issues[p].operand[0]==7&&issues[p].operand[1]==3,
          "CPU15_W2_EARLY_OPERANDS","real early ALU did not consume predicted7 and architectural3");
        victim_add_token=token;early_issue=1;early_issues++;coverage.note_mechanism(2);
      end
      if(branch_case()&&issues[p].uop.pc==ADD_PC)begin
        expected_branch_next[token]=issues[p].operand[0]==issues[p].operand[1]?BRANCH_TARGET:ADD_PC+4;
        if(issues[p].source_token[0]==victim_token&&victim_token!=0&&!owners[victim_token].actual_seen)begin
          check(value_prediction_enable&&prediction_live&&issues[p].operand[0]==7&&issues[p].operand[1]==7,
            "CPU15_W2_BRANCH_OPERANDS","real early branch did not consume predicted7 and independently initialized7");
          victim_branch_token=token;early_branch_issue=1;branch_issues++;coverage.note_extension(0);
        end
      end
    end
    for(int p=0;p<FU_COUNT;p++)if(branch_case()&&results[p].valid&&result_ready[p]&&expected_branch_next.exists(results[p].token))begin
      check(!results[p].fault&&results[p].next_pc==expected_branch_next[results[p].token],
        "CPU15_W2_BRANCH_CAUSE","accepted branch result differs from its observed operands and encoded target");
      if(results[p].token==victim_branch_token&&!owners[victim_token].actual_seen)begin
        check(early_branch_issue&&results[p].next_pc==BRANCH_TARGET,
          "CPU15_W2_BRANCH_CAUSE","early branch resolution lacks the real predicted taken-branch execution");
        early_branch_result=1;branch_results++;coverage.note_extension(1);
      end
    end
    for(int p=0;p<2;p++)if(address_case()&&agu_events[p].valid&&owners.exists(agu_events[p].token)&&
      owners[agu_events[p].token].uop.pc==ADD_PC&&agu_events[p].source_token==victim_token&&victim_token!=0)begin
      check(!agu_events[p].store&&agu_events[p].address==POINTER_TARGET&&agu_events[p].value==POINTER_TARGET,
        "CPU15_W2_SPECULATIVE_ADDRESS","real dependent AGU did not use the independently predicted pointer and zero offset");
      victim_child_token=agu_events[p].token;
      if(!owners[victim_token].actual_seen)begin
        check(value_prediction_enable&&prediction_live,"CPU15_W2_ADDRESS_WITHOUT_PREDICTION","disabled or inactive prediction produced an early dependent address");
        early_child_agu=1;address_agu++;coverage.note_extension(4);
      end
    end
    if(address_case()&&cache_accept.valid&&victim_child_token!=0&&cache_accept.token==victim_child_token)begin
      check(!cache_accept.store&&cache_accept.address==POINTER_TARGET,
        "CPU15_W2_SPECULATIVE_CACHE_REQUEST","dependent cache transaction used the wrong access kind or physical address");
      if(!owners[victim_token].actual_seen)begin
        check(value_prediction_enable&&prediction_live&&early_child_agu,
          "CPU15_W2_SPECULATIVE_CACHE_REQUEST","early cache acceptance lacks an independently checked predicted AGU transfer");
        early_child_cache=1;address_cache++;coverage.note_extension(5);
      end
    end
    for(int p=0;p<FU_COUNT;p++)if(results[p].valid&&result_ready[p]&&results[p].token==victim_add_token&&victim_add_token!=0)begin
      check(!results[p].fault&&results[p].value==10,"CPU15_W2_EARLY_RESULT","real dependent ALU result differs from 7+3");
      if(!owners[victim_token].actual_seen)begin
        check(early_issue,"CPU15_W2_EARLY_RESULT_OWNER","early result lacks an accepted early real execution");
        early_result=1;early_results++;coverage.note_mechanism(3);
      end
    end
    if(store_data_events[0].valid&&victim_add_token!=0&&store_data_events[0].source_token==victim_add_token)begin
      token=store_data_events[0].token;
      check(owners.exists(token)&&owners[token].uop.pc==STORE_PC&&store_data_events[0].value==10,
        "CPU15_W2_DEPENDENT_STORE_DATA","real store data does not match independently observed speculative ALU");
      if(!owners[victim_token].actual_seen)begin
        victim_store_token=token;early_store_data=1;early_store_captures++;coverage.note_mechanism(4);
      end
    end
    if(debug_sample.actual_validated)begin
      check(prediction_live&&debug_sample.owner===prediction_owner&&owners[victim_token].actual_seen&&
        victim_response_seen&&debug_sample.actual_value==victim_response_value&&
        debug_sample.actual_value==owners[victim_token].actual_value&&debug_sample.actual_fault==owners[victim_token].actual_fault,
        "CPU15_W2_VALIDATED_ACTUAL_OWNER","validation was not derived from the accepted authoritative full owner");
      check(debug_sample.actual_match==(debug_sample.actual_value==expected_prediction_value)&&!debug_sample.actual_fault,
        "CPU15_W2_VALUE_VALIDATION","equality/fault classification differs from actual load");
      check(!actual_validated,"CPU15_W2_VALIDATION_DUPLICATE","same prediction validated twice");
      actual_validated=1;case_validations++;validations++;coverage.note_identity(2);
    end
    if(debug_sample.order_validated)begin
      check(prediction_live&&debug_sample.owner===prediction_owner&&victim_response_seen,
        "CPU15_W2_ORDER_OWNER","positive order verdict precedes the real physical data response or changes owner");
      order_validated=1;
    end
    if(debug_sample.order_revoked)begin
      check(order_collision&&prediction_live&&debug_sample.owner===prediction_owner&&actual_validated&&order_validated&&
        debug_sample.actual_value==expected_prediction_value&&snoop&&snoop_address==DATA,
        "CPU15_W2_ORDER_REVOCATION","negative order verdict does not match real equal-value coherent collision");
      check(!debug_sample.tracker_commit&&!debug_sample.tracker_train,
        "CPU15_W2_ORDER_COMMIT_GATE","equal value plus illegal order committed or trained");
      order_validated=0;
    end
    if(debug_sample.replay_accepted)begin
      check(prediction_live&&debug_sample.owner===prediction_owner&&recovery_sample&&inclusive_sample&&
        cutoff_sample==victim_token&&recovery_pc_sample==LOAD_PC,
        "CPU15_W2_REPLAY_IDENTITY","tracker acknowledgment did not restore the actual inclusive owner/PC");
      check((mismatch_case()&&debug_sample.replay_reason==1)||(order_case()&&debug_sample.replay_reason==2),
        "CPU15_W2_REPLAY_REASON","replay does not correspond to the real value/order failure");
      if(case_id<5)check(early_issue&&early_result&&early_store_data,"CPU15_W2_RECOVERY_WITHOUT_CONSUMERS","recovery case never executed its speculative dependency chain");
      else if(branch_case())check(early_branch_issue&&early_branch_result&&branch_preserved,
        "CPU15_W2_BRANCH_RECOVERY","value failure did not follow a real younger branch redirect preserving the parent");
      else check(early_child_agu&&early_child_cache&&child_physical_seen&&child_response_buffered&&!child_actual_seen,
        "CPU15_W2_ADDRESS_RECOVERY","order recovery lacked a real outstanding child memory transaction");
      replayed=1;case_replays++;replays++;coverage.note_mechanism(mismatch_case()?6:7);
    end
    if(debug_sample.retry_suppressed)begin retry_seen=1;suppressed_retries++;end
    if(prediction_live&&actual_validated&&!commit_ready)coverage.note_barrier(1);
    if(hold_response&&early_issue)coverage.note_barrier(0);
    if(case_id==3&&prediction_live&&early_store_data&&!owners[victim_token].actual_seen)coverage.note_barrier(2);

    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;case_physical_writes++;end
      else begin
        check(request.kind==MEM_READ,"CPU15_W2_BUS_KIND","unexpected physical request kind in plain integer program");physical_reads++;
        if(source_updated&&!hold_seen&&request.addr==DATA)begin
          check(pending_owners.size()>0&&owners[pending_owners[0]].uop.pc==LOAD_PC,
            "CPU15_W2_VICTIM_HEAD","victim demand did not belong to the independent ROB-head LD");
          if(!value_prediction_enable)victim_token=pending_owners[0];
          check(victim_token==pending_owners[0],"CPU15_W2_VICTIM_OWNER","held response differs from admitted prediction owner");
          hold_seen=1;hold_response=1;hold_ticks=0;victim_request_id=request.id;
        end
        if(address_case()&&hold_seen&&!child_physical_seen&&request.addr==POINTER_TARGET)begin
          check(victim_child_token!=0&&owners.exists(victim_child_token)&&
            owners[victim_child_token].source_token[0]==victim_token&&!owners[victim_child_token].killed&&
            victim_response_seen&&!owners[victim_token].retired,
            "CPU15_W2_CHILD_PHYSICAL_OWNER","external child read is not bound to the real unretired parent and accepted dependent owner");
          if(value_prediction_enable)begin
            check(prediction_live&&actual_validated&&early_child_agu&&early_child_cache,
              "CPU15_W2_CHILD_PHYSICAL_TIMING","serialized child transaction lacks early predicted address/cache acceptance and parent validation");
            address_physical++;coverage.note_extension(6);
          end
          child_physical_seen=1;child_request_id=request.id;
        end
      end
    end
    if(peer_valid&&peer_ready)peer_sent=1;
    if(peer_rsp_valid)begin check(peer_sent&&!peer_response.error,"CPU15_W2_COHERENT_PEER","peer write failed or returned without accepted request");peer_returned=1;end

    #1;
    if(order_collision)for(int lane=0;lane<WIDTH;lane++)check(!retired[lane].valid,
      "CPU15_W2_ORDER_COMMIT_GATE","architectural retirement occurred on the independently required revocation edge");
    if(order_collision&&case_id==9)begin
      check(child_response_buffered&&!child_actual_seen&&!owners[victim_child_token].retired,
        "CPU15_W2_CHILD_REVOCATION_RETIREMENT","pending child acquired architectural visibility on its parent's revocation edge");
      coverage.note_extension(11);
    end
    retired_eligible=0;
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      retire_t observed;
      string error_text;
      token=retired_token[lane];observed=retired[lane];
      if(trace_enabled)$display("CPU15_W2_TRACE case=%0d cycle=%0d retire=%0d pc=%h rd=%0d data=%0d trap=%0d",
        case_id,case_cycles,token,observed.pc,observed.rd,observed.rd_data,observed.trap);
      check(commit_ready,"CPU15_W2_RETIRE_BACKPRESSURE","architectural retirement ignored external hold");
      check(pending_owners.size()>0&&token==pending_owners[0]&&owners.exists(token)&&!owners[token].killed,
        "CPU15_W2_RETIRE_OWNER","retired owner differs from independent oldest live instruction");
      if(lane>0)check(retired[lane-1].valid,"CPU15_W2_RETIRE_PREFIX","gap in architectural retirement prefix");
      if(order_collision)check(token!=victim_token,"CPU15_W2_ORDER_COMMIT_GATE","prediction retired on real coherence-revocation edge");
      if(token==victim_token&&value_prediction_enable)begin
        check(!replayed&&predicted_commit&&actual_validated&&order_validated&&debug_sample.actual_match,
          "CPU15_W2_RETIRE_VALIDATION","predicted owner retired without actual and order validation");
        victim_retired=1;coverage.note_mechanism(5);coverage.note_completion(0);
      end
      error_text=model.check(observed);
      check(error_text=="","CPU15_W2_ARCH_MISMATCH",error_text);
      if(case_id==0)baseline_correct.push_back(observed);
      else if(case_id==2)baseline_changed.push_back(observed);
      else if(case_id==5)baseline_branch.push_back(observed);
      else if(case_id==7)baseline_address.push_back(observed);
      else begin
        if(case_id==3)begin
          check(trace_index<baseline_changed.size()&&observed===baseline_changed[trace_index],
            "CPU15_W2_BASELINE_TRACE","enabled changed-value trace differs from disabled architectural execution");
        end else if(case_id==6)check(trace_index<baseline_branch.size()&&observed===baseline_branch[trace_index],
            "CPU15_W2_BASELINE_TRACE","predicted branch execution differs from the disabled truth-derived control-flow trace");
        else if(address_case())check(trace_index<baseline_address.size()&&observed===baseline_address[trace_index],
            "CPU15_W2_BASELINE_TRACE","predicted dependent address execution differs from the disabled true-memory trace");
        else check(trace_index<baseline_correct.size()&&observed===baseline_correct[trace_index],
            "CPU15_W2_BASELINE_TRACE","enabled trace differs from disabled equal-value architectural execution");
        trace_comparisons++;
      end
      trace_index++;architectural_records++;case_records++;owners[token].retired=1;
      void'(pending_owners.pop_front());
      if(observed.rd_write)begin
        check(owners[token].uop.destination==observed.rd&&owners[token].physical<48&&
          !physical_free[int'(owners[token].physical)],"CPU15_W2_RENAME_RETIREMENT","retiring destination has no live physical allocation");
        physical_free[int'(committed_physical[observed.rd])]=1;
        committed_physical[observed.rd]=owners[token].physical;committed_token[observed.rd]=token;
        if(renamed_token[observed.rd]==token)renamed_token[observed.rd]=0;
      end
      if(!observed.trap&&observed.insn[6:0]==7'h03&&observed.insn[14:12]==3)begin
        retired_eligible++;
        if(value_prediction_enable)begin
          check(debug_sample.trained&&debug_sample.train_token==token&&debug_sample.train_pc==observed.pc&&debug_sample.train_value==observed.rd_data,
            "CPU15_W2_COMMITTED_TRAINING","predictor training does not exactly match real LD retirement");
        end
      end
      if(observed.pc==LOAD_PC&&!observed.trap)begin
        retired_loads++;
        if(value_prediction_enable)begin
          if(history_valid&&history_value==observed.rd_data)history_confidence=history_confidence<3?history_confidence+1:3;
          else history_confidence=0;
          history_valid=1;history_value=observed.rd_data;
        end
        if(replayed&&token!=victim_token)begin
          check(retry_seen&&observed.rd_data==expected_final_value,"CPU15_W2_RETRY_RETIREMENT","failed instance did not re-execute with suppressed prediction and true data");
          retry_token=token;coverage.note_completion(mismatch_case()?1:2);
        end
      end
      if(case_id==6&&replayed&&observed.pc==ADD_PC&&!observed.trap&&token!=victim_branch_token)begin
        check(observed.next_pc==ADD_PC+4&&retry_token!=0,
          "CPU15_W2_BRANCH_RETRY_PATH","actual9 retry did not take the independent not-equal fall-through path");
        coverage.note_extension(3);
      end
      if(case_id==9&&replayed&&observed.pc==ADD_PC&&!observed.trap)begin
        check(token!=victim_child_token&&child_late_delivered&&retry_child_actual_seen&&observed.rd_data==7,
          "CPU15_W2_ADDRESS_RETRY","child retry retired the old owner or data without a fresh actual completion");
        coverage.note_extension(10);
      end
      if(observed.trap)begin
        check(observed.pc==finish_pc&&observed.cause==3,"CPU15_W2_FINAL_TRAP","unexpected architectural trap");done=1;
      end
    end
    if(debug_sample.trained)begin
      check(value_prediction_enable&&retired_eligible==1,"CPU15_W2_COMMITTED_TRAINING","training has no unique actual eligible retirement");
      case_trains++;trains++;
    end
    if(predicted_commit)begin
      check(victim_retired&&debug_sample.tracker_train,"CPU15_W2_TRACKER_COMMIT","tracker commit was not the architectural owner retirement");
      prediction_live=0;
    end
    if(order_collision)begin
      check(!predicted_commit&&!debug_sample.trained,"CPU15_W2_ORDER_COMMIT_GATE","revocation edge produced commit or training");coverage.note_barrier(3);
    end
    if(recovery_sample)begin
      if(branch_case()&&prediction_live&&cutoff_sample==victim_branch_token&&!inclusive_sample)begin
        check(early_branch_result&&recovery_pc_sample==BRANCH_TARGET&&victim_token<victim_branch_token&&
          !owners[victim_token].actual_seen&&!debug_sample.replay_accepted,
          "CPU15_W2_BRANCH_REDIRECT_CAUSE","younger redirect was not caused by the independently observed predicted taken branch");
        branch_preserved_pending=1;
      end
      removed=0;
      for(int q=pending_owners.size();q>0;q--)begin
        token=pending_owners[q-1];
        if(token>cutoff_sample||(inclusive_sample&&token==cutoff_sample))begin
          owners[token].killed=1;pending_owners.delete(q-1);removed++;
        end
      end
      if(debug_sample.replay_accepted)begin
        if(case_id<5)check(removed>=3&&owners[victim_token].killed&&owners[victim_add_token].killed&&owners[victim_store_token].killed,
            "CPU15_W2_RECOVERY_CONSUMERS","actual recovery did not remove the load and executed dependent add/store owners");
        else if(branch_case())check(removed>=2&&owners[victim_token].killed&&owners[victim_branch_token].killed,
            "CPU15_W2_BRANCH_RECOVERY","inclusive recovery did not remove both the producer and executed branch");
        else begin
          check(removed>=2&&owners[victim_token].killed&&owners[victim_child_token].killed&&
            child_response_buffered&&!child_late_delivered&&!owners[victim_child_token].actual_seen,
            "CPU15_W2_ADDRESS_RECOVERY","inclusive recovery did not remove the owner of the buffered real child response");
          coverage.note_extension(8);
        end
        prediction_live=0;coverage.note_identity(3);
      end else if(prediction_live)check(!owners[victim_token].killed,"CPU15_W2_LOST_PREDICTION","other recovery discarded a prediction without resolving its tracker obligation");
      rebuild_rename_ledger();
    end
    for(int lane=0;lane<WIDTH;lane++)if(allocation_sample[lane].valid)begin
      owner_record_t owner;
      token=allocation_sample[lane].token;
      check(!recovery_sample&&token==next_token&&!owners.exists(token),"CPU15_W2_ALLOCATION_IDENTITY","dynamic owner reused, skipped or allocated during recovery");
      if(lane>0)check(allocation_sample[lane-1].valid,"CPU15_W2_ALLOCATION_PREFIX","gap in real rename allocation prefix");
      for(int source_id=0;source_id<3;source_id++)if(allocation_sample[lane].uop.source_used[source_id])begin
        check(!allocation_sample[lane].uop.source_fp[source_id]&&
          allocation_sample[lane].source_token[source_id]==renamed_token[allocation_sample[lane].uop.source_reg[source_id]],
          "CPU15_W2_RENAME_SOURCE","accepted source generation differs from independent architectural rename map");
      end
      if(allocation_sample[lane].uop.destination_valid&&!allocation_sample[lane].uop.destination_fp&&allocation_sample[lane].uop.destination!=0)begin
        int destination,physical;
        destination=int'(allocation_sample[lane].uop.destination);physical=int'(allocation_sample[lane].physical_destination);
        check(physical>0&&physical<48&&physical_free[physical]&&
          allocation_sample[lane].stale_destination==renamed_physical[destination],
          "CPU15_W2_RENAME_LIFETIME","accepted destination reused a live physical register or lost the prior mapping");
        physical_free[physical]=0;renamed_token[destination]=token;renamed_physical[destination]=8'(physical);
      end
      next_token++;owner='0;owner.uop=allocation_sample[lane].uop;owner.physical=allocation_sample[lane].physical_destination;
      owner.source_token=allocation_sample[lane].source_token;owners[token]=owner;pending_owners.push_back(token);
    end
  end

  // Public coherent serialization events are observed independently of the
  // core's tracker. The fixture maintains its own byte/reference ledger.
  always @(negedge clk)if(rst_n&&active)begin
    if(fabric.ev.valid&&!fabric.ev.response.error&&fabric.ev.request.kind==MEM_WRITE)begin
      if(fabric.ev.master==0)begin
        check(authorized_stores.exists(int'(fabric.ev.request.id)),"CPU15_W2_COHERENT_STORE_OWNER","coherent write had no independently authorized physical request");
        authorized_stores.delete(int'(fabric.ev.request.id));coherent_stores++;case_coherent_stores++;
        if(fabric.ev.request.addr==DATA)begin
          check(fabric.ev.new_word==expected_final_value,"CPU15_W2_SOURCE_UPDATE","real source update has wrong coherent value");source_updated=1;
        end
      end else begin
        check(order_case()&&fabric.ev.master==1&&fabric.ev.request.addr==DATA&&
          fabric.ev.new_word==expected_prediction_value&&actual_validated&&order_validated,
          "CPU15_W2_COHERENT_ORDER_EVENT","order-revocation stimulus was not a real equal-value peer serialization");snoop_seen=1;
      end
    end
    if(hold_response)begin
      hold_ticks++;
      if(hold_ticks>=HOLD_CYCLES)begin
        if(value_prediction_enable)begin
          if(case_id<5)check(early_issue&&early_result&&early_store_data,
            "CPU15_W2_PREDICTED_USE_BEFORE_ACTUAL","held real load response never overlapped accepted predicted ALU execution and dependent store data");
          else if(branch_case())check(early_branch_issue&&early_branch_result&&branch_preserved,
            "CPU15_W2_BRANCH_BEFORE_ACTUAL","held parent response did not overlap actual branch execution and a younger redirect preserving the parent");
          else check(early_child_agu&&early_child_cache,
            "CPU15_W2_ADDRESS_BEFORE_ACTUAL","held parent response did not overlap the real dependent AGU and accepted cache request");
        end else check(!early_issue&&!early_result&&!early_store_data&&!early_branch_issue&&!early_branch_result&&
          !early_child_agu&&!early_child_cache&&case_predictions==0,
          "CPU15_W2_DISABLED_EARLY_USE","disabled baseline executed a guessed value");
        hold_response=0;
      end
    end
    commit_ready=!(case_id==4&&hold_seen&&!snoop_seen);
    if(address_case()&&hold_seen)begin
      if(case_id==9)commit_ready=replayed?retry_child_actual_seen:snoop_seen;
      else commit_ready=child_actual_seen;
    end
    if(child_capture_pending)child_response_buffered=1;
    if(child_late_delivered)child_response_buffered=0;
    release_child_response=child_response_buffered&&replayed;
    if(peer_sent)peer_valid=0;
    if(order_case()&&actual_validated&&order_validated&&!peer_sent&&!peer_valid&&
      (case_id==4||child_response_buffered))begin
      peer_request='0;peer_request.kind=MEM_WRITE;peer_request.addr=DATA;peer_request.wdata=expected_prediction_value;
      peer_request.wstrb=8'hff;peer_request.size=3;peer_request.id=16'hf001;peer_valid=1;
    end
  end

  task automatic run_case(input int which);
    @(negedge clk);active=0;rst_n=0;case_id=which;commit_ready=0;peer_valid=0;peer_request='0;
    value_prediction_enable=which inside {1,3,4,6,8,9};
    expected_prediction_value=address_case()?POINTER_TARGET:64'd7;
    expected_final_value=address_case()?POINTER_TARGET:((which inside {2,3,5,6})?64'd9:64'd7);
    expected_final_consumer=address_case()?64'd7:expected_final_value+3;
    done=0;time_value=0;trace_index=0;next_token=1;owners.delete();pending_owners.delete();authorized_stores.delete();
    for(int r=0;r<32;r++)begin committed_token[r]=0;committed_physical[r]=8'(r);end
    rebuild_rename_ledger();
    prediction_owner='0;prediction_live=0;actual_validated=0;order_validated=0;early_issue=0;early_result=0;early_store_data=0;
    hold_response=0;hold_seen=0;source_updated=0;peer_sent=0;peer_returned=0;snoop_seen=0;replayed=0;retry_seen=0;victim_retired=0;
    history_valid=0;history_value=0;history_confidence=0;victim_token=0;victim_add_token=0;victim_store_token=0;retry_token=0;hold_ticks=0;
    victim_response_seen=0;victim_request_id=0;victim_response_value=0;
    victim_branch_token=0;victim_child_token=0;expected_branch_next.delete();
    early_branch_issue=0;early_branch_result=0;branch_preserved=0;branch_preserved_pending=0;
    early_child_agu=0;early_child_cache=0;child_physical_seen=0;child_actual_seen=0;retry_child_actual_seen=0;
    child_response_buffered=0;child_late_delivered=0;child_capture_pending=0;release_child_response=0;
    child_request_id=0;buffered_child_response='0;
    case_cycles=0;case_checks=0;case_records=0;case_predictions=0;case_uses=0;case_validations=0;case_replays=0;case_trains=0;
    case_physical_writes=0;case_coherent_stores=0;retired_loads=0;
    make_program(which inside {2,3,5,6});
    repeat(5)@(posedge clk);
    @(negedge clk);#1;
    reference_image=new();
    foreach(image.bytes[a])begin
      reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];
    end
    model=new(reference_image,null);model.reset(BASE,0);
    fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;
    wait(done);@(negedge clk);#1;
    check(case_records==64'(branch_case()?29:EXPECTED_ARCH_RECORDS)&&retired_loads==4,"CPU15_W2_ARCH_INVENTORY","actual program retired wrong instruction/load count");
    check(model.x[5]==expected_final_value&&model.x[6]==expected_final_consumer&&
      model.memory.read(OUTPUT_DATA,8)==expected_final_consumer&&fabric.model_word(OUTPUT_DATA)==expected_final_consumer,
      "CPU15_W2_FINAL_ARCHITECTURE","final registers or actual coherent bytes differ from independent expected program");
    check(hold_seen&&source_updated&&case_physical_writes==5&&case_coherent_stores==5&&authorized_stores.num()==0,
      "CPU15_W2_PHYSICAL_INVENTORY","actual held read, source update or five authorized coherent stores missing");
    if(value_prediction_enable)begin
      check(case_predictions==1&&case_uses>=1&&case_validations==1&&case_trains==(address_case()?64'd8:64'd4),
        "CPU15_W2_MECHANISM_INVENTORY","real admitted/use/validation/training population is incomplete");
      if(case_id<5)check(early_issue&&early_result&&early_store_data,
        "CPU15_W2_MECHANISM_INVENTORY","original ALU/store chain did not execute before actual completion");
      else if(branch_case())check(early_branch_issue&&early_branch_result&&branch_preserved,
        "CPU15_W2_BRANCH_INVENTORY","real branch issue, cause, redirect or older-prediction preservation missing");
      else check(early_child_agu&&early_child_cache&&child_physical_seen,
        "CPU15_W2_ADDRESS_INVENTORY","real early dependent address/cache transfer or later physical read missing");
      if(which==1||which==8)check(victim_retired&&!replayed&&case_replays==0,"CPU15_W2_CORRECT_COMMIT","correct prediction did not commit without replay");
      else check(replayed&&retry_seen&&retry_token!=0&&case_replays==1&&!victim_retired,
        "CPU15_W2_PRECISE_REEXECUTION","failed prediction did not cancel and re-execute exactly once");
    end else begin
      check(case_predictions==0&&case_uses==0&&case_trains==0&&!replayed,
        "CPU15_W2_DISABLED_BASELINE","disabled execution used prediction mechanism");coverage.note_completion(3);
    end
    if(order_case())check(snoop_seen&&peer_sent&&peer_returned,"CPU15_W2_COHERENT_ORDER_INVENTORY","real equal-value peer exchange was not completed");
    if(which==9)check(child_late_delivered&&retry_child_actual_seen&&!child_actual_seen&&memory_debug.stale_returns>0&&
      !owners[victim_child_token].retired&&!owners[victim_child_token].actual_seen,
      "CPU15_W2_STALE_CHILD_INVENTORY","killed read response failed to drain harmlessly before true child re-execution");
    check(prediction_debug.predictions==case_predictions&&prediction_debug.uses==case_uses&&
      prediction_debug.validations==case_validations&&prediction_debug.replays==case_replays&&prediction_debug.trains==case_trains,
      "CPU15_W2_EVENT_COUNTERS","component counters differ from actual independently observed public events");
    coverage.note_case(which);completed_cases++;
    $display("CPU15_W2_CASE case=%0d records=%0d checks=%0d predictions=%0d uses=%0d replays=%0d coherent_stores=%0d",
      which,case_records,case_checks,case_predictions,case_uses,case_replays,case_coherent_stores);
    active=0;
  endtask

  initial begin
    coverage=new();
    trace_enabled=$test$plusargs("TRACE");
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_W3_PREDICTION_INHERITED_BEGIN seed=%0d width=%0d",seed,WIDTH);
    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_W2_COVERAGE","an observed functional scenario or mechanism bin is missing");
    $display("CPU15_W3_PREDICTION_INHERITED_PASS cases=%0d cycles=%0d checks=%0d architectural_records=%0d trace_comparisons=%0d physical_reads=%0d physical_writes=%0d coherent_stores=%0d predictions=%0d predicted_captures=%0d early_issues=%0d early_results=%0d early_store_data=%0d validations=%0d replays=%0d trains=%0d suppressed_retries=%0d branch_issues=%0d branch_results=%0d branch_redirects=%0d address_agu=%0d address_cache=%0d address_physical=%0d late_responses=%0d memory_after_validation=%0d coverage_hit=%0d coverage_defined=%0d",
      completed_cases,cycles,checks,architectural_records,trace_comparisons,physical_reads,physical_writes,coherent_stores,
      predictions,predicted_captures,early_issues,early_results,early_store_captures,validations,replays,trains,suppressed_retries,
      branch_issues,branch_results,branch_redirects,address_agu,address_cache,address_physical,late_responses,memory_after_validation,coverage.hits(),REQUIRED_POINTS);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU15_W2_WATCHDOG");end
endmodule
