`timescale 1ns/1ps
// Wave-one integration smoke: one actual CPU14, independent instruction/byte
// memory reference, and explicit external backpressure. This does not replace
// the inherited privilege, floating-point, coherence, UVM or full-stage suites.
module cpu14_tb #(
  parameter int WIDTH=6, ENTRIES=16
);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  localparam logic[63:0] BASE=64'h80000000, DATA=BASE+64'h4000;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic req_valid,req_ready,rsp_valid,rsp_ready,commit_ready;
  mem_req_t request,pending;
  mem_rsp_t response;
  retire_t retired[WIDTH],baseline_trace[$];
  logic[63:0] retired_token[WIDTH];
  cpu08_pkg::allocation_t allocated[WIDTH];
  cpu08_pkg::backend_debug_t backend;
  cpu12_pkg::frontend_debug_t frontend_metrics;
  csr_state_t csrs;
  logic fusion_enable,opcache_enable,fusion_ready;
  cpu13_fusion_pkg::fusion_request_t fusion_request;
  cpu13_decode_pkg::opcache_debug_t opcache;
  logic[63:0] time_value;
  rv64_memory image,physical;
  rv64_model model;
  logic[63:0] cursor,finish_pc;
  bit active,done,memory_busy,recording,mutate_arch,mutation_fired,initial_pressure_released;
  int seed=1,mutation_arg=0,delay_count,case_mode,case_stall,trace_index;
  int tests,comparisons,csr_checks,modes,stalls,pressure_cases;
  int case_peak_dispatch,case_peak_retire;
  longint unsigned total_events,bus_checks,store_checks,total_fused,total_hits;
  longint unsigned wide_dispatch,wide_retire,held_cycles,load_events,branch_events;
  longint unsigned cycles,case_fused,case_wide_dispatch,case_wide_retire;

  cpu14_core #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(48),.FP_REGS(48)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .fusion_enable_i(fusion_enable),.opcache_enable_i(opcache_enable),.single_step_i(1'b0),
    .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(commit_ready),
    .memory_policy_i(cpu11_pkg::MEM_STORE_SET),.snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),
    .retire_o(retired),.retire_token_o(retired_token),.csr_state_o(csrs),.halted_o(),
    .reservation_clear_o(),.debug_o(backend),.allocation_o(allocated),.live_o(),
    .issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),
    .memory_result_o(),.memory_result_ready_o(),.memory_issue_o(),.memory_token_o(),
    .memory_event_o(),.memory_completion_o(),.memory_replay_o(),.memory_translation_o(),.memory_debug_o(),
    .recover_valid_o(),.recover_pc_o(),.recover_token_o(),.recover_inclusive_o(),
    .predictor_debug_o(),.frontend_debug_o(frontend_metrics),.front_event_o(),
    .fusion_issue_o(fusion_request),.fusion_issue_ready_o(fusion_ready),
    .fusion_result_o(),.fusion_result_ready_o(),.fusion_debug_o(),
    .opcache_debug_o(opcache),.opcache_events_o(),.fused_operations_o(),
    .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());

  task automatic require(input bit condition,input string id,input string detail);
    if(!condition)$fatal(1,"%s mode=%0d stall=%0d cycle=%0d %s",id,case_mode,case_stall,cycles,detail);
  endtask
  task automatic emit(input bit[31:0] instruction);
    image.write(cursor,{32'b0,instruction},4);cursor+=4;
  endtask
  function automatic bit[31:0] store64(input int offset,source,base_register);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base_register)<<15)|
           (32'd3<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] load64(input int offset,base_register,destination);
    return ((32'(offset)&4095)<<20)|(32'(base_register)<<15)|(32'd3<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  task automatic make_program();
    logic[63:0] loop_pc,cache_loop_pc;
    image=new();cursor=BASE;
    image.write(DATA,64'hfedcba9876543210,8);
    image.write(DATA+8,64'h1122334455667788,8);
    emit(32'h00004e17);                         // AUIPC x28,4: data address.
    emit(ref_i(seed&1023,0,0,1));emit(ref_i(7,0,0,2));
    emit(ref_i(12,0,0,20));emit(ref_i(0,0,0,21));emit(ref_i(0,0,0,22));
    for(int n=0;n<12;n++)emit(ref_i(n+1,0,0,8+n));
    // Six consecutive aliases include RAW, WAW and an ignored x0 destination.
    emit(ref_i(1,1,0,1));emit(ref_r(0,2,1,0,3));emit(ref_i(-3,3,0,1));
    emit(ref_r(0,3,1,4,4));emit(ref_r(0,1,4,0,5));emit(ref_i(99,5,0,0));
    require(cursor[2:0]==0,"CPU14_PROGRAM_ALIGNMENT","fusion pair starts in one authorized fetch word");
    loop_pc=cursor;
    emit(32'h812342b7);emit(ref_i(-17,5,0,5)); // LUI/ADDI, including sign extension.
    emit(ref_r(0,1,5,0,6));emit(store64(0,6,28));emit(load64(0,28,7));
    emit(ref_r(0,7,21,0,21));emit(ref_i(1,21,0,8));emit(ref_r(0,6,8,4,9));
    emit(ref_i(3,9,0,10));emit(ref_r(0,7,10,0,11));emit(ref_i(1,22,0,22));
    emit(ref_i(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
    // The default four-set, two-way decoded cache can conflict on the longer
    // aligned loop. This separate two-instruction loop fits one starting-PC
    // entry without changing cache geometry or relaxing the enabled-hit gate.
    // Its two following slots are also legal for whole-group admission.
    emit(ref_i(12,0,0,23));cache_loop_pc=cursor;
    require(cursor[2:0]==0,"CPU14_PROGRAM_ALIGNMENT","cache hot loop occupies one fetch word");
    emit(ref_i(-1,23,0,23));emit(ref_branch(int'(cache_loop_pc-cursor),23,1));
    emit(ref_branch(8,0,0));emit(store64(8,1,28)); // Taken branch must suppress this store.
    emit(load64(0,28,12));emit(load64(8,28,13));emit(ref_i(-1,13,0,14));
    finish_pc=cursor;emit(32'h00100073);
  endtask

  // An accepted physical store must be the next independent architectural
  // instruction, with exactly the independently decoded address/data/mask.
  task automatic authorize_store(input mem_req_t observed);
    rv64_model preview;
    retire_t expected;
    preview=new model;preview.memory=new();
    foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
    expected=preview.step('0);
    require(!expected.trap&&expected.mem_valid&&expected.mem_write,
            "CPU14_STORE_AUTHORIZATION","physical store is not the architectural head");
    require(expected.mem_addr==observed.addr&&expected.mem_mask==observed.wstrb&&observed.size==3,
            "CPU14_STORE_AUTHORIZATION","address, size or byte mask differs");
    for(int k=0;k<8;k++)if(observed.wstrb[k])
      require(expected.mem_wdata[k*8+:8]==observed.wdata[k*8+:8],
              "CPU14_STORE_AUTHORIZATION","store data differs from independent instruction");
    store_checks++;
  endtask

  always @(posedge clk)begin
    if(!rst_n)begin memory_busy=0;response='0;delay_count=0;time_value=0;end
    else if(active)begin
      bit permitted_commit;
      int accepted_count,retired_count;
      permitted_commit=commit_ready;accepted_count=0;retired_count=0;
      cycles++;time_value++;model.tick(time_value);
      if(!commit_ready)held_cycles++;
      for(int lane=0;lane<WIDTH;lane++)if(allocated[lane].valid)begin
        if(lane>0)require(allocated[lane-1].valid,"CPU14_CORE_ALLOCATION_PREFIX","gap in allocation prefix");
        accepted_count++;
      end
      if(accepted_count>case_peak_dispatch)case_peak_dispatch=accepted_count;
      if(accepted_count==WIDTH)begin wide_dispatch++;case_wide_dispatch++;end
      if(fusion_request.valid&&fusion_ready)case_fused++;
      if(req_valid&&req_ready)begin
        require(!memory_busy,"CPU14_BUS_OWNER","accepted request replaced an outstanding request");
        require(request.kind inside {MEM_READ,MEM_WRITE},"CPU14_BUS_KIND","smoke uses only ordinary reads and writes");
        pending=request;memory_busy=1;delay_count=int'((cycles+64'(seed))%4);
        response='0;response.id=request.id;
        require(!physical.fault(request.addr,8),"CPU14_BUS_ADDRESS","unexpected physical address");
        if(request.kind==MEM_READ)response.rdata=physical.read(request.addr&~64'd7,8);
        else authorize_store(request);
        bus_checks++;
      end
      if(rsp_valid&&rsp_ready)begin
        require(memory_busy&&response.id==pending.id,"CPU14_BUS_OWNER","response lost its request identity");
        if(pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      #1;
      for(int lane=0;lane<WIDTH;lane++)if(retired[lane].valid)begin
        retire_t observed;
        string error_text;
        require(permitted_commit,"CPU14_CORE_COMMIT_GATE","retirement occurred during backpressure");
        if(lane>0)require(retired[lane-1].valid,"CPU14_CORE_RETIRE_PREFIX","gap in architectural retirement prefix");
        observed=retired[lane];
        if(mutate_arch&&!mutation_fired&&observed.rd_write&&!observed.trap)begin
          observed.rd_data^=64'b1;mutation_fired=1;
          $display("CPU14_ARCH_MUTATION_APPLIED pc=%h rd=%0d",observed.pc,observed.rd);
        end
        error_text=model.check(observed);
        if(error_text!="")$fatal(1,"CPU14_ARCH_MISMATCH mode=%0d stall=%0d %s",case_mode,case_stall,error_text);
        if(recording)baseline_trace.push_back(retired[lane]);
        else begin
          require(trace_index<baseline_trace.size(),"CPU14_CORE_TRACE_LENGTH","extra architectural retirement");
          require(retired[lane]===baseline_trace[trace_index],"CPU14_CORE_MODE_TRACE","feature modes changed architectural trace");
        end
        trace_index++;total_events++;retired_count++;
        if(retired[lane].insn[6:0]==7'h03)load_events++;
        if(retired[lane].insn[6:0]==7'h63)branch_events++;
        if(retired[lane].trap)begin
          require(retired[lane].pc==finish_pc&&retired[lane].cause==3,
                  "CPU14_CORE_TRAP","unexpected fault or termination point");
          done=1;
        end
      end
      if(retired_count>case_peak_retire)case_peak_retire=retired_count;
      if(retired_count==WIDTH)begin wide_retire++;case_wide_retire++;end
    end
  end
  always @(negedge clk)begin
    if(!rst_n||!active)begin req_ready=0;rsp_valid=0;commit_ready=0;end
    else begin
      req_ready=!memory_busy&&(cycles+64'(seed))%5!=1;
      if(memory_busy&&delay_count>0)delay_count--;
      rsp_valid=memory_busy&&delay_count==0;
      // Before any branch/recovery, decoded minus dispatched counts the FIFO
      // backlog exactly. Require a full ROB and a complete WIDTH-sized offer
      // before the first release, using only public observational counters.
      // The fixed minimum hold is followed by state-qualified release, so bus
      // timing cannot accidentally turn this into a narrow-dispatch campaign.
      if(case_stall!=0&&!initial_pressure_released)begin
        if(cycles>=256&&cycles%64<8&&backend.occupancy==16'(ENTRIES)&&
            frontend_metrics.decoded>=frontend_metrics.dispatched+64'(WIDTH))begin
          initial_pressure_released=1;pressure_cases++;
          $display("CPU14_CORE_INITIAL_PRESSURE width=%0d mode=%0d cycle=%0d rob=%0d queued=%0d seed=%0d",
                   WIDTH,case_mode,cycles,backend.occupancy,frontend_metrics.decoded-frontend_metrics.dispatched,seed);
        end
        require(initial_pressure_released||cycles<2048,"CPU14_CORE_INITIAL_PRESSURE_TIMEOUT",
                $sformatf("rob=%0d decoded=%0d dispatched=%0d",backend.occupancy,frontend_metrics.decoded,frontend_metrics.dispatched));
      end
      // Only the external commitment handshake is delayed; no DUT state or
      // output is forced. Subsequent holds retain the same 8-of-64 cadence.
      commit_ready=case_stall==0||(initial_pressure_released&&cycles%64<8);
    end
  end

  task automatic run_case(input int mode,stall_mode);
    csr_state_t expected_state,observed_state;
    @(negedge clk);rst_n=0;active=0;done=0;
    case_mode=mode;case_stall=stall_mode;fusion_enable=1'(mode&1);opcache_enable=1'((mode>>1)&1);
    recording=mode==0&&stall_mode==0;trace_index=0;cycles=0;case_fused=0;
    case_wide_dispatch=0;case_wide_retire=0;case_peak_dispatch=0;case_peak_retire=0;initial_pressure_released=0;
    make_program();physical=new();
    foreach(image.bytes[a])physical.bytes[a]=image.bytes[a];
    model=new(image,null);model.reset(BASE,0);
    repeat(4)@(negedge clk);rst_n=1;active=1;
    while(!done&&cycles<50000)@(negedge clk);
    require(done,"CPU14_CORE_TIMEOUT","bounded smoke did not retire its terminal trap");
    require(trace_index==210,"CPU14_CORE_TRACE_LENGTH","complete fixed architectural program");
    require(model.x[0]==0&&model.x[20]==0&&model.x[22]==12&&model.x[23]==0&&model.x[28]==DATA,
            "CPU14_CORE_FINAL_REGISTERS","loop, zero or data-pointer state differs");
    require(model.x[13]==64'h1122334455667788&&model.x[14]==64'h1122334455667787,
            "CPU14_CORE_SKIPPED_STORE","taken branch allowed a younger store to change memory");
    for(int k=0;k<16;k++)require(physical.get8(DATA+64'(k))==model.memory.get8(DATA+64'(k)),
            "CPU14_CORE_FINAL_MEMORY","external data bytes differ from independent architectural memory");
    expected_state=model.state;observed_state=csrs;expected_state.mcycle=0;observed_state.mcycle=0;
    require(observed_state===expected_state,"CPU14_CORE_CSR_STATE","retirement/trap CSR state differs");csr_checks++;
    if(recording)require(baseline_trace.size()==210,"CPU14_CORE_TRACE_LENGTH","baseline trace is incomplete");
    else begin require(trace_index==baseline_trace.size(),"CPU14_CORE_TRACE_LENGTH","mode trace is incomplete");comparisons++;end
    if(fusion_enable)require(case_fused>0,"CPU14_CORE_FUSION_EMPTY","enabled case executed no fused pair");
    else require(case_fused==0,"CPU14_CORE_DISABLED_FUSION","disabled case executed a fused pair");
    if(opcache_enable)require(opcache.hit_operations>0,"CPU14_CORE_OPCACHE_EMPTY","enabled loop had no decoded-cache hit");
    else require(opcache.hit_operations==0,"CPU14_CORE_DISABLED_OPCACHE","disabled cache supplied operations");
    if(stall_mode!=0)require(initial_pressure_released&&case_wide_dispatch>0&&case_wide_retire>0,
            "CPU14_CORE_WIDTH_EMPTY",$sformatf("dispatch=%0d retire=%0d peak_dispatch=%0d peak_retire=%0d rob_max=%0d full_stalls=%0d",
                case_wide_dispatch,case_wide_retire,case_peak_dispatch,case_peak_retire,backend.max_occupancy,backend.queue_full_stalls));
    total_fused+=case_fused;total_hits+=opcache.hit_operations;
    modes|=1<<mode;stalls|=1<<stall_mode;tests++;
    $display("CPU14_CORE_CASE width=%0d mode=%0d stall=%0d events=%0d cycles=%0d wide_dispatch=%0d wide_retire=%0d fused=%0d hits=%0d seed=%0d",WIDTH,mode,stall_mode,trace_index,cycles,case_wide_dispatch,case_wide_retire,case_fused,opcache.hit_operations,seed);
    active=0;
  endtask
  initial begin
    req_ready=0;rsp_valid=0;commit_ready=0;active=0;done=0;memory_busy=0;time_value=0;
    fusion_enable=0;opcache_enable=0;recording=0;mutation_fired=0;case_mode=0;case_stall=0;cycles=0;
    initial_pressure_released=0;pressure_cases=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MUTATE_ARCH=%d",mutation_arg));
    require(seed>0&&(mutation_arg==0||mutation_arg==1),"CPU14_CORE_CONFIGURATION","positive seed and Boolean mutation option required");
    mutate_arch=mutation_arg!=0;
    for(int stall_mode=0;stall_mode<2;stall_mode++)for(int mode=0;mode<4;mode++)run_case(mode,stall_mode);
    require(!mutate_arch,"CPU14_ARCH_MUTATION_NOT_REACHED","requested mutation was not rejected");
    require(tests==8&&total_events==1680&&modes==15&&stalls==3&&csr_checks==8&&comparisons==7,
            "CPU14_CORE_INVENTORY","complete modes, timing profiles and architectural traces required");
    require(store_checks==96&&load_events==112&&branch_events==200&&pressure_cases==4&&wide_dispatch>0&&wide_retire>0&&
            held_cycles>0&&total_fused>0&&total_hits>0,"CPU14_CORE_NONVACUOUS","memory, branch, width and feature observations");
    $display("CPU14_CORE_PASS width=%0d tests=%0d events=%0d modes=%0d stalls=%0d csr_checks=%0d comparisons=%0d stores=%0d loads=%0d branches=%0d pressure_cases=%0d bus_checks=%0d wide_dispatch=%0d wide_retire=%0d held=%0d fused=%0d hits=%0d seed=%0d",WIDTH,tests,total_events,modes,stalls,csr_checks,comparisons,store_checks,load_events,branch_events,pressure_cases,bus_checks,wide_dispatch,wide_retire,held_cycles,total_fused,total_hits,seed);
    $finish;
  end
endmodule
