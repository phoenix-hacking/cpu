`timescale 1ns/1ps
module cpu13_capacity_tb;
  localparam int FTQ=8,OPCACHE_SETS=4,OPCACHE_WAYS=2;localparam bit PREFETCH=1;
  localparam int STAGE=13,WIDTH=4,ENTRIES=8;
  logic prediction_enable;
  cpu12_pkg::frontend_debug_t frontend_metrics;
  logic fusion_enable,opcache_enable,single_step;
  int ablation_mode,active_profile,trace_index,active_groups,active_alignment;
  logic[63:0] retire_tokens[WIDTH],fused_operations;
  cpu13_fusion_pkg::fusion_request_t fused_request;
  logic fused_ready,memory_execution;
  cpu13_fusion_pkg::fusion_debug_t fusion_metrics;
  cpu13_decode_pkg::opcache_debug_t opcache_metrics;
  cpu13_decode_pkg::opcache_event_t cache_events[cpu13_decode_pkg::OPCACHE_EVENTS];
  cpu12_pkg::front_event_t front_events[cpu12_pkg::FRONT_EVENTS];
  cpu08_pkg::issue_t scalar_issue[cpu08_pkg::FU_COUNT];
  logic[cpu08_pkg::FU_COUNT-1:0] scalar_ready;
  longint unsigned case_fused,case_scalar,case_memory,case_decode,case_hit,case_fresh,total_fused,total_hits,trace_checks,provenance_checks;
  typedef struct packed {logic[63:0] pc;bit hit;} delivery_t;
  delivery_t decode_queue[$];bit source_by_token[longint unsigned];
  cpu05_pkg::retire_t baseline_trace[12][$];
  bit recording;
  bit observed_groups[string];bit observed_starts[longint unsigned];
  int group_sets[4],loop_retirements,loop_iterations,max_occupancy,max_valid_slots,max_fragmented_slots;
  int observed_full_groups,observed_partial_groups;
  longint unsigned retired_loop_pc[longint unsigned],loop_hit_operations,loop_fresh_operations;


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
  // groups counts four-original-instruction loop-body units. Each unit is
  // 14 bytes, rotating its intended first PC through all four halfword-indexed
  // cache sets. Four/eight/twelve units straddle the nominal 32-slot capacity.
  // Actual accepted group masks/PCs are measured independently below: transport
  // fragmentation or conflict behavior is never assumed to match this nominal
  // instruction footprint.
  class capacity_image extends speculation_image;
    bit[63:0] loop_first,loop_end;
    function new(input int groups,alignment,input bit[31:0] seed_value=1);
      bit[63:0] random_value;
      super.new(0,seed_value);
      memory=new();cursor=base;constants=0;instructions=0;profile=groups;finish_cause=3;
      emit(32'h00007f17);emit(ri(24,0,0,20));
      while(int'(cursor[2:0])!=alignment)half(16'h0001);
      loop_first=cursor;
      for(int group_index=0;group_index<groups;group_index++)begin
        random_value=random64();
        emit((32'(random_value)&32'hfffff000)|32'h000002b7);
        emit(ri(int'(random_value>>32),5,0,5));
        if(group_index+1==groups)begin
          half(16'h1a7d); // C.ADDI x20,-1.
          emit(ref_branch(int'(loop_first-cursor),20,1));
        end else begin
          emit(rr(0,5,6,0,6));half(16'h0385); // ADD x6,x6,x5; C.ADDI x7,1.
        end
      end
      loop_end=cursor;finish_pc=cursor;emit(32'h00100073);
      repeat(4)emit(32'h00000013);
      if(loop_end-loop_first!=64'(groups*14))$fatal(1,"CPU13_CAPACITY_IMAGE_BYTES");
    endfunction
  endclass
  capacity_image program_data;
  rv64_model model,baseline[12];
  rv64_memory physical,visible;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done,atomic_pending,atomic_sc;
  bit[63:0] expected_word,atomic_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks,store_checks,dual_retire,quad_retire,all_replays,all_forwards,all_misses,policy_comparisons,csr_checks;
  string error_text;
  if(STAGE==13)begin: stage_13
    cpu13_core #(.RESET_PC(64'h80000000),.ENTRIES(ENTRIES),.FTQ_ENTRIES(FTQ),.PREFETCH_ENABLE(PREFETCH),.OPCACHE_SETS(OPCACHE_SETS),.OPCACHE_WAYS(OPCACHE_WAYS)) dut(
      .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .fusion_enable_i(fusion_enable),.opcache_enable_i(opcache_enable),.single_step_i(single_step),
      .prediction_enable_i(prediction_enable),.gshare_i(1'b1),.commit_ready_i(1'b1),.memory_policy_i(policy),
      .snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire_o(retired),.retire_token_o(retire_tokens),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(),.issue_o(scalar_issue),.issue_ready_o(scalar_ready),.result_o(),.result_ready_o(),.live_o(),
      .memory_result_o(),.memory_result_ready_o(),.memory_issue_o(memory_execution),.memory_token_o(),.memory_event_o(),.memory_completion_o(),.memory_replay_o(),.memory_translation_o(),.memory_debug_o(memory_debug),
      .recover_valid_o(),.recover_pc_o(),.recover_token_o(),.recover_inclusive_o(),
      .fusion_issue_o(fused_request),.fusion_issue_ready_o(fused_ready),.fusion_result_o(),.fusion_result_ready_o(),
      .fusion_debug_o(fusion_metrics),.opcache_debug_o(opcache_metrics),.opcache_events_o(cache_events),.fused_operations_o(fused_operations),
      .frontend_debug_o(frontend_metrics),.front_event_o(front_events),.service_requests_o(),.predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.context_flushes_o());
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
      $fatal(1,"CPU13_FULLCORE_AUTH side effect is not next independent instruction pc=%h addr=%h",model.pc,request.addr);
    insn=expected_effect.insn;if(expected_effect.length==2)insn=expand64(insn[15:0],legal);
    kind=MEM_WRITE;operand=expected_effect.mem_wdata;mask=expected_effect.mem_mask;
    if(insn[6:0]==7'h2f)begin
      kind=insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO);
      operand=model.x[insn[24:20]]<<(int'(request.addr[2:0])*8);
      mask=8'(((1<<(1<<int'(insn[13:12])))-1)<<int'(request.addr[2:0]));
      if(kind==MEM_LR)mask=0;
      if(request.amo!=insn[31:27])$fatal(1,"CPU13_FULLCORE_AUTH wrong atomic operation");
    end
    if(request.kind!=kind||request.wstrb!=mask||request.size!={1'b0,insn[13:12]}||
      (kind!=MEM_LR&&((request.wdata^operand)&model.mask64(mask))!=0))$fatal(1,"CPU13_FULLCORE_AUTH wrong byte effect");
    store_checks++;
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin memory_busy=0;core_busy=0;time_value=0;mrsp='0;delay_count=0;atomic_pending=0;end
    else if(case_active)begin
      time_value++;model.tick(time_value);
      if(fused_request.valid&&fused_ready)case_fused++;
      if(memory_execution)case_memory++;
      for(int fu=0;fu<cpu08_pkg::FU_COUNT;fu++)if(scalar_issue[fu].valid&&scalar_ready[fu])case_scalar++;
      // Cache source provenance follows actual FIFO acceptance -> dispatch
      // token -> retirement. Recovery discards queued instructions; squashed
      // tokens cannot contribute to retired observations.
      for(int e=0;e<cpu12_pkg::FRONT_EVENTS;e++)if(front_events[e].valid&&front_events[e].kind==cpu12_pkg::FRONT_DISPATCH)begin
        delivery_t delivery;
        if(decode_queue.size()==0)$fatal(1,"CPU13_CAPACITY_PROVENANCE_EMPTY");
        delivery=decode_queue.pop_front();
        if(delivery.pc!=front_events[e].pc)$fatal(1,"CPU13_CAPACITY_PROVENANCE_PC");
        source_by_token[front_events[e].token]=delivery.hit;provenance_checks++;
      end
      for(int e=0;e<cpu13_decode_pkg::OPCACHE_EVENTS;e++)if(cache_events[e].valid&&cache_events[e].kind==cpu13_decode_pkg::OC_CONSUME)begin
        if(cache_events[e].pc[0]>=program_data.loop_first&&cache_events[e].pc[0]<program_data.loop_end)begin
          string group_key;int set_index;
          group_key=$sformatf("%h:%h:%h",cache_events[e].pc[0],cache_events[e].mask,cache_events[e].length);
          set_index=int'((cache_events[e].pc[0]>>1)%64'(OPCACHE_SETS));
          if(cache_events[e].set_index!=8'(set_index))$fatal(1,"CPU13_CAPACITY_SET_INDEX");
          observed_starts[cache_events[e].pc[0]]=1;
          if(!observed_groups.exists(group_key))begin
            observed_groups[group_key]=1;group_sets[set_index]++;
            if(cache_events[e].mask==4'b1111)observed_full_groups++;else observed_partial_groups++;
          end
        end
        for(int lane=0;lane<4;lane++)if(cache_events[e].accepted[lane])begin
          delivery_t delivery;
          delivery.pc=cache_events[e].pc[lane];delivery.hit=cache_events[e].hit;decode_queue.push_back(delivery);
          case_decode++;if(delivery.hit)case_hit++;else case_fresh++;
          if(delivery.pc>=program_data.loop_first&&delivery.pc<program_data.loop_end)begin
            if(delivery.hit)loop_hit_operations++;else loop_fresh_operations++;
          end
        end
      end
      for(int e=0;e<cpu12_pkg::FRONT_EVENTS;e++)if(front_events[e].valid&&
        (front_events[e].kind==cpu12_pkg::FRONT_RECOVER||front_events[e].kind==cpu12_pkg::FRONT_FENCE))decode_queue.delete();
      if(cvalid&&cready)begin
        if(core_busy)$fatal(1,"CPU13_FULLCORE_OWNER duplicate core transaction");
        held_core=creq;core_busy=1;expected_word=visible.read(creq.addr&~64'd7,8);
        expected_sc=model.reservation_valid&&model.reservation_byte_address==creq.addr&&model.reservation_bytes==(1<<int'(creq.size));
        expected_effect='0;if(creq.kind!=MEM_READ)authorize(creq);
      end
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"CPU13_FULLCORE_OWNER duplicate external request");
        pending=mreq;memory_busy=1;delay_count=max_delay;mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k])begin
            bit direct;bit[7:0] expected_byte;
            direct=core_busy&&held_core.kind==MEM_WRITE&&expected_effect.mem_write&&mreq.addr==expected_effect.mem_addr&&mreq.wstrb==expected_effect.mem_mask;
            expected_byte=direct?expected_effect.mem_wdata[k*8+:8]:visible.get8((mreq.addr&~64'd7)+64'(k));
            if(mreq.wdata[k*8+:8]!=expected_byte)$fatal(1,"CPU13_FULLCORE_WRITEBACK unauthorized byte");
          end
        end else $fatal(1,"CPU13_FULLCORE_ATOMIC atomic escaped coherent serialization");
        bus_checks++;
      end
      if(mrvalid&&mrready)begin
        if(!memory_busy)$fatal(1,"CPU13_FULLCORE_OWNER unowned response");
        if(!mrsp.error&&pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      if(crvalid&&crready)begin
        if(!core_busy||crsp.id!=held_core.id)$fatal(1,"CPU13_FULLCORE_OWNER wrong core response");
        if(crsp.error)$fatal(1,"CPU13_FULLCORE_BUS unexpected bus error");
        if((held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)&&crsp.rdata!=expected_word)
          $fatal(1,"CPU13_FULLCORE_BUS read addr=%h got=%h expected=%h",held_core.addr,crsp.rdata,expected_word);
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU13_FULLCORE_RESERVATION wrong SC outcome");
        if(held_core.kind inside {MEM_LR,MEM_SC,MEM_AMO})begin atomic_pending=1;atomic_word=expected_word;atomic_sc=expected_sc;end
        if(expected_effect.mem_write)visible.masked_write(expected_effect.mem_addr,expected_effect.mem_wdata,expected_effect.mem_mask);
        core_busy=0;
      end
      #1;
      if(int'(opcache_metrics.occupancy)>max_occupancy)max_occupancy=int'(opcache_metrics.occupancy);
      if(int'(opcache_metrics.valid_slots)>max_valid_slots)max_valid_slots=int'(opcache_metrics.valid_slots);
      if(int'(opcache_metrics.fragmented_slots)>max_fragmented_slots)max_fragmented_slots=int'(opcache_metrics.fragmented_slots);
      if(int'(opcache_metrics.occupancy)>OPCACHE_SETS*OPCACHE_WAYS||
        opcache_metrics.valid_slots+opcache_metrics.fragmented_slots!=opcache_metrics.occupancy*4)
        $fatal(1,"CPU13_CAPACITY_STORAGE_ACCOUNTING");
      begin int count;count=0;
        for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
          model.bus_result_valid=atomic_pending&&retired[lane].insn[6:0]==7'h2f;
          if(model.bus_result_valid)begin model.bus_result=atomic_word;model.bus_sc_success=atomic_sc;atomic_pending=0;end
          if(!source_by_token.exists(retire_tokens[lane]))$fatal(1,"CPU13_CAPACITY_RETIRE_PROVENANCE");
          if(single_step&&lane>0)$fatal(1,"CPU13_CAPACITY_SINGLE_STEP");
          if(recording)baseline_trace[active_profile].push_back(retired[lane]);
          else begin
            if(trace_index>=baseline_trace[active_profile].size()||retired[lane]!==baseline_trace[active_profile][trace_index])
              $fatal(1,"CPU13_CAPACITY_TRACE profile=%0d mode=%0d event=%0d",active_profile,ablation_mode,trace_index);
            trace_checks++;
          end
          trace_index++;
          if(retired[lane].pc>=program_data.loop_first&&retired[lane].pc<program_data.loop_end)begin
            loop_retirements++;retired_loop_pc[retired[lane].pc]++;
            if(retired[lane].pc==program_data.loop_first)loop_iterations++;
          end
          error_text=model.check(retired[lane]);
          if(error_text!="")$fatal(1,"CPU13_FULLCORE_DIFF stage=%0d profile=%0d policy=%0d %s",STAGE,program_data.profile,policy,error_text);
          events++;count++;
          if(retired[lane].trap)begin
            if(retired[lane].pc!=program_data.finish_pc||retired[lane].cause!=program_data.finish_cause)
              $fatal(1,"CPU13_FULLCORE_TRAP unexpected terminal pc=%h cause=%d",retired[lane].pc,retired[lane].cause);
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
  task automatic run_case(input int groups,alignment,mode);
    int cycles,profile;csr_state_t expected_state,observed_state;
    profile=(groups/4-1)*4+alignment/2;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;policy=cpu11_pkg::MEM_STORE_SET;
    active_profile=profile;active_groups=groups;active_alignment=alignment;ablation_mode=mode;
    fusion_enable=1'(mode&1);opcache_enable=1'((mode>>1)&1);
    single_step=0;max_delay=3;prediction_enable=1;recording=mode==0;trace_index=0;
    case_fused=0;case_scalar=0;case_memory=0;case_decode=0;case_hit=0;case_fresh=0;
    decode_queue.delete();source_by_token.delete();observed_groups.delete();observed_starts.delete();retired_loop_pc.delete();
    for(int set_index=0;set_index<OPCACHE_SETS;set_index++)group_sets[set_index]=0;
    loop_retirements=0;loop_iterations=0;max_occupancy=0;max_valid_slots=0;max_fragmented_slots=0;
    observed_full_groups=0;observed_partial_groups=0;loop_hit_operations=0;loop_fresh_operations=0;
    random_state=seed^(profile*32'h45d9f3b)^mode;if(random_state==0)random_state=1;
    program_data=new(groups,alignment,32'(seed));physical=new();visible=new();
    foreach(program_data.memory.bytes[a])begin physical.bytes[a]=program_data.memory.bytes[a];visible.bytes[a]=program_data.memory.bytes[a];end
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<250000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU13_CAPACITY_TIMEOUT groups=%0d alignment=%0d mode=%0d pc=%h",groups,alignment,mode,model.pc);
    expected_state=model.state;observed_state=csrs;expected_state.mcycle=0;observed_state.mcycle=0;
    if(observed_state!==expected_state)$fatal(1,"CPU13_CAPACITY_CSR_STATE");
    csr_checks++;
    if(loop_iterations!=24||loop_retirements!=24*groups*4||retired_loop_pc.num()!=groups*4)
      $fatal(1,"CPU13_CAPACITY_BODY_INVENTORY iterations=%0d events=%0d pcs=%0d",loop_iterations,loop_retirements,retired_loop_pc.num());
    foreach(retired_loop_pc[pc])if(retired_loop_pc[pc]!=24)$fatal(1,"CPU13_CAPACITY_BODY_PC_COUNT");
    if(fused_operations!=case_fused||fusion_metrics.issued_pairs!=case_fused)$fatal(1,"CPU13_CAPACITY_FUSED_ACCOUNTING");
    if(backend_debug.issued!=case_scalar+case_memory+2*case_fused)$fatal(1,"CPU13_CAPACITY_EXECUTION_ACCOUNTING");
    if(opcache_metrics.decoded_operations!=case_decode||opcache_metrics.hit_operations!=case_hit||opcache_metrics.fresh_operations!=case_fresh)
      $fatal(1,"CPU13_CAPACITY_DECODE_ACCOUNTING");
    if(!fusion_enable&&case_fused!=0)$fatal(1,"CPU13_CAPACITY_DISABLED_FUSION");
    if(!opcache_enable&&(case_hit!=0||max_occupancy!=0))$fatal(1,"CPU13_CAPACITY_DISABLED_CACHE");
    if(opcache_metrics.source_switch_bubbles!=0)$fatal(1,"CPU13_CAPACITY_UNEXPECTED_SWITCH_BUBBLE");
    if(observed_groups.num()==0||observed_groups.num()!=observed_full_groups+observed_partial_groups)
      $fatal(1,"CPU13_CAPACITY_GROUP_INVENTORY");
    if(recording)baseline[profile]=model;
    else begin
      if(trace_index!=baseline_trace[profile].size())$fatal(1,"CPU13_CAPACITY_TRACE_LENGTH");
      for(int r=0;r<32;r++)if(model.x[r]!=baseline[profile].x[r]||model.f[r]!=baseline[profile].f[r])
        $fatal(1,"CPU13_CAPACITY_REGISTER_EQUIVALENCE");
      expected_state=baseline[profile].state;observed_state=model.state;expected_state.mcycle=0;observed_state.mcycle=0;
      if(expected_state!==observed_state)$fatal(1,"CPU13_CAPACITY_CSR_EQUIVALENCE");
      foreach(model.memory.bytes[a])if(model.memory.get8(a)!=baseline[profile].memory.get8(a))$fatal(1,"CPU13_CAPACITY_MEMORY_EQUIVALENCE");
      foreach(baseline[profile].memory.bytes[a])if(model.memory.get8(a)!=baseline[profile].memory.get8(a))$fatal(1,"CPU13_CAPACITY_MEMORY_OMISSION");
      policy_comparisons++;
    end
    $display("CPU13_MATRIX id=CPU13-V007 group=decode_capacity cell=groups=%0d,alignment=%0d,mode=%0d checks=%0d",groups,alignment,mode,trace_index);
    // Count actual original work and actual execution handshakes separately.
    // Decoded operations include wrong-path deliveries. Nominal body groups
    // are not asserted to equal actual resident groups or guaranteed capacity.
    $display("CPU13_CAPACITY sets=4 ways=2 groups=%0d alignment=%0d mode=%0d body_bytes=%0d body_instructions=%0d iterations=%0d cycles=%0d retirement_records=%0d architectural_instructions=%0d allocated_original_operations=%0d issued_original_operations=%0d execution_requests=%0d fused_executions=%0d ordinary_execution_requests=%0d memory_execution_requests=%0d decoded_operations=%0d fresh_operations=%0d hit_operations=%0d decoder_active_cycles=%0d decoder_active_lanes=%0d source_switches=%0d source_switch_bubbles=%0d occupancy=%0d valid_slots=%0d fragmented_slots=%0d fill_installs=%0d fill_rejects=%0d replacements=%0d max_occupancy=%0d max_valid_slots=%0d max_fragmented_slots=%0d observed_groups=%0d observed_starts=%0d full_groups=%0d partial_groups=%0d set0_groups=%0d set1_groups=%0d set2_groups=%0d set3_groups=%0d loop_hit_operations=%0d loop_fresh_operations=%0d seed=%0d",groups,alignment,mode,groups*14,groups*4,loop_iterations,cycles,model.order,model.state.minstret,backend_debug.dispatched,backend_debug.issued,case_scalar+case_memory+case_fused,case_fused,case_scalar,case_memory,case_decode,case_fresh,case_hit,opcache_metrics.decoder_active_cycles,opcache_metrics.decoder_active_lanes,opcache_metrics.source_switches,opcache_metrics.source_switch_bubbles,opcache_metrics.occupancy,opcache_metrics.valid_slots,opcache_metrics.fragmented_slots,opcache_metrics.fill_installs,opcache_metrics.fill_rejects,opcache_metrics.replacements,max_occupancy,max_valid_slots,max_fragmented_slots,observed_groups.num(),observed_starts.num(),observed_full_groups,observed_partial_groups,group_sets[0],group_sets[1],group_sets[2],group_sets[3],loop_hit_operations,loop_fresh_operations,seed);
    total_fused+=case_fused;total_hits+=case_hit;case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;seed=1;max_delay=0;random_state=1;tests=0;events=0;bus_checks=0;store_checks=0;dual_retire=0;quad_retire=0;
    all_replays=0;all_forwards=0;all_misses=0;policy_comparisons=0;csr_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;policy=cpu11_pkg::MEM_STORE_SET;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;prediction_enable=1;fusion_enable=0;opcache_enable=0;single_step=0;
    total_fused=0;total_hits=0;trace_checks=0;provenance_checks=0;
    void'($value$plusargs("SEED=%d",seed));golden=new();
    for(int groups=4;groups<=12;groups+=4)for(int alignment=0;alignment<8;alignment+=2)
      for(int mode=0;mode<4;mode++)run_case(groups,alignment,mode);
    if(tests!=48||csr_checks!=48||policy_comparisons!=36||trace_checks==0||provenance_checks==0||total_fused==0||total_hits==0)
      $fatal(1,"CPU13_CAPACITY_INVENTORY tests=%0d comparisons=%0d fused=%0d hits=%0d",tests,policy_comparisons,total_fused,total_hits);
    $display("CPU13_CAPACITY_PASS tests=%0d events=%0d bus_checks=%0d csr_checks=%0d comparisons=%0d trace_checks=%0d provenance_checks=%0d fused=%0d hits=%0d seed=%0d",tests,events,bus_checks,csr_checks,policy_comparisons,trace_checks,provenance_checks,total_fused,total_hits,seed);$finish;
  end
endmodule
