`timescale 1ns/1ps
module cpu13_frontend_ablation_tb #(parameter int FTQ=8,parameter bit PREFETCH=1);
  localparam int STAGE=13,WIDTH=4,ENTRIES=8;
  bit fusion_enable,opcache_enable;
  initial begin fusion_enable=!$test$plusargs("FUSION_OFF");opcache_enable=!$test$plusargs("OPCACHE_OFF");end
  logic prediction_enable;
  cpu12_pkg::frontend_debug_t frontend_metrics;
  int experiment_profile;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu11_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic[63:0] hits,misses,writebacks,time_value;
  retire_t retired[WIDTH],expected_effect;
  cpu08_pkg::backend_debug_t backend_debug;
  cpu11_pkg::memory_debug_t memory_debug;
  cpu11_pkg::memory_policy_t policy;
  csr_state_t csrs;
  speculation_image program_data;
  rv64_model model,baseline[22][4];
  rv64_memory physical,visible;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done,atomic_pending,atomic_sc;
  bit[63:0] expected_word,atomic_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks,store_checks,dual_retire,quad_retire,all_replays,all_forwards,all_misses,policy_comparisons,csr_checks;
  string error_text;
  if(STAGE==13)begin: stage_13
    cpu13_core #(.RESET_PC(64'h80000000),.ENTRIES(ENTRIES),.FTQ_ENTRIES(FTQ),.PREFETCH_ENABLE(PREFETCH)) dut(
      .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .fusion_enable_i(fusion_enable),.opcache_enable_i(opcache_enable),.single_step_i(1'b0),
      .fusion_issue_o(),.fusion_issue_ready_o(),.fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(),.opcache_debug_o(),.opcache_events_o(),.fused_operations_o(),
      .prediction_enable_i(prediction_enable),.gshare_i(1'b1),.commit_ready_i(1'b1),.memory_policy_i(policy),
      .snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire_o(retired),.retire_token_o(),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(),.issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),.live_o(),
      .memory_result_o(),.memory_result_ready_o(),.memory_issue_o(),.memory_token_o(),.memory_event_o(),.memory_completion_o(),.memory_replay_o(),.memory_translation_o(),.memory_debug_o(memory_debug),
      .recover_valid_o(),.recover_pc_o(),.recover_token_o(),.recover_inclusive_o(),
      .frontend_debug_o(frontend_metrics),.front_event_o(),.service_requests_o(),.predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.context_flushes_o());
  end
  cpu05_l2 cache(.clk_i(clk),.rst_ni(rst_n),.req_valid_i(cvalid),.req_ready_o(cready),.req_i(creq),
    .rsp_valid_o(crvalid),.rsp_ready_i(crready),.rsp_o(crsp),.reservation_clear_i(clear_res),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(mvalid),.mem_req_ready_i(mready),.mem_req_o(mreq),
    .mem_rsp_valid_i(mrvalid),.mem_rsp_ready_o(mrready),.mem_rsp_i(mrsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  function automatic int random_delay();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return max_delay==0?0:int'($unsigned(random_state)%32'(max_delay+1));
  endfunction
  task automatic authorize(input mem_req_t request);
    rv64_model preview;bit[31:0] insn;bit legal;mem_kind_t kind;
    bit[63:0] operand;bit[7:0] mask;
    preview=new model;preview.memory=new();preview.bus_result_valid=0;
    foreach(visible.bytes[a])preview.memory.bytes[a]=visible.bytes[a];
    expected_effect=preview.step('0);
    if(expected_effect.trap||!expected_effect.mem_valid||expected_effect.mem_addr!=request.addr)
      $fatal(1,"CPU11_FULLCORE_AUTH side effect is not next independent instruction pc=%h addr=%h",model.pc,request.addr);
    insn=expected_effect.insn;if(expected_effect.length==2)insn=expand64(insn[15:0],legal);
    kind=MEM_WRITE;operand=expected_effect.mem_wdata;mask=expected_effect.mem_mask;
    if(insn[6:0]==7'h2f)begin
      kind=insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO);
      operand=model.x[insn[24:20]]<<(int'(request.addr[2:0])*8);
      mask=8'(((1<<(1<<int'(insn[13:12])))-1)<<int'(request.addr[2:0]));
      if(kind==MEM_LR)mask=0;
      if(request.amo!=insn[31:27])$fatal(1,"CPU11_FULLCORE_AUTH wrong atomic operation");
    end
    if(request.kind!=kind||request.wstrb!=mask||request.size!={1'b0,insn[13:12]}||
      (kind!=MEM_LR&&((request.wdata^operand)&model.mask64(mask))!=0))$fatal(1,"CPU11_FULLCORE_AUTH wrong byte effect");
    store_checks++;
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin memory_busy=0;core_busy=0;time_value=0;mrsp='0;delay_count=0;atomic_pending=0;end
    else if(case_active)begin
      time_value++;model.tick(time_value);
      if(cvalid&&cready)begin
        if(core_busy)$fatal(1,"CPU11_FULLCORE_OWNER duplicate core transaction");
        held_core=creq;core_busy=1;expected_word=visible.read(creq.addr&~64'd7,8);
        expected_sc=model.reservation_valid&&model.reservation_byte_address==creq.addr&&model.reservation_bytes==(1<<int'(creq.size));
        expected_effect='0;if(creq.kind!=MEM_READ)authorize(creq);
      end
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"CPU11_FULLCORE_OWNER duplicate external request");
        pending=mreq;memory_busy=1;delay_count=max_delay;mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k])begin
            bit direct;bit[7:0] expected_byte;
            direct=core_busy&&held_core.kind==MEM_WRITE&&expected_effect.mem_write&&mreq.addr==expected_effect.mem_addr&&mreq.wstrb==expected_effect.mem_mask;
            expected_byte=direct?expected_effect.mem_wdata[k*8+:8]:visible.get8((mreq.addr&~64'd7)+64'(k));
            if(mreq.wdata[k*8+:8]!=expected_byte)$fatal(1,"CPU11_FULLCORE_WRITEBACK unauthorized byte");
          end
        end else $fatal(1,"CPU11_FULLCORE_ATOMIC atomic escaped coherent serialization");
        bus_checks++;
      end
      if(mrvalid&&mrready)begin
        if(!memory_busy)$fatal(1,"CPU11_FULLCORE_OWNER unowned response");
        if(!mrsp.error&&pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      if(crvalid&&crready)begin
        if(!core_busy||crsp.id!=held_core.id)$fatal(1,"CPU11_FULLCORE_OWNER wrong core response");
        if(crsp.error)$fatal(1,"CPU11_FULLCORE_BUS unexpected bus error");
        if((held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)&&crsp.rdata!=expected_word)
          $fatal(1,"CPU11_FULLCORE_BUS read addr=%h got=%h expected=%h",held_core.addr,crsp.rdata,expected_word);
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU11_FULLCORE_RESERVATION wrong SC outcome");
        if(held_core.kind inside {MEM_LR,MEM_SC,MEM_AMO})begin atomic_pending=1;atomic_word=expected_word;atomic_sc=expected_sc;end
        if(expected_effect.mem_write)visible.masked_write(expected_effect.mem_addr,expected_effect.mem_wdata,expected_effect.mem_mask);
        core_busy=0;
      end
      #1;
      begin int count;count=0;
        for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
          model.bus_result_valid=atomic_pending&&retired[lane].insn[6:0]==7'h2f;
          if(model.bus_result_valid)begin model.bus_result=atomic_word;model.bus_sc_success=atomic_sc;atomic_pending=0;end
          error_text=model.check(retired[lane]);
          if(error_text!="")$fatal(1,"CPU11_FULLCORE_DIFF stage=%0d profile=%0d policy=%0d %s",STAGE,program_data.profile,policy,error_text);
          events++;count++;
          if(retired[lane].trap)begin
            if(retired[lane].pc!=program_data.finish_pc||retired[lane].cause!=program_data.finish_cause)
              $fatal(1,"CPU11_FULLCORE_TRAP unexpected terminal pc=%h cause=%d",retired[lane].pc,retired[lane].cause);
            case_done=1;
          end
        end
        if(count==2)dual_retire++;if(count==4)quad_retire++;
      end
    end
  end
  always @(negedge clk)begin
    if(!rst_n||!case_active)begin mready=0;mrvalid=0;end
    else begin mready=!memory_busy&&random_delay()%3!=1;if(memory_busy&&delay_count>0)delay_count--;mrvalid=memory_busy&&delay_count==0;end
  end
  task automatic run_case(input int profile,variant,policy_number);
    int cycles;csr_state_t normalized_state;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;policy=cpu11_pkg::memory_policy_t'(policy_number);
    random_state=seed^(profile*32'h45d9f3b)^variant;if(random_state==0)random_state=1;
    program_data=new(profile,32'(variant));physical=new();visible=new();
    foreach(program_data.memory.bytes[a])begin physical.bytes[a]=program_data.memory.bytes[a];visible.bytes[a]=program_data.memory.bytes[a];end
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<250000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU11_FULLCORE_TIMEOUT stage=%0d profile=%0d pc=%h occupancy=%0d",STAGE,profile,model.pc,backend_debug.occupancy);
    all_replays+=int'(memory_debug.replays);all_forwards+=int'(memory_debug.forwarded);all_misses+=int'(memory_debug.cache_misses);
    begin
      csr_state_t expected_state,observed_state;
      expected_state=model.state;observed_state=csrs;
      // Checker sensitivity experiment: corrupt only the independently
      // sampled observation. The DUT and architectural model stay unchanged.
      if($test$plusargs("CSR_NEGATIVE"))observed_state.minstret^=64'd1;
      // The ISA model advances architectural events; cycle scheduling differs
      // with memory timing and dispatch width. Only mcycle is normalized.
      // Instret, privilege, trap state, FP flags, PMP and translation state
      // must agree with the actual exposed DUT registers at this settled edge.
      expected_state.mcycle=0;observed_state.mcycle=0;
      if(observed_state!==expected_state)
        $fatal(1,"CPU11_FULLCORE_CSR stage=%0d profile=%0d policy=%0d mode=%0d/%0d minstret=%0d/%0d mstatus=%h/%h fcsr=%h/%h mepc=%h/%h mcause=%h/%h mtval=%h/%h satp=%h/%h packed_xor=%h",STAGE,profile,policy_number,observed_state.privilege,expected_state.privilege,observed_state.minstret,expected_state.minstret,observed_state.mstatus,expected_state.mstatus,observed_state.fcsr,expected_state.fcsr,observed_state.mepc,expected_state.mepc,observed_state.mcause,expected_state.mcause,observed_state.mtval,expected_state.mtval,observed_state.satp,expected_state.satp,observed_state^expected_state);
      csr_checks++;
    end
    if(profile>=8)begin
      if(policy_number==0)baseline[profile-8][variant]=model;
      else if(baseline[profile-8][variant]!=null)begin
        csr_state_t expected_state,actual_state;
        for(int r=0;r<32;r++)if(model.x[r]!=baseline[profile-8][variant].x[r]||model.f[r]!=baseline[profile-8][variant].f[r])
          $fatal(1,"CPU11_POLICY_EQUIVALENCE register state differs profile=%0d policy=%0d register=%0d",profile,policy_number,r);
        expected_state=baseline[profile-8][variant].state;actual_state=model.state;
        expected_state.mcycle=0;actual_state.mcycle=0;
        if(expected_state!=actual_state)$fatal(1,"CPU11_POLICY_EQUIVALENCE CSR state differs");
        foreach(model.memory.bytes[a])if(model.memory.get8(a)!=baseline[profile-8][variant].memory.get8(a))
          $fatal(1,"CPU11_POLICY_EQUIVALENCE architectural byte differs address=%h",a);
        foreach(baseline[profile-8][variant].memory.bytes[a])if(model.memory.get8(a)!=baseline[profile-8][variant].memory.get8(a))
          $fatal(1,"CPU11_POLICY_EQUIVALENCE missing architectural byte address=%h",a);
        policy_comparisons++;
      end
    end
    $display("CPU12_EXPERIMENT profile=%0d variant=%0d ftq=%0d prefetch=%0d prediction=%0d latency=%0d seed=%0d cycles=%0d retired=%0d frontend_empty=%0d ftq_stalls=%0d max_ftq=%0d requests=%0d prefetch_requests=%0d useful=%0d late=%0d drops=%0d recoveries=%0d overrides=%0d btb_hits=%0d tagged_hits=%0d provider0=%0d provider1=%0d provider2=%0d provider3=%0d allocations=%0d aging=%0d lookups=%0d",profile,variant,FTQ,PREFETCH,prediction_enable,max_delay,seed,cycles,model.order,frontend_metrics.frontend_empty,frontend_metrics.ftq_stalls,frontend_metrics.max_ftq_occupancy,frontend_metrics.demand_requests,frontend_metrics.prefetch_requests,frontend_metrics.prefetch_useful,frontend_metrics.prefetch_late,frontend_metrics.prefetch_drops,frontend_metrics.recoveries,frontend_metrics.fast_overrides,frontend_metrics.predictor.btb_hits,frontend_metrics.predictor.tagged_hits,frontend_metrics.predictor.provider_hits[0],frontend_metrics.predictor.provider_hits[1],frontend_metrics.predictor.provider_hits[2],frontend_metrics.predictor.provider_hits[3],frontend_metrics.predictor.allocations,frontend_metrics.predictor.aging,frontend_metrics.predictor.lookups);
    normalized_state=csrs;normalized_state.mcycle=0;
    $write("CPU12_ARCH profile=%0d variant=%0d prediction=%0d latency=%0d pc=%h order=%h csr=%h registers=",profile,variant,prediction_enable,max_delay,model.pc,model.order,normalized_state);
    for(int r=0;r<32;r++)$write("%h:%h,",model.x[r],model.f[r]);$display("");
    $write("CPU12_ARCH_MEM profile=%0d variant=%0d prediction=%0d latency=%0d bytes=",profile,variant,prediction_enable,max_delay);
    foreach(model.memory.bytes[a])$write("%h:%h,",a,model.memory.bytes[a]);$display("");
    case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;seed=1;max_delay=0;random_state=1;tests=0;events=0;bus_checks=0;store_checks=0;dual_retire=0;quad_retire=0;
    all_replays=0;all_forwards=0;all_misses=0;policy_comparisons=0;csr_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;policy=cpu11_pkg::MEM_STORE_SET;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;prediction_enable=0;
    void'($value$plusargs("SEED=%d",seed));golden=new();
    for(int predicted=0;predicted<2;predicted++)for(int delay_index=0;delay_index<3;delay_index++)begin
      prediction_enable=1'(predicted);max_delay=delay_index==0?0:delay_index==1?7:31;
      for(int workload=0;workload<8;workload++)begin
        case(workload)0:experiment_profile=8;1:experiment_profile=15;2:experiment_profile=16;3:experiment_profile=19;
          4:experiment_profile=21;5:experiment_profile=25;6:experiment_profile=26;default:experiment_profile=28;endcase
        run_case(experiment_profile,0,2);
      end
    end
    assert(csr_checks==48&&tests==48&&events>0&&bus_checks>0)else $fatal(1,"CPU12_ABLATION_INVENTORY");
    $display("CPU12_ABLATION_PASS ftq=%0d prefetch=%0d tests=%0d events=%0d bus_checks=%0d store_checks=%0d csr_checks=%0d seed=%0d",FTQ,PREFETCH,tests,events,bus_checks,store_checks,csr_checks,seed);$finish;
  end
endmodule
