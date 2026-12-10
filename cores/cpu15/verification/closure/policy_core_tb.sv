`timescale 1ns/1ps
// Actual fetched-program CPU15 campaign. All expectations come from accepted
// public events, an independent RV64 interpreter and coherent byte oracle.
module policy_core_tb #(parameter int WIDTH=6,ENTRIES=16,VP_ENTRIES=16,VP_THRESHOLD=2);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000,DATA=BASE+64'h4000,OUTPUT_DATA=DATA+64;
  localparam logic[63:0] LOAD_PC=BASE+64'h800,ADD_PC=LOAD_PC+4,STORE_PC=LOAD_PC+8;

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
  retire_t retired[WIDTH];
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
  cpu15_runahead_system_pkg::runahead_debug_t runahead_debug;
  bit hold_response,ra_gate_seen;int hold_ticks;logic[63:0] ra_gate_cycles;
  logic[15:0] policy_domain;logic[1:0] policy_control;logic policy_change;

  cpu15_closure_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48),.VP_ENTRIES(VP_ENTRIES),.VP_THRESHOLD(VP_THRESHOLD)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b1),.value_prediction_enable_i(value_prediction_enable),
    .runahead_enable_i(1'b1),.runahead_debug_o(runahead_debug),.runahead_pseudo_o(),
    .runahead_checkpoint_o(),.runahead_restore_o(),.runahead_architectural_o(),
    .runahead_admit_o(),.runahead_send_o(),.runahead_response_o(),
    .policy_domain_o(policy_domain),.policy_control_o(policy_control),.policy_change_o(policy_change),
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

  assign rsp_valid=fabric_rsp_valid&&!hold_response;
  assign fabric_rsp_ready=rsp_ready&&!hold_response;
  assign response=fabric_response;
  rv64_memory image,reference_image;
  rv64_model model;
  int seed=1,phase,history_confidence;
  logic[63:0] finish_pc,history_value;
  logic[15:0] expected_domain;
  logic[1:0] expected_control;
  bit history_valid;
  logic[63:0] phase_start_pc[6];
  logic[63:0] phase_predictions[6],phase_trains[6],phase_loads[6];
  logic[63:0] checks,cycles,records,predictions,uses,validations,trains,policy_writes,counter_reads,physical_writes;
  logic[63:0] sampled_pmu[longint unsigned];
  logic[63:0] prediction_token;
  bit prediction_pending;
  logic[63:0] allocated_pc[longint unsigned];
  logic[7:0] allocated_physical[longint unsigned];
  bit retired_owners[longint unsigned];
  int completed_cases;

  task automatic check(input bit good,input string why);
    checks++;if(!good)$fatal(1,"CPU15_CLOSURE_POLICY_CORE phase=%0d cycle=%0d %s",phase,cycles,why);
  endtask
  function automatic bit[31:0] ld(input int offset,base,dest);
    return ((32'(offset)&4095)<<20)|(32'(base)<<15)|(32'd3<<12)|(32'(dest)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] sd(input int offset,source,base);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base)<<15)|(32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] csr(input int a,f3,source,dest);
    return (32'(a)<<20)|(32'(source)<<15)|(32'(f3)<<12)|(32'(dest)<<7)|32'h73;
  endfunction
  task automatic put(input logic[63:0] address,input logic[31:0] instruction);
    image.write(address,64'(instruction),4);
  endtask
  task automatic make_program();
    logic[63:0] p;int d,ctl,v;
    image=new();image.write(DATA,7,8);image.write(OUTPUT_DATA,0,8);p=BASE;
    put(p,32'h00004517);p+=4;put(p,ref_i(64,10,0,11));p+=4;put(p,ref_i(3,0,0,7));p+=4;
    for(int k=0;k<6;k++)begin
      d=(k==1||k==2||k==4)?17:0;
      ctl=(k==2)?2:((k==3)?0:((k==4)?1:3));
      v=(k==1||k==2)?9:((k==4)?11:7);
      phase_start_pc[k]=p;
      put(p,ref_i(d,0,0,12));p+=4;
      put(p,csr('h7c1,1,12,8));p+=4;
      put(p,csr('h7c0,5,ctl,9));p+=4;
      put(p,ref_i(v,0,0,12));p+=4;
      repeat(5)begin
        put(p,sd(0,12,10));p+=4;
        put(p,32'h0ff0000f);p+=4;
        put(p,ref_jump(int'(LOAD_PC-p),1));p+=4;
      end
      put(p,csr('h7c0,2,0,20));p+=4;
      put(p,csr('h7c1,2,0,21));p+=4;
      put(p,csr('h7c2,2,0,22));p+=4;
    end
    finish_pc=p;put(p,32'h00100073);
    put(LOAD_PC,ld(0,10,5));put(ADD_PC,ref_r(0,7,5,0,6));put(STORE_PC,sd(0,6,11));put(STORE_PC+4,32'h00008067);
  endtask
  // The extension model executes custom CSR semantics independently. The
  // unchanged RV64 interpreter handles every ordinary instruction and memory
  // effect. Expected CSR state comes from the reference instruction stream.
  task automatic check_retirement(input retire_t observed,input logic[63:0] token);
    logic[31:0] i;logic[11:0] a;logic[63:0] old,new_value,source;bit write_csr;
    int rd;string error_text;
    i=32'(model.memory.read(model.pc,4));a=i[31:20];rd=int'(i[11:7]);
    if(i[6:0]==7'h73&&i[14:12]!=0&&a>=12'h7c0&&a<=12'h7cd)begin
      check(observed.pc==model.pc&&observed.insn==i&&observed.order==model.order&&
        observed.length==4&&observed.next_pc==model.pc+4&&observed.privilege==PRIV_M,
        "custom CSR architectural identity differs from independent stream");
      check(!observed.trap&&!observed.interrupt_taken&&!observed.mem_valid&&!observed.fp_write&&observed.fflags==0,
        "legal custom CSR produced a trap or unrelated side effect");
      source=i[14]?64'(i[19:15]):model.x[i[19:15]];
      write_csr=(i[13:12]==1)||(i[19:15]!=0);
      if(a==12'h7c0)old=64'(expected_control);
      else if(a==12'h7c1)old=64'(expected_domain);
      else begin
        check(sampled_pmu.exists(token)!=0,"PMU read has no independent accepted-issue sample");
        old=sampled_pmu[token];sampled_pmu.delete(token);counter_reads++;
      end
      check(observed.rd_write==(rd!=0)&&(rd==0||(observed.rd==5'(rd)&&observed.rd_data==old)),
        "CSR returned wrong committed policy or independently counted event value");
      case(i[13:12])1:new_value=source;2:new_value=old|source;3:new_value=old&~source;default:new_value=old;endcase
      if(write_csr)begin
        check(a<=12'h7c1,"program unexpectedly writes read-only PMU CSR");
        if(a==12'h7c0)expected_control=new_value[1:0];else expected_domain=new_value[15:0];
        policy_writes++;
      end
      if(rd!=0)model.x[rd]=old;
      model.pc+=4;model.order++;model.state.minstret++;model.integer_events++;model.csr_events++;
      // Every serial CSR causes the inherited context flush, including reads.
      history_valid=0;history_confidence=0;
    end else begin
      error_text=model.check(observed);check(error_text=="",error_text);
    end
  endtask
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    check(expected.mem_valid&&expected.mem_write&&!expected.trap&&
      expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&expected.mem_wdata==observed.wdata,
      "physical write is not independently authorized by oldest architectural instruction");
  endtask
  always @(posedge clk)if(active&&rst_n)begin
    value_prediction_debug_t prediction_sample;
    logic[15:0] domain_sample;logic[1:0] control_sample;
    bit change_sample;int accepted_policy_writes;
    prediction_sample=prediction_debug;domain_sample=policy_domain;control_sample=policy_control;change_sample=policy_change;
    cycles++;time_value++;model.tick(time_value,12'b0);
    for(int lane=0;lane<WIDTH;lane++)if(allocated[lane].valid)begin
      allocated_pc[allocated[lane].token]=allocated[lane].uop.pc;
      allocated_physical[allocated[lane].token]=allocated[lane].physical_destination;
    end
    if(issues[FU_SERIAL].valid&&issue_ready[FU_SERIAL]&&issues[FU_SERIAL].uop.insn[31:20]==12'h7c2)
      sampled_pmu[issues[FU_SERIAL].token]=predictions;
    if(prediction_sample.admitted)begin
      check(expected_control[0]&&domain_sample==expected_domain&&prediction_sample.owner.domain==expected_domain,
        "prediction enabled or tagged under wrong committed trust domain");
      check(allocated_pc.exists(prediction_sample.owner.token)!=0&&allocated_pc[prediction_sample.owner.token]==LOAD_PC&&
        allocated_physical[prediction_sample.owner.token]==prediction_sample.owner.physical,
        "prediction owner not bound to accepted real rename identity");
      check(history_valid&&history_confidence>=VP_THRESHOLD&&prediction_sample.predicted_value==history_value,
        "prediction used history from prior domain or before confidence threshold");
      check(!prediction_pending,"overlapping prediction without previous completion");
      prediction_pending=1;prediction_token=prediction_sample.owner.token;predictions++;phase_predictions[phase]++;
    end
    if(prediction_sample.actual_validated)begin
      check(prediction_pending&&prediction_sample.owner.token==prediction_token&&prediction_sample.actual_match,
        "prediction validation does not match current independent owner and constant value");validations++;
    end
    if(prediction_sample.trained)begin
      check(expected_control[0]&&control_sample[0],"privileged disable did not stop training");trains++;phase_trains[phase]++;
    end
    for(int e=0;e<ENTRIES;e++)for(int op=0;op<3;op++)if(prediction_use[e][op].valid)begin
      check(prediction_pending&&prediction_use[e][op].owner.token==prediction_token&&
        prediction_use[e][op].owner.domain==expected_domain&&expected_control[0],
        "speculative operand crossed policy domain or disable boundary");uses++;
    end
    if(!expected_control[0])check(!prediction_sample.admitted&&!prediction_sample.trained&&!prediction_sample.prediction_eligible,
      "disabled execution exposed predictor effect");
    if(req_valid&&req_ready&&request.kind==MEM_WRITE)begin authorize_store(request);physical_writes++;end
    if(req_valid&&req_ready&&phase==3&&!ra_gate_seen&&request.kind==MEM_READ&&!request.instruction&&request.addr==DATA)begin
      check(model.pc==LOAD_PC&&expected_control==0,"RA-disable witness is not a real disabled head load");
      ra_gate_seen=1;hold_response=1;hold_ticks=0;
    end
    if(hold_response)begin
      hold_ticks++;ra_gate_cycles++;
      check(!runahead_debug.entry&&!runahead_debug.active,"privileged runahead disable admitted exploration");
    end
    #1;accepted_policy_writes=0;
    for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
      retire_t observed;logic[63:0] token;
      observed=retired[lane];token=retired_token[lane];
      if(trace_enabled)$display("POLICY_RETIRE phase=%0d token=%0d pc=%h insn=%h data=%h",phase,token,observed.pc,observed.insn,observed.rd_data);
      check(retired_owners.exists(token)==0,"architectural owner retired twice");retired_owners[token]=1;
      for(int k=0;k<6;k++)if(observed.pc==phase_start_pc[k])phase=k;
      if(observed.insn[6:0]==7'h73&&observed.insn[31:20] inside {12'h7c0,12'h7c1}&&
        ((observed.insn[13:12]==1)||observed.insn[19:15]!=0))accepted_policy_writes++;
      check_retirement(observed,token);records++;
      if(observed.pc==LOAD_PC&&!observed.trap)begin
        phase_loads[phase]++;
        if(expected_control[0])begin
          check(prediction_sample.trained&&prediction_sample.train_token==token&&prediction_sample.train_value==observed.rd_data,
            "training not matched to actual committed load result");
          if(history_valid&&history_value==observed.rd_data)history_confidence=history_confidence<3?history_confidence+1:3;
          else history_confidence=0;
          history_value=observed.rd_data;history_valid=1;
        end
        if(prediction_pending&&token==prediction_token)begin
          check(prediction_sample.tracker_commit&&prediction_sample.tracker_train,
            "predicted owner retired without both validation and committed training");prediction_pending=0;
        end
      end
      if(observed.pc==finish_pc)begin check(observed.trap&&observed.cause==3,"terminal EBREAK did not trap precisely");done=1;end
    end
    check(change_sample==(accepted_policy_writes==1),"policy transition did not coincide exactly with accepted CSR retirement");
    check(policy_domain==expected_domain&&policy_control==expected_control,"architectural policy state differs from reference CSR execution");
    check(csrs.minstret==model.state.minstret,"true retirement count differs after CSR or speculative execution");
  end
  always @(negedge clk)if(active&&hold_response&&hold_ticks>=300)hold_response=0;
  initial begin
    if(!$value$plusargs("SEED=%d",seed))seed=1;trace_enabled=$test$plusargs("TRACE");
    $display("CPU15_CLOSURE_POLICY_BEGIN seed=%0d width=%0d entries=%0d threshold=%0d",seed,WIDTH,VP_ENTRIES,VP_THRESHOLD);
    rst_n=0;active=0;commit_ready=0;value_prediction_enable=1;peer_valid=0;peer_request='0;
    phase=0;expected_domain=0;expected_control=3;make_program();
    repeat(5)@(posedge clk);@(negedge clk);#1;
    reference_image=new();foreach(image.bytes[a])begin
      reference_image.bytes[a]=image.bytes[a];fabric.physical[a]=image.bytes[a];fabric.architectural[a]=image.bytes[a];
    end
    model=new(reference_image,null);model.reset(BASE,0);fabric.seed=32'(seed);fabric.max_delay=15;
    commit_ready=1;active=1;rst_n=1;wait(done);@(negedge clk);#1;active=0;
    for(int k=0;k<6;k++)begin
      check(phase_loads[k]==5,"missing actual load repetition in domain/disable phase");
      if(k==2||k==3)check(phase_predictions[k]==0&&phase_trains[k]==0,"disabled phase used value prediction");
      else check(phase_predictions[k]>=1&&phase_trains[k]==5,"enabled phase failed to train and execute a real prediction");
      completed_cases++;
      $display("CPU15_CLOSURE_POLICY_CASE phase=%0d predictions=%0d trains=%0d loads=%0d",k,phase_predictions[k],phase_trains[k],phase_loads[k]);
    end
    check(ra_gate_seen&&ra_gate_cycles==300&&runahead_debug.entry_count==0,"missing long-latency privileged runahead-disable witness");
    check(policy_writes==12&&counter_reads==6&&physical_writes==60&&predictions>=4&&uses>=4&&validations==predictions&&trains==20,
      "policy program event inventory incomplete");
    check(model.x[5]==7&&model.x[6]==10&&fabric.model_word(OUTPUT_DATA)==10&&model.memory.read(OUTPUT_DATA,8)==10,
      "final coherent memory or true architectural result wrong");
    $display("CPU15_CLOSURE_POLICY_PASS seed=%0d cases=%0d checks=%0d cycles=%0d records=%0d policy_writes=%0d counter_reads=%0d predictions=%0d uses=%0d validations=%0d trains=%0d physical_writes=%0d ra_gate_cycles=%0d",
      seed,completed_cases,checks,cycles,records,policy_writes,counter_reads,predictions,uses,validations,trains,physical_writes,ra_gate_cycles);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU15_CLOSURE_POLICY_CORE_TIMEOUT");end
endmodule
