`timescale 1ns/1ps
// Integer Sv39 and PMP programs use no external floating-point corpus.
// CPU15 in inherited mode, real Sv39 tables and PMP, software CSR/fence sequences,
// and an independent original-instruction/translation interpreter. No expected
// instruction, permission, physical address or hit comes from DUT cache tags.
module cpu15_context_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu05_ref_pkg::*;import cpu05_program_pkg::*;
  import cpu13_decode_pkg::*;
  localparam logic[63:0] BOOT=64'h8000_0000,MAIN=BOOT+64'h1000,HANDLER=BOOT+64'h2000;
  localparam logic[63:0] ROOT0=BOOT+64'h9000,ROOT1=BOOT+64'hc000;
  localparam logic[63:0] VA0=64'h4000_0000,VA1=VA0+64'h1000,USER_END=VA0+64'h2000;
  localparam logic[63:0] PA0=BOOT+64'h20000,PA1=BOOT+64'h24000,PA2=BOOT+64'h28000;
  localparam logic[63:0] SENTINEL=64'h1357_2468_7654_3210;
  localparam logic[31:0] OLD_LUI=32'h1234_52b7,OLD_ADDI=32'h6782_8293;
  localparam logic[31:0] NEW_LUI=32'h2345_62b7,NEW_ADDI=32'h3212_8293;

  class context_image extends program_image;
    bit[63:0] target_pc,mutation_pc,bridge_pc,expected_tval,expected_x5,fault_pa;
    int family,relation,context_kind,permission,heat,member,fault_phase,fault_kind;
    function void init_table(input bit[63:0] root,input bit contiguous);
      memory.write(root+8,(((root+4096)>>12)<<10)|1,8);
      // Identity-map the supervisor control code, pool and page-table pages.
      memory.write(root+16,((BOOT>>12)<<10)|64'hcf,8);
      memory.write(root+4096,(((root+8192)>>12)<<10)|1,8);
      memory.write(root+8192,((PA0>>12)<<10)|64'hcf,8);
      memory.write(root+8200,(((contiguous?PA0+4096:PA0)>>12)<<10)|64'hcf,8);
      memory.write(root+8208,((PA2>>12)<<10)|64'hdf,8);
    endfunction
    function void boot_code(input bit split_pmp);
      cursor=BOOT;emit(32'h0000_7f17); // AUIPC x30,7: independent literal pool.
      if(split_pmp)begin
        literal(29,(PA0+4096)>>2);emit(csr('h3b0,29,1,0));
        literal(29,(PA0+8192)>>2);emit(csr('h3b1,29,1,0));
        literal(29,64'h003f_ffff_ffff_ffff);emit(csr('h3b2,29,1,0));
        literal(29,64'h0f0f0f);emit(csr('h3a0,29,1,0));
      end else begin
        literal(29,64'h003f_ffff_ffff_ffff);emit(csr('h3b0,29,1,0));
        literal(29,64'h0f);emit(csr('h3a0,29,1,0));
      end
      literal(29,HANDLER);emit(csr('h305,29,1,0));
      literal(29,64'h8000_0000_0000_0000|(ROOT0>>12));emit(csr('h180,29,1,0));
      literal(29,64'h800);emit(csr('h300,29,1,0));
      literal(29,MAIN);emit(csr('h341,29,1,0));emit(32'h3020_0073);
      cursor=MAIN;
    endfunction
    function void body_at(input bit[63:0] physical,input bit changed);
      memory.write(physical,{32'b0,changed?NEW_LUI:OLD_LUI},4);
      memory.write(physical+4,{32'b0,changed?NEW_ADDI:OLD_ADDI},4);
      memory.write(physical+8,{32'b0,ri(1,6,0,6)},4);
      memory.write(physical+12,{32'b0,ri(1,7,0,7)},4);
      memory.write(physical+16,{32'b0,ri(0,1,0,0,'h67)},4);
    endfunction
    function void warm_target();
      literal(20,target_pc);
      if(heat!=0)for(int n=0;n<12;n++)emit(ri(0,20,0,1,'h67));
      // This retired marker precedes every mutation and platform fault event.
      mutation_pc=cursor;emit(ri(0,0,0,0));
    endfunction
    function void store_pte(input bit[63:0] address,value);
      literal(21,address);literal(22,value);emit(ss(0,22,21,3));
    endfunction
    function void context_case();
      bit[63:0] selected_pa,flags,pte_offset;
      target_pc=relation==0?VA0:VA1;
      body_at(PA0,0);body_at(PA1,1);memory.write(PA2,64'h0010_0073,4);
      boot_code(0);warm_target();
      selected_pa=relation==0?PA1:PA0;
      flags=permission==0?64'hcf:64'hc7;
      if(context_kind==3)flags|=64'h10;
      pte_offset=relation==0?64'd8192:64'd8200;
      // Homonyms remap a VA. Synonyms really write the shared physical code
      // through VA0 before executing VA1; the reference translates each store.
      if(relation!=0)begin
        literal(21,VA0);literal(22,{NEW_ADDI,NEW_LUI});emit(ss(0,22,21,3));
      end
      store_pte(ROOT0+pte_offset,((selected_pa>>12)<<10)|flags);
      store_pte(ROOT1+pte_offset,((selected_pa>>12)<<10)|flags);
      if(context_kind==1||context_kind==2)begin
        literal(29,64'h8000_0000_0000_0000|(context_kind==1?64'h0000_1000_0000_0000:64'b0)|
          ((context_kind==2?ROOT1:ROOT0)>>12));emit(csr('h180,29,1,0));
      end
      emit(32'h1200_0073);emit(32'h0000_100f); // SFENCE.VMA, FENCE.I.
      literal(5,SENTINEL);
      expected_x5=permission==0?64'h2345_6321:SENTINEL;
      expected_tval=permission==0?64'b0:target_pc;
      if(context_kind==3)begin
        bridge_pc=cursor;emit(32'h0000_0073); // Real S ecall enters M handler.
        finish_pc=permission==0?USER_END:target_pc;
        finish_cause=permission==0?64'd3:64'd12;
        cursor=HANDLER;
        literal(29,64'b0);emit(csr('h300,29,1,0)); // MPP=U.
        literal(29,target_pc);emit(csr('h341,29,1,0));
        literal(1,USER_END);emit(32'h3020_0073);
      end else begin
        emit(ri(0,20,0,1,'h67));finish_pc=permission==0?cursor:target_pc;
        finish_cause=permission==0?64'd3:64'd12;emit(32'h0010_0073);
      end
    endfunction
    function void fault_case();
      bit[63:0] start_offset;
      // A first-halfword fault starts at the denied page. A second-halfword
      // fault starts two bytes before it. The other pair member stays original.
      start_offset=4096-64'(member*4+fault_phase*2);
      target_pc=VA0+start_offset;fault_pa=PA0+4096;
      body_at(PA0+start_offset,0);
      boot_code(fault_kind==1);warm_target();
      if(fault_kind==0)begin
        store_pte(ROOT0+8200,(((PA0+4096)>>12)<<10)|64'hc7);
        emit(32'h1200_0073);
      end
      emit(32'h0000_100f);literal(5,SENTINEL);
      finish_pc=target_pc+64'(member*4);finish_cause=fault_kind==0?64'd12:64'd1;
      expected_tval=finish_pc+64'(fault_phase*2);
      expected_x5=member==0?SENTINEL:64'h1234_5000;
      if(fault_kind==1)begin
        bridge_pc=cursor;emit(32'h0000_0073);
        cursor=HANDLER;
        literal(29,64'h0f0b0f);emit(csr('h3a0,29,1,0)); // Real PMP execute revoke.
        literal(29,64'h800);emit(csr('h300,29,1,0));
        literal(29,target_pc);emit(csr('h341,29,1,0));emit(32'h3020_0073);
      end else begin emit(ri(0,20,0,1,'h67));emit(32'h0010_0073);end
    endfunction
    function new(input int family_i,relation_i,context_i,permission_i,heat_i,member_i,phase_i,fault_i,input bit[31:0] seed);
      super.new(0,seed);
      memory=new();base=BOOT;cursor=BOOT;pool=BOOT+64'h7000;constants=0;instructions=0;
      family=family_i;relation=relation_i;context_kind=context_i;permission=permission_i;heat=heat_i;
      member=member_i;fault_phase=phase_i;fault_kind=fault_i;bridge_pc=0;fault_pa=0;
      init_table(ROOT0,family!=0);init_table(ROOT1,family!=0);
      if(family==0)context_case();else fault_case();
    endfunction
  endclass

  logic clk,rst_n,fusion_enable,opcache_enable;
  initial begin clk=0;forever #5 clk=~clk;end
  logic req_valid,req_ready,rsp_valid,rsp_ready;
  mem_req_t request,pending;mem_rsp_t response;
  retire_t retired[6];csr_state_t state_value;
  cpu08_pkg::backend_debug_t backend_debug;
  cpu13_fusion_pkg::fusion_debug_t fusion_debug;
  opcache_debug_t cache_debug;opcache_event_t cache_events[OPCACHE_EVENTS];
  logic[63:0] time_value,fused_operations;
  context_image program_data;rv64_memory physical;rv64_model model;
  retire_t baseline_trace[$];
  bit active,done,busy,mutation_seen,warm_hit,negative_applied;
  int delay_count,random_state,seed,mode_number,case_events,case_checks,total_checks,cells,latency;
  int code_reads,table_reads,stores,hot_cases,context_cells,fault_cells;
  string error_text;

  cpu15_hart #(.RESET_PC(BOOT),.OPCACHE_SETS(16),.OPCACHE_WAYS(4),.PREFETCH_ENABLE(0)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(fusion_enable),.opcache_enable_i(opcache_enable),.single_step_i(1'b0),
    .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(1'b1),.memory_policy_i(cpu11_pkg::MEM_STORE_SET),
    .snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),.rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),
    .reservation_clear_o(),.retire_o(retired),.retire_token_o(),.csr_state_o(state_value),.halted_o(),
    .debug_o(backend_debug),.allocation_o(),.live_o(),.issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),
    .memory_result_o(),.memory_result_ready_o(),.memory_issue_o(),.memory_token_o(),
    .memory_event_o(),.memory_completion_o(),.memory_replay_o(),.memory_translation_o(),.memory_debug_o(),
    .recover_valid_o(),.recover_pc_o(),.recover_token_o(),.recover_inclusive_o(),
    .predictor_debug_o(),.frontend_debug_o(),.front_event_o(),
    .fusion_issue_o(),.fusion_issue_ready_o(),.fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(fusion_debug),
    .opcache_debug_o(cache_debug),.opcache_events_o(cache_events),.fused_operations_o(fused_operations),
    .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());

  function automatic int random_delay();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return int'($unsigned(random_state)%32'(latency+1));
  endfunction
  always @(negedge clk)begin
    if(!rst_n||!active)begin req_ready=0;rsp_valid=0;end
    else begin
      req_ready=!busy&&random_delay()%3!=1;
      if(busy&&delay_count>0)delay_count--;
      rsp_valid=busy&&delay_count==0;
    end
  end
  always @(posedge clk)begin
    if(!rst_n)begin busy=0;response='0;pending='0;delay_count=0;time_value=0;end
    else if(active)begin
      time_value++;model.tick(time_value);
      for(int e=0;e<OPCACHE_EVENTS;e++)if(cache_events[e].valid&&cache_events[e].kind==OC_CONSUME&&cache_events[e].hit)
        if(!mutation_seen&&cache_events[e].pc[0]==program_data.target_pc)warm_hit=1;
      if(req_valid&&req_ready)begin
        assert(!busy&&request.kind inside {MEM_READ,MEM_WRITE})else $fatal(1,"CPU15_CONTEXT_BUS_OWNER");
        busy=1;pending=request;delay_count=random_delay();response='0;response.id=request.id;
        response.error=physical.fault(request.addr,1<<int'(request.size));
        response.rdata=physical.read(request.addr&~64'd7,8);
        if(request.instruction)code_reads++;
        else if(request.kind==MEM_WRITE)stores++;else table_reads++;
        case_checks++;
      end else if(rsp_valid&&rsp_ready)begin
        assert(busy&&response.id==pending.id)else $fatal(1,"CPU15_CONTEXT_UNOWNED_RESPONSE");
        if(pending.kind==MEM_WRITE&&!response.error)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        busy=0;case_checks++;
      end
      #1;
      for(int lane=0;lane<6;lane++)if(retired[lane].valid)begin
        retire_t observed;
        observed=retired[lane];
        if($test$plusargs("CONTEXT_STALE_NEGATIVE")&&!negative_applied&&mutation_seen&&
           program_data.family==0&&program_data.permission==0&&program_data.heat!=0&&
           opcache_enable&&warm_hit&&observed.pc==program_data.target_pc+4)begin
          // Corrupt only the independent observation after synchronized code
          // change; the DUT and the reference instruction stream stay intact.
          observed.rd_data=64'h1234_5678;negative_applied=1;
        end
        error_text=model.check(observed);
        if(error_text!="")$fatal(1,"CPU15_CONTEXT_DIFF family=%0d mode=%0d relation=%0d context=%0d permission=%0d heat=%0d member=%0d phase=%0d fault=%0d %s",
          program_data.family,mode_number,program_data.relation,program_data.context_kind,program_data.permission,program_data.heat,
          program_data.member,program_data.fault_phase,program_data.fault_kind,error_text);
        if(mode_number==0)baseline_trace.push_back(retired[lane]);
        else assert(case_events<baseline_trace.size()&&retired[lane]===baseline_trace[case_events])
          else $fatal(1,"CPU15_CONTEXT_MODE_TRACE mode=%0d event=%0d pc=%h",mode_number,case_events,retired[lane].pc);
        case_events++;case_checks++;
        if(retired[lane].pc==program_data.mutation_pc)begin
          mutation_seen=1;
          if(program_data.family!=0&&program_data.fault_kind==2)begin
            for(int k=0;k<4096;k++)begin
              physical.errors[program_data.fault_pa+64'(k)]=1;
              model.memory.errors[program_data.fault_pa+64'(k)]=1;
            end
          end
        end
        if(retired[lane].trap)begin
          if(retired[lane].pc==program_data.bridge_pc&&program_data.bridge_pc!=0)begin
            assert(retired[lane].cause==9&&retired[lane].privilege==PRIV_S)else $fatal(1,"CPU15_CONTEXT_BRIDGE_TRAP");
          end else begin
            assert(retired[lane].pc==program_data.finish_pc&&retired[lane].cause==program_data.finish_cause)
              else $fatal(1,"CPU15_CONTEXT_PRECISE_TRAP got_pc=%h expected_pc=%h got_cause=%0d expected_cause=%0d",retired[lane].pc,program_data.finish_pc,retired[lane].cause,program_data.finish_cause);
            if(program_data.finish_cause!=3)assert(retired[lane].tval==program_data.expected_tval&&retired[lane].length==0&&retired[lane].insn==0)
              else $fatal(1,"CPU15_CONTEXT_FETCH_BOUNDARY");
            done=1;
          end
        end
      end
    end
  end

  task automatic run_mode(input int family,relation,context_kind,permission,heat,member,phase,fault_kind,mode);
    int cycles;
    csr_state_t actual_state,expected_state;
    @(negedge clk);rst_n=0;active=0;done=0;mutation_seen=0;warm_hit=0;negative_applied=0;
    mode_number=mode;fusion_enable=1'(mode&1);opcache_enable=1'((mode>>1)&1);
    program_data=new(family,relation,context_kind,permission,heat,member,phase,fault_kind,32'(seed));
    physical=new();foreach(program_data.memory.bytes[a])physical.bytes[a]=program_data.memory.bytes[a];
    model=new(program_data.memory,null);model.reset(BOOT,0);
    case_events=0;case_checks=0;code_reads=0;table_reads=0;stores=0;
    random_state=seed^32'h45d9f3b;if(random_state==0)random_state=1;
    if(mode==0)baseline_trace.delete();
    repeat(4)@(negedge clk);rst_n=1;active=1;cycles=0;
    while(!done&&cycles<60000)begin @(negedge clk);cycles++;end
    assert(done&&mutation_seen&&case_events==baseline_trace.size())else $fatal(1,"CPU15_CONTEXT_TIMEOUT pc=%h occupancy=%0d mode=%0d",model.pc,backend_debug.occupancy,mode);
    assert(model.x[5]==program_data.expected_x5)else $fatal(1,"CPU15_CONTEXT_OLDER_ONLY_STATE got=%h expected=%h",model.x[5],program_data.expected_x5);
    actual_state=state_value;expected_state=model.state;actual_state.mcycle=0;expected_state.mcycle=0;
    assert(actual_state===expected_state)else $fatal(1,"CPU15_CONTEXT_CSR_STATE xor=%h",actual_state^expected_state);
    foreach(physical.bytes[a])assert(physical.get8(a)==model.memory.get8(a))else $fatal(1,"CPU15_CONTEXT_PHYSICAL_EFFECT address=%h",a);
    foreach(model.memory.bytes[a])assert(physical.get8(a)==model.memory.get8(a))else $fatal(1,"CPU15_CONTEXT_MISSING_EFFECT address=%h",a);
    if(!opcache_enable)assert(cache_debug.hit_operations==0)else $fatal(1,"CPU15_CONTEXT_DISABLED_HIT");
    if(!fusion_enable)assert(fused_operations==0)else $fatal(1,"CPU15_CONTEXT_DISABLED_FUSION");
    if(heat!=0&&opcache_enable)begin
      assert(warm_hit)else $fatal(1,"CPU15_CONTEXT_HOT_WITNESS family=%0d member=%0d phase=%0d target=%h hits=%0d",family,member,phase,program_data.target_pc,cache_debug.hit_operations);
      hot_cases++;
    end
    assert(code_reads!=0&&table_reads!=0&&model.translation_events!=0)else $fatal(1,"CPU15_CONTEXT_REAL_TRANSLATION");
    case_checks+=4;total_checks+=case_checks;cells++;
    if(family==0)begin
      $display("CPU13_MATRIX id=CPU13-V010 group=translated_identity cell=mapping=%0d,context=%0d,permission=%0d,cache=%0d,mode=%0d checks=%0d",relation,context_kind,permission,heat,mode,case_checks);context_cells++;
    end else begin
      $display("CPU13_MATRIX id=CPU13-V004 group=translated_fetch_fault cell=boundary=%0d,member=%0d,phase=%0d,cache=%0d,mode=%0d checks=%0d",fault_kind,member,phase,heat,mode,case_checks);fault_cells++;
    end
    $display("CPU15_CONTEXT_EXPERIMENT family=%0d mode=%0d cycles=%0d architectural=%0d decoded=%0d decoder_cycles=%0d hit_operations=%0d fused=%0d stores=%0d",family,mode,cycles,case_events,cache_debug.decoded_operations,cache_debug.decoder_active_cycles,cache_debug.hit_operations,fused_operations,stores);
    // The provider and core share one cold-reset domain. Enter reset
    // after the completed cell's checks and before withdrawing held responses.
    rst_n=0;active=0;
  endtask
  initial begin
    rst_n=0;active=0;done=0;busy=0;req_ready=0;rsp_valid=0;response='0;pending='0;time_value=0;
    fusion_enable=0;opcache_enable=0;seed=1;latency=5;cells=0;total_checks=0;hot_cases=0;context_cells=0;fault_cells=0;
    random_state=1;delay_count=0;mode_number=0;case_events=0;case_checks=0;code_reads=0;table_reads=0;stores=0;
    mutation_seen=0;warm_hit=0;negative_applied=0;
    void'($value$plusargs("SEED=%d",seed));
    for(int relation=0;relation<2;relation++)for(int context_kind=0;context_kind<4;context_kind++)
      for(int permission=0;permission<2;permission++)for(int heat=0;heat<2;heat++)for(int mode=0;mode<4;mode++)
        run_mode(0,relation,context_kind,permission,heat,0,0,0,mode);
    for(int fault_kind=0;fault_kind<3;fault_kind++)for(int member=0;member<2;member++)
      for(int phase=0;phase<2;phase++)for(int heat=0;heat<2;heat++)for(int mode=0;mode<4;mode++)
        run_mode(1,0,0,0,heat,member,phase,fault_kind,mode);
    assert(context_cells==128&&fault_cells==96&&cells==224&&hot_cases==56)else $fatal(1,"CPU15_CONTEXT_MATRIX_INVENTORY");
    $display("CPU15_CONTEXT_PASS cells=%0d context_cells=%0d fault_cells=%0d checks=%0d hot_cases=%0d seed=%0d",cells,context_cells,fault_cells,total_checks,hot_cases,seed);$finish;
  end
endmodule
