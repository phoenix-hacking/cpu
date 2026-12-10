`timescale 1ns/1ps
// Actual privileged/control instructions, coherent fabric and independent retirement oracle.
module cpu15_confidence_tb #(parameter int WIDTH=6,ENTRIES=16,PRED_ENTRIES=16,PRED_THRESHOLD=2);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu15_policy_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_policy_pkg::*;
  import cpu15_runahead_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h800,TRIGGER_PC=BASE+64'h200,TRIGGER_ADDRESS=DATA+64'h200;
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
  policy_debug_t policy_debug; cpu15_policy_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.RUNAHEAD_THRESHOLD(128),.MAX_PSEUDO(64),
    .VALUE_PREDICTOR_ENTRIES(PRED_ENTRIES),.VALUE_PREDICTOR_THRESHOLD(PRED_THRESHOLD)) dut(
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
  logic[63:0] alias_pc,finish_pc;
  bit history_valid[PRED_ENTRIES];
  logic[63:0] history_pc[PRED_ENTRIES],history_value[PRED_ENTRIES];
  logic[15:0] history_domain[PRED_ENTRIES];
  int history_confidence[PRED_ENTRIES];
  bit authorized_stores[int unsigned];
  longint unsigned cycles,checks,records,predictions,uses,trains,loads,stores,replays;
  longint unsigned replacements,mismatches,saturations,domain_writes,disabled_loads,flushes;
  longint unsigned hits,misses,eligibility[2],transitions[4][4];
  logic[3:0] confidence_seen;
  int seed=1,hold_ticks,case_id;
  localparam int EXPECTED_LOADS=52;
  task automatic check(input bit ok,input string id,input string why);
    checks++;
    if(!ok)begin failed=1;$fatal(1,"%s cycle=%0d %s",id,cycles,why);end
  endtask
  // Independent placement calculation from the documented XOR folding rule.
  function automatic int slot(input logic[63:0] pc,input logic[15:0] domain);
    int index_bits,index_value;
    index_bits=$clog2(PRED_ENTRIES);index_value=0;
    if(PRED_ENTRIES>1)begin
      for(int b=0;b<64;b++)if(pc[b])index_value^=1<<(b%index_bits);
      for(int b=0;b<16;b++)if(domain[b])index_value^=1<<(b%index_bits);
    end
    return index_value;
  endfunction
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
  function automatic logic[15:0] domain();return {4'h3,12'(model.policy_label)};endfunction
  task automatic emit(input logic[31:0] instruction,inout logic[63:0] cursor);
    image.write(cursor,64'(instruction),4);cursor+=4;
  endtask
  task automatic call_load(input logic[63:0] pc,input int count,inout logic[63:0] cursor);
    repeat(count)begin
      // Coherent committed stores force a fresh load service opportunity while
      // keeping the same dynamic PC, so confidence and consumer timing are real.
      emit(store64(0,12,10),cursor);emit(32'h0ff0000f,cursor);
      emit(ref_jump(int'(pc-cursor),1),cursor);
    end
  endtask
  task automatic policy(input int address,value,inout logic[63:0] cursor);
    emit(ref_i(value,0,0,13),cursor);emit(csr(address,13,1,0),cursor);
  endtask
  task automatic make_program();
    logic[63:0] cursor;
    alias_pc=0;
    for(int offset='h820;offset<'h1000;offset+=16)
      if(alias_pc==0&&slot(BASE+64'(offset),16'h3000)==slot(LOAD_PC,16'h3000))alias_pc=BASE+64'(offset);
    check(alias_pc!=0&&alias_pc!=LOAD_PC,"CPU15_CONF_ALIAS_FIXTURE","no distinct full-PC collision");
    image=new();image.write(DATA,7,8);cursor=BASE;
    emit(32'h00004517,cursor);emit(ref_i(3,0,0,7),cursor);emit(ref_i(7,0,0,12),cursor);
    call_load(LOAD_PC,6,cursor); // insertion, 0,1,2,3 and saturation
    emit(ref_i(9,0,0,12),cursor);call_load(LOAD_PC,6,cursor); // wrong prediction then retrain
    call_load(alias_pc,6,cursor);call_load(LOAD_PC,6,cursor); // real index replacement both ways
    policy('h7c1,1,cursor);call_load(LOAD_PC,6,cursor);
    policy('h7c1,16,cursor);call_load(alias_pc,6,cursor);
    policy('h7c0,2,cursor);call_load(LOAD_PC,4,cursor); // disable excludes lookup and training
    policy('h7c0,3,cursor);call_load(LOAD_PC,6,cursor);
    emit(csr('h7c0,0,2,11),cursor);call_load(LOAD_PC,6,cursor); // readonly architectural flush
    finish_pc=cursor;emit(32'h00100073,cursor);
    check(cursor<LOAD_PC,"CPU15_CONF_LAYOUT","main program overlaps predictor fixture");
    cursor=LOAD_PC;emit(load64(0,10,5),cursor);emit(ref_r(0,7,5,0,6),cursor);emit(32'h00008067,cursor);
    cursor=alias_pc;emit(load64(0,10,5),cursor);emit(ref_r(0,7,5,0,6),cursor);emit(32'h00008067,cursor);
  endtask
  task automatic clear_history();
    for(int i=0;i<PRED_ENTRIES;i++)begin
      history_valid[i]=0;history_pc[i]=0;history_domain[i]=0;history_value[i]=0;history_confidence[i]=0;
    end
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(!expected.trap&&expected.mem_valid&&expected.mem_write&&expected.mem_addr==observed.addr&&
      expected.mem_mask==observed.wstrb&&observed.size==3&&expected.mem_wdata==observed.wdata,
      "CPU15_CONF_STORE_AUTH","physical store differs from independent next architectural instruction");
    check(!prediction_debug.active&&!authorized_stores.exists(int'(observed.id)),
      "CPU15_CONF_STORE_OWNER","store escaped unresolved prediction or duplicated its identity");
    authorized_stores[int'(observed.id)]=1;stores++;
  endtask
  always @(posedge clk)if(rst_n&&active)begin : monitor
    value_prediction_debug_t observed;
    policy_debug_t observed_policy;
    int index,old_conf,retired_loads;
    bit expected_hit,expected_eligible;
    observed=prediction_debug;observed_policy=policy_debug;
    cycles++;time_value++;model.tick(time_value,12'b0);
    check(cycles<100000,"CPU15_CONF_TIMEOUT","architectural program did not complete");
    check(policy_debug.control==2'(model.policy_control)&&policy_debug.label==12'(model.policy_label)&&
      policy_debug.domain==domain(),"CPU15_CONF_POLICY_STATE","policy state differs from retired CSR model");
    check(!runahead_debug.entry&&!runahead_pseudo.valid,"CPU15_CONF_UNEXPECTED_RUNAHEAD","RA is externally disabled");
    if(!policy_debug.value_enable)check(!observed.admitted&&!observed.trained&&!observed.lookup_hit,
      "CPU15_CONF_DISABLED","disabled predictor looked up, allocated or trained");
    if(observed.pc==LOAD_PC||observed.pc==alias_pc)begin
      index=slot(observed.pc,domain());
      expected_hit=policy_debug.value_enable&&history_valid[index]&&history_pc[index]==observed.pc&&history_domain[index]==domain();
      check(observed.lookup_hit==expected_hit,"CPU15_CONF_LOOKUP","lookup differs from independent complete-tag history");
      if(expected_hit)begin
        hits++;confidence_seen[history_confidence[index]]=1;
        check(observed.confidence==2'(history_confidence[index]),"CPU15_CONF_CONFIDENCE","counter differs from independent saturating committed history");
      end else misses++;
      expected_eligible=expected_hit&&history_confidence[index]>=PRED_THRESHOLD;
      check(observed.prediction_eligible==expected_eligible,"CPU15_CONF_ELIGIBILITY","threshold is not applied to committed confidence");
      eligibility[int'(expected_eligible)]++;
    end
    if(observed.admitted)begin
      index=slot(observed.pc,domain());
      check(history_valid[index]&&history_pc[index]==observed.pc&&history_domain[index]==domain()&&
        history_confidence[index]>=PRED_THRESHOLD&&observed.predicted_value==history_value[index]&&observed.owner.domain==domain(),
        "CPU15_CONF_PREDICTED_HISTORY","speculation does not match full committed owner/value history");
      predictions++;
    end
    for(int e=0;e<ENTRIES;e++)for(int operand=0;operand<3;operand++)if(prediction_use[e][operand].valid)begin
      check(observed.active&&prediction_use[e][operand].owner==observed.owner&&
        prediction_use[e][operand].value==observed.predicted_value,
        "CPU15_CONF_CONSUMER","real operand capture has wrong speculative owner/value");uses++;
    end
    if(observed.replay_accepted)replays++;
    if(req_valid&&req_ready)begin
      if(request.kind==MEM_WRITE)authorize_store(request);
      else begin
        check(request.kind==MEM_READ,"CPU15_CONF_BUS_KIND","unexpected memory request");
        if(request.addr==DATA)begin hold_response=1;hold_ticks=0;end
      end
    end
    #1;retired_loads=0;
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      string message;
      logic[15:0] retired_domain;
      retired_domain=domain();message=model.check(retired[lane]);
      check(message=="","CPU15_CONF_ARCH_MISMATCH",message);records++;
      if(retired[lane].pc==LOAD_PC||retired[lane].pc==alias_pc)begin
        check(!retired[lane].trap&&retired[lane].mem_valid&&!retired[lane].mem_write,
          "CPU15_CONF_LOAD_CLASS","fixture load failed");loads++;retired_loads++;
        if(observed_policy.value_enable)begin
          check(observed.trained&&observed.train_token==retired_token[lane]&&observed.train_pc==retired[lane].pc&&
            observed.train_value==retired[lane].rd_data,"CPU15_CONF_TRAIN_RETIRE","training is not uniquely bound to retired actual data");
          index=slot(retired[lane].pc,retired_domain);old_conf=history_confidence[index];
          if(history_valid[index]&&history_pc[index]==retired[lane].pc&&history_domain[index]==retired_domain)begin
            if(history_value[index]==retired[lane].rd_data)begin
              history_confidence[index]=old_conf<3?old_conf+1:3;
              if(old_conf==3)saturations++;
            end else begin history_confidence[index]=0;mismatches++;end
          end else begin
            if(history_valid[index])replacements++;
            history_confidence[index]=0;
          end
          transitions[old_conf][history_confidence[index]]++;
          history_valid[index]=1;history_pc[index]=retired[lane].pc;history_domain[index]=retired_domain;
          history_value[index]=retired[lane].rd_data;trains++;
        end else disabled_loads++;
      end
      if(retired[lane].trap||retired[lane].insn[6:0]==7'h73)begin
        if(!retired[lane].trap&&retired[lane].insn[31:20]==12'h7c1)domain_writes++;
        clear_history();flushes++;
      end
      if(retired[lane].trap)begin
        check(retired[lane].pc==finish_pc&&retired[lane].cause==3,"CPU15_CONF_FINAL_TRAP","unexpected trap");done=1;
      end
    end
    if(observed.trained)check(observed_policy.value_enable&&retired_loads==1,
      "CPU15_CONF_TRAIN_RETIRE","training has no unique independent retired load");
  end
  always @(negedge clk)if(rst_n&&active)begin
    if(fabric.ev.valid&&!fabric.ev.response.error&&fabric.ev.request.kind==MEM_WRITE)begin
      check(fabric.ev.master==0&&authorized_stores.exists(int'(fabric.ev.request.id))&&fabric.ev.request.addr==DATA,
        "CPU15_CONF_COHERENT_STORE","store lacks architectural authorization");
      authorized_stores.delete(int'(fabric.ev.request.id));
    end
    if(hold_response)begin hold_ticks++;if(hold_ticks>=64+seed%7)hold_response=0;end
    commit_ready=(cycles%17!=0);
  end
  initial begin
    if(!$value$plusargs("SEED=%d",seed))seed=1;
    $display("CPU15_CONF_BEGIN seed=%0d width=%0d entries=%0d threshold=%0d",seed,WIDTH,PRED_ENTRIES,PRED_THRESHOLD);
    rst_n=0;active=0;commit_ready=0;peer_valid=0;peer_request='0;value_prediction_enable=1;runahead_enable=0;
    clear_history();make_program();repeat(5)@(posedge clk);@(negedge clk);#1;reference_image=new();
    foreach(image.bytes[a])begin reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=1+32'(seed%3);
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;
    check(loads==64'(EXPECTED_LOADS)&&trains==64'(EXPECTED_LOADS-4)&&disabled_loads==4&&stores==64'(EXPECTED_LOADS)&&authorized_stores.num()==0,
      "CPU15_CONF_COUNTS","incomplete architectural training/disabled/store product");
    check(confidence_seen==4'hf&&transitions[0][1]>0&&transitions[1][2]>0&&transitions[2][3]>0&&transitions[3][3]>0&&
      transitions[3][0]>0&&mismatches==1&&replacements==2&&saturations>0&&domain_writes==2&&flushes==6&&replays==1&&
      predictions>0&&uses>=predictions&&hits>0&&misses>0&&eligibility[0]>0&&eligibility[1]>0,
      "CPU15_CONF_PRODUCT","missing confidence, replacement, policy, or real dependent-use observation");
    $display("CPU15_CONF_PASS cycles=%0d checks=%0d records=%0d loads=%0d stores=%0d trains=%0d predictions=%0d uses=%0d replays=%0d mismatches=%0d replacements=%0d saturations=%0d domains=%0d disabled=%0d flushes=%0d confidence_mask=%0d hits=%0d misses=%0d ineligible=%0d eligible=%0d",
      cycles,checks,records,loads,stores,trains,predictions,uses,replays,mismatches,replacements,saturations,domain_writes,disabled_loads,flushes,int'(confidence_seen),hits,misses,eligibility[0],eligibility[1]);
    active=0;$finish;
  end
endmodule
