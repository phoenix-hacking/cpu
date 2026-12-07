`timescale 1ns/1ps
module cpu13_ablation_tb;
  localparam int FTQ=8,OPCACHE_SETS=16,OPCACHE_WAYS=4;localparam bit PREFETCH=1;
  localparam int STAGE=13,WIDTH=4,ENTRIES=8;
  logic prediction_enable;
  cpu12_pkg::frontend_debug_t frontend_metrics;
  logic fusion_enable,opcache_enable,single_step;
  int experiment_profile,ablation_mode,active_profile,trace_index;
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
  cpu05_pkg::retire_t baseline_trace[10][$];
  logic[63:0] previous_pc;int first_entries,second_entries,entry_hits,entry_misses;
  bit recording,collapsed_negative_used;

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
  class decode_image extends speculation_image;
    bit[63:0] entry_first,entry_second;
    function bit[31:0] jump(input int offset,rd=1);
      return (32'((offset>>20)&1)<<31)|(32'((offset>>1)&1023)<<21)|
        (32'((offset>>11)&1)<<20)|(32'((offset>>12)&255)<<12)|(32'(rd)<<7)|32'h6f;
    endfunction
    function new(input int scenario,input bit[31:0] seed_value=1);
      bit[63:0] loop_pc,target,call_pc[16],literal_address[16],return_literal[16];
      int call_count,literal_count;
      bit[63:0] random_value;
      super.new(scenario==9?4:0,seed_value);
      entry_first=0;entry_second=0;
      if(scenario==9)begin
        cursor=finish_pc;emit(32'h000012b7);emit(ri(-1,5,0,5));finish_pc=cursor;emit(32'h00100073);
      end else begin
        memory=new();cursor=base;constants=0;instructions=0;profile=scenario;finish_cause=3;
        emit(32'h00007f17);
        for(int n=0;n<64;n++)memory.write(data_base+64'(n*8),64'h0123456789abcdef^64'(n),8);
        case(scenario)
          0:begin
            emit(ri(12,0,0,20));loop_pc=cursor;
            emit(32'h812342b7);emit(ri(-17,5,0,5));emit(rr(0,5,6,0,6));
            emit(32'h00001037);emit(ri(-1,0,0,0));
            emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
          end
          1:begin
            emit(ri(10,0,0,20));loop_pc=cursor;
            half(16'h6285);half(16'h12fd); // C.LUI x5,1; C.ADDI x5,-1.
            emit(32'h00001337);half(16'h0305); // LUI x6; C.ADDI x6,1.
            half(16'h6385);emit(ri(-2048,7,0,7));
            emit(32'hfffff437);emit(ri(2047,8,0,8));emit(rr(0,5,8,0,9));
            emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
          end
          2:begin
            // First warm the pair, then repeatedly enter its second instruction
            // from an architectural JAL using new register values each time.
            call_count=0;emit(ri(17,0,0,5));call_pc[call_count++]=cursor;emit(0);
            emit(ri(6,0,0,20));loop_pc=cursor;
            emit(ri(17,0,0,5));call_pc[call_count++]=cursor;emit(0);
            emit(ri(-31,0,0,5));call_pc[call_count++]=cursor;emit(0);
            emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
            finish_pc=cursor;emit(32'h00100073);target=cursor;entry_first=target;entry_second=target+4;
            emit(32'h000012b7);emit(ri(1,5,0,5));emit(ri(0,1,0,0,103));repeat(4)emit(32'h00000013);
            memory.write(call_pc[0],{32'b0,jump(int'(target-call_pc[0]))},4);
            memory.write(call_pc[1],{32'b0,jump(int'(target+4-call_pc[1]))},4);
            memory.write(call_pc[2],{32'b0,jump(int'(target+4-call_pc[2]))},4);
          end
          3:begin
            call_pc[0]=cursor;emit(0);literal_count=0;
            for(int n=0;n<2;n++)begin
              emit(ri(n==0?73:-31,0,0,5));
              return_literal[n]=pool+64'(constants*8);literal(1,0);
              literal_address[n]=pool+64'(constants*8);literal(10,0);
              emit(csr('h341,10,1,0));literal(11,64'h1800);emit(csr('h300,11,2,0));emit(32'h30200073);
              memory.write(return_literal[n],cursor,8);literal_count++;
            end
            finish_pc=cursor;emit(32'h00100073);target=cursor;entry_first=target;entry_second=target+4;
            emit(32'h000012b7);emit(ri(1,5,0,5));emit(ri(0,1,0,0,103));repeat(4)emit(32'h00000013);
            memory.write(call_pc[0],{32'b0,jump(int'(target-call_pc[0]))},4);
            for(int n=0;n<literal_count;n++)memory.write(literal_address[n],target+4,8);
          end
          4,5:begin
            // Warm repeated legal pairs before placing an illegal encoding at
            // either original boundary of a final candidate pair.
            emit(ri(4,0,0,20));loop_pc=cursor;emit(32'h000012b7);emit(ri(-1,5,0,5));
            emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
            if(scenario==5)emit(32'h000012b7);
            finish_pc=cursor;finish_cause=2;emit(32'hffffffff);
            if(scenario==4)emit(ri(1,5,0,5));
          end
          6,7:begin
            // The first call populates decoded state. A real SW modifies code,
            // FENCE.I synchronizes it, and JAL enters the modified second PC.
            call_pc[0]=cursor;emit(0);
            literal_address[0]=pool+64'(constants*8);literal(28,0);
            literal(27,scenario==6?64'h00728293:64'h00010289);
            emit(ss(0,27,28,2));emit(32'h0000100f);emit(ri(91,0,0,5));
            call_pc[1]=cursor;emit(0);finish_pc=cursor;emit(32'h00100073);
            target=cursor;entry_first=target;entry_second=target+4;
            emit(32'h000012b7);emit(ri(1,5,0,5));emit(ri(0,1,0,0,103));repeat(4)emit(32'h00000013);
            memory.write(call_pc[0],{32'b0,jump(int'(target-call_pc[0]))},4);
            memory.write(call_pc[1],{32'b0,jump(int'(target+4-call_pc[1]))},4);
            memory.write(literal_address[0],target+4,8);
          end
          8:begin
            literal(29,data_base);emit(ri(1,0,0,2));
            for(int n=0;n<24;n++)begin
              random_value=random64();emit((32'(random_value)&32'hfffff000)|32'h000002b7);
              emit(ri(int'(random_value>>32),5,0,5));emit(rr(1,2,5,0,6));
              emit(ss((n%16)*8,6,29,3));emit(ri((n%16)*8,29,3,7,3));emit(rr(0,5,7,4,8));
              // A true near match must use a different live source mapping.
              emit(32'h000014b7);emit(ri(n-12,8,0,9));
            end
          end
          default:$fatal(1,"CPU13 unknown decode ablation program");
        endcase
        if(scenario inside {0,1,8})begin finish_pc=cursor;emit(32'h00100073);end
      end
      profile=scenario;
    endfunction
  endclass
  decode_image program_data;
  rv64_model model,baseline[10];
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
        if(decode_queue.size()==0)$fatal(1,"CPU13_ABLATION_PROVENANCE_EMPTY");
        delivery=decode_queue.pop_front();
        if(delivery.pc!=front_events[e].pc)$fatal(1,"CPU13_ABLATION_PROVENANCE_PC");
        source_by_token[front_events[e].token]=delivery.hit;provenance_checks++;
      end
      for(int e=0;e<cpu13_decode_pkg::OPCACHE_EVENTS;e++)if(cache_events[e].valid&&cache_events[e].kind==cpu13_decode_pkg::OC_CONSUME)begin
        for(int lane=0;lane<4;lane++)if(cache_events[e].accepted[lane])begin
          delivery_t delivery;
          delivery.pc=cache_events[e].pc[lane];delivery.hit=cache_events[e].hit;decode_queue.push_back(delivery);
          case_decode++;if(delivery.hit)case_hit++;else case_fresh++;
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
      begin int count;count=0;
        for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
          model.bus_result_valid=atomic_pending&&retired[lane].insn[6:0]==7'h2f;
          if(model.bus_result_valid)begin model.bus_result=atomic_word;model.bus_sc_success=atomic_sc;atomic_pending=0;end
          if(!source_by_token.exists(retire_tokens[lane]))$fatal(1,"CPU13_ABLATION_RETIRE_PROVENANCE");
          if(single_step&&lane>0)$fatal(1,"CPU13_ABLATION_SINGLE_STEP");
          if(recording)baseline_trace[active_profile].push_back(retired[lane]);
          else begin
            if(trace_index>=baseline_trace[active_profile].size()||retired[lane]!==baseline_trace[active_profile][trace_index])
              $fatal(1,"CPU13_ABLATION_TRACE profile=%0d mode=%0d event=%0d",active_profile,ablation_mode,trace_index);
            trace_checks++;
          end
          trace_index++;
          if(retired[lane].pc==program_data.entry_first)first_entries++;
          if(retired[lane].pc==program_data.entry_second&&previous_pc!=program_data.entry_first)begin
            second_entries++;
            if(source_by_token[retire_tokens[lane]])entry_hits++;else entry_misses++;
            $display("CPU13_ENTRY_BOUNDARY target=%0d mode=%0d step=%0d latency=%0d point=second source=%h hit=%0d token=%0d",active_profile==3,ablation_mode,single_step,max_delay,model.x[5],source_by_token[retire_tokens[lane]],retire_tokens[lane]);
            if(active_profile==3&&source_by_token[retire_tokens[lane]])$fatal(1,"CPU13_MRET_MUST_INVALIDATE");
          end
          previous_pc=retired[lane].pc;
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
  task automatic run_case(input int profile,mode,debug_step,latency);
    int cycles;csr_state_t expected_state,observed_state;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;policy=cpu11_pkg::MEM_STORE_SET;
    active_profile=profile;ablation_mode=mode;fusion_enable=1'(mode&1);opcache_enable=1'((mode>>1)&1);
    single_step=1'(debug_step);max_delay=latency;prediction_enable=1;
    recording=mode==0&&debug_step==0&&latency==0;
    trace_index=0;first_entries=0;second_entries=0;entry_hits=0;entry_misses=0;previous_pc=0;
    case_fused=0;case_scalar=0;case_memory=0;case_decode=0;case_hit=0;case_fresh=0;decode_queue.delete();source_by_token.delete();
    random_state=seed^(profile*32'h45d9f3b)^mode^latency;if(random_state==0)random_state=1;
    program_data=new(profile,32'(seed));physical=new();visible=new();
    foreach(program_data.memory.bytes[a])begin physical.bytes[a]=program_data.memory.bytes[a];visible.bytes[a]=program_data.memory.bytes[a];end
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<250000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU13_ABLATION_TIMEOUT profile=%0d mode=%0d pc=%h",profile,mode,model.pc);
    expected_state=model.state;observed_state=csrs;
    // Collapse two original retirements into one only in the sampled DUT
    // accounting, after an actual dual-result execution handshake was seen.
    if($test$plusargs("FUSED_RETIRED_NEGATIVE")&&case_fused!=0)begin observed_state.minstret--;collapsed_negative_used=1;end
    expected_state.mcycle=0;observed_state.mcycle=0;
    if(observed_state!==expected_state)$fatal(1,"CPU13_FUSED_RETIRED_COUNT profile=%0d mode=%0d fused=%0d minstret=%0d expected=%0d",profile,mode,case_fused,observed_state.minstret,expected_state.minstret);
    csr_checks++;
    if(fused_operations!=case_fused||fusion_metrics.issued_pairs!=case_fused)$fatal(1,"CPU13_ABLATION_FUSED_ACCOUNTING");
    if(backend_debug.issued!=case_scalar+case_memory+2*case_fused)$fatal(1,"CPU13_ABLATION_EXECUTION_ACCOUNTING");
    if(opcache_metrics.decoded_operations!=case_decode||opcache_metrics.hit_operations!=case_hit||opcache_metrics.fresh_operations!=case_fresh)
      $fatal(1,"CPU13_ABLATION_DECODE_ACCOUNTING");
    if((!fusion_enable||single_step)&&case_fused!=0)$fatal(1,"CPU13_ABLATION_DISABLED_FUSION");
    if(!opcache_enable&&case_hit!=0)$fatal(1,"CPU13_ABLATION_DISABLED_CACHE");
    if(recording)baseline[profile]=model;
    else begin
      if(trace_index!=baseline_trace[profile].size())$fatal(1,"CPU13_ABLATION_TRACE_LENGTH");
      for(int r=0;r<32;r++)if(model.x[r]!=baseline[profile].x[r]||model.f[r]!=baseline[profile].f[r])
        $fatal(1,"CPU13_ABLATION_REGISTER_EQUIVALENCE");
      expected_state=baseline[profile].state;observed_state=model.state;expected_state.mcycle=0;observed_state.mcycle=0;
      if(expected_state!==observed_state)$fatal(1,"CPU13_ABLATION_CSR_EQUIVALENCE");
      foreach(model.memory.bytes[a])if(model.memory.get8(a)!=baseline[profile].memory.get8(a))$fatal(1,"CPU13_ABLATION_MEMORY_EQUIVALENCE");
      foreach(baseline[profile].memory.bytes[a])if(model.memory.get8(a)!=baseline[profile].memory.get8(a))$fatal(1,"CPU13_ABLATION_MEMORY_OMISSION");
      policy_comparisons++;
    end
    if(profile inside {2,3})begin
      if(profile==2&&opcache_enable&&entry_hits==0)$fatal(1,"CPU13_ABLATION_SECOND_ENTRY_HIT_NOT_REACHED");
      if(first_entries==0||second_entries==0||entry_hits+entry_misses!=second_entries)$fatal(1,"CPU13_ABLATION_SECOND_ENTRY");
      $display("CPU13_ENTRY target=%0d mode=%0d step=%0d latency=%0d first=%0d second=%0d hit=%0d miss=%0d",profile==3,mode,debug_step,latency,first_entries,second_entries,entry_hits,entry_misses);
      $display("CPU13_MATRIX id=CPU13-V003 group=architectural_entry cell=target=%0d,mode=%0d,step=%0d,latency=%0d checks=%0d",profile==3,mode,debug_step,latency,first_entries+second_entries);
    end
    if(profile==0||profile==1||profile==8)
      $display("CPU13_MATRIX id=CPU13-V005 group=dynamic_execution cell=family=%0d,mode=%0d,step=%0d,latency=%0d checks=%0d",profile,mode,debug_step,latency,trace_index);
    if(profile==4||profile==5)
      $display("CPU13_MATRIX id=CPU13-V004 group=architectural_illegal cell=member=%0d,mode=%0d,step=%0d,latency=%0d checks=%0d",profile-4,mode,debug_step,latency,trace_index);
    if(profile==6||profile==7)
      $display("CPU13_MATRIX id=CPU13-V009 group=architectural_smc cell=new_length=%0d,mode=%0d,step=%0d,latency=%0d checks=%0d",profile==6?4:2,mode,debug_step,latency,trace_index);
    $display("CPU13_MATRIX id=CPU13-V011 group=four_modes cell=mode=%0d,family=%0d,step=%0d,latency=%0d checks=%0d",mode,profile,debug_step,latency,trace_index);
    // Architectural instructions exclude the terminal trap. Decode deliveries
    // include wrong-path work; fused executions and original instructions are
    // distinct quantities, never interchangeable IPC denominators.
    $display("CPU13_EXPERIMENT opcache_sets=16 opcache_ways=4 profile=%0d mode=%0d step=%0d latency=%0d cycles=%0d retirement_records=%0d architectural_instructions=%0d allocated_original_operations=%0d issued_original_operations=%0d execution_requests=%0d fused_executions=%0d ordinary_execution_requests=%0d memory_execution_requests=%0d decoded=%0d fresh=%0d hit=%0d decoder_cycles=%0d decoder_lanes=%0d switches=%0d switch_bubbles=%0d occupancy=%0d valid_slots=%0d fragmented_slots=%0d fills=%0d rejects=%0d seed=%0d",profile,mode,debug_step,latency,cycles,model.order,model.state.minstret,backend_debug.dispatched,backend_debug.issued,case_scalar+case_memory+case_fused,case_fused,case_scalar,case_memory,case_decode,case_fresh,case_hit,opcache_metrics.decoder_active_cycles,opcache_metrics.decoder_active_lanes,opcache_metrics.source_switches,opcache_metrics.source_switch_bubbles,opcache_metrics.occupancy,opcache_metrics.valid_slots,opcache_metrics.fragmented_slots,opcache_metrics.fill_installs,opcache_metrics.fill_rejects,seed);
    total_fused+=case_fused;total_hits+=case_hit;case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;seed=1;max_delay=0;random_state=1;tests=0;events=0;bus_checks=0;store_checks=0;dual_retire=0;quad_retire=0;
    all_replays=0;all_forwards=0;all_misses=0;policy_comparisons=0;csr_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;policy=cpu11_pkg::MEM_STORE_SET;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;prediction_enable=1;fusion_enable=0;opcache_enable=0;single_step=0;
    total_fused=0;total_hits=0;trace_checks=0;provenance_checks=0;collapsed_negative_used=0;
    void'($value$plusargs("SEED=%d",seed));golden=new();
    for(int delay_index=0;delay_index<2;delay_index++)for(int debug_step=0;debug_step<2;debug_step++)
      for(int mode=0;mode<4;mode++)for(int profile=0;profile<10;profile++)run_case(profile,mode,debug_step,delay_index==0?0:7);
    if($test$plusargs("FUSED_RETIRED_NEGATIVE")&&!collapsed_negative_used)$fatal(1,"CPU13_ABLATION_NEGATIVE_NOT_REACHED");
    if(tests!=160||csr_checks!=160||policy_comparisons!=150||total_fused==0||total_hits==0||trace_checks==0||provenance_checks==0)
      $fatal(1,"CPU13_ABLATION_INVENTORY tests=%0d comparisons=%0d fused=%0d hits=%0d",tests,policy_comparisons,total_fused,total_hits);
    $display("CPU13_ABLATION_PASS tests=%0d events=%0d bus_checks=%0d store_checks=%0d csr_checks=%0d comparisons=%0d trace_checks=%0d provenance_checks=%0d fused=%0d hits=%0d seed=%0d",tests,events,bus_checks,store_checks,csr_checks,policy_comparisons,trace_checks,provenance_checks,total_fused,total_hits,seed);$finish;
  end
endmodule
