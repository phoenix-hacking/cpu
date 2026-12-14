`timescale 1ns/1ps
module cpu10_backlog3_core_tb #(parameter int STAGE=10);
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import backlog3_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic [63:0] hits,misses,writebacks,time_value;
  retire_t retired[2];
  cpu08_pkg::backend_debug_t backend_debug;
  csr_state_t csrs;
  recovery_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  longint unsigned total_cycles,total_ooo,total_recoveries,max_occupancy;
  string error_text;
  cpu08_pkg::allocation_t allocations[2];
  cpu08_pkg::issue_t issued[cpu08_pkg::FU_COUNT];
  cpu08_pkg::result_t results[cpu08_pkg::FU_COUNT];
  logic[cpu08_pkg::FU_COUNT-1:0] issue_ready,result_ready;
  logic commit_ready=1;
  int fp_invalid_results,young_stores,old_stores,mdus,checks=0,reset_cells=0,origin=3;
  bit mutate_flags,mutation_used=0;
  function automatic int dirty_count;
    int n;n=0;for(int i=0;i<64;i++)if(cache.lines_q[i].valid&&cache.lines_q[i].dirty)n++;
    return n;
  endfunction
  task automatic require(input bit okay,input string label);
    checks++;if(!okay)$fatal(1,"%s cpu=%0d profile=%0d delay=%0d",label,STAGE,program_data.profile,max_delay);
  endtask
  if(STAGE==10)begin: stage_10
    cpu10_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(commit_ready),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(allocations),.issue_o(issued),.issue_ready_o(issue_ready),.result_o(results),.result_ready_o(result_ready),
      .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  cpu05_l2 cache(.clk_i(clk),.rst_ni(rst_n),.req_valid_i(cvalid),.req_ready_o(cready),.req_i(creq),
    .rsp_valid_o(crvalid),.rsp_ready_i(crready),.rsp_o(crsp),.reservation_clear_i(clear_res),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(mvalid),.mem_req_ready_i(mready),.mem_req_o(mreq),
    .mem_rsp_valid_i(mrvalid),.mem_rsp_ready_o(mrready),.mem_rsp_i(mrsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  function automatic int random_delay();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return max_delay==0 ? 0 : int'($unsigned(random_state)%32'(max_delay+1));
  endfunction
  always @(posedge clk)begin
    if(!rst_n)begin
      memory_busy=0;core_busy=0;time_value=0;mrsp='0;delay_count=0;
    end else if(case_active)begin
      time_value++;
      model.tick(time_value);
      if(results[cpu08_pkg::FU_FP].valid&&result_ready[cpu08_pkg::FU_FP]&&results[cpu08_pkg::FU_FP].flags==16)fp_invalid_results++;
      if(issued[cpu08_pkg::FU_MDU].valid&&issue_ready[cpu08_pkg::FU_MDU])mdus++;
      for(int lane=0;lane<2;lane++)if(allocations[lane].valid&&allocations[lane].uop.pc==program_data.young_store_pc)young_stores++;
      if(cvalid&&cready&&creq.kind==MEM_WRITE&&creq.addr==program_data.data_base)old_stores++;
      if(program_data.profile<2&&cvalid&&cready&&creq.kind==MEM_WRITE)
        $fatal(1,"B3_CORE_YOUNG_STORE young store escaped recovery boundary");
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"External memory accepted duplicate request");
        pending=mreq;memory_busy=1;delay_count=random_delay();
        mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k] && mreq.wdata[k*8+:8]!=model.memory.get8((mreq.addr&~64'd7)+64'(k)))
            $fatal(1,"CPU08_SCHEDULE_WRITEBACK data is not independently retired memory");
        end else $fatal(1,"Atomic escaped L2 serialization");
        bus_checks++;
      end
      if(mrvalid&&mrready)begin
        if(!memory_busy)$fatal(1,"External memory response has no owner");
        if(!mrsp.error && pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
        memory_busy=0;
      end
      if(cvalid&&cready)begin
        if(core_busy)$fatal(1,"Duplicate core transaction");
        held_core=creq;core_busy=1;expected_word=model.memory.read(creq.addr&~64'd7,8);
        expected_sc=model.reservation_valid&&model.reservation_byte_address==creq.addr&&model.reservation_bytes==(1<<int'(creq.size));
      end
      if(crvalid&&crready)begin
        if(!core_busy||crsp.id!=held_core.id)$fatal(1,"Core response identity mismatch");
        if(crsp.error)$fatal(1,"Unexpected core bus error in positive fixture");
        if(held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)begin
          if(crsp.rdata!=expected_word)$fatal(1,"CPU08_SCHEDULE_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU08_SCHEDULE_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        core_busy=0;
      end
      #1;
      for(int lane=0;lane<2;lane++)if(retired[lane].valid)begin
        error_text=model.check(retired[lane]);
        if(error_text!="")$fatal(1,"CPU08_SCHEDULE_DIFF profile=%0d %s",program_data.profile,error_text);
        events++;
        if(retired[lane].rd_write&&retired[lane].rd==8)require(retired[lane].rd_data==8,"B3_CORE_OLDER_FLAGS");
        if(program_data.profile<2&&retired[lane].pc==program_data.young_fp_pc)
          $fatal(1,"B3_CORE_YOUNG_FP younger invalid operation retired");
        if(retired[lane].trap)begin
          if(retired[lane].pc!=program_data.finish_pc||retired[lane].cause!=program_data.finish_cause)
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,retired[lane].pc,retired[lane].cause);
          if(program_data.profile<2)require(retired[lane].privilege==2'(origin),"B3_CORE_ORIGIN");
          case_done=1;
        end
      end
      require(csrs.fcsr==model.state.fcsr&&csrs.privilege==model.state.privilege&&csrs.mcause==model.state.mcause&&csrs.mepc==model.state.mepc,"B3_CORE_CSR_MODEL");
    end
  end
  always @(negedge clk)begin
    if(!rst_n || !case_active)begin mready=0;mrvalid=0;end
    else begin
      mready=!memory_busy && random_delay()%3!=1;
      if(memory_busy&&delay_count>0)delay_count--;
      mrvalid=memory_busy&&delay_count==0;
    end
  end
  task automatic start_case(input int profile,input int variant);
    @(negedge clk);rst_n=0;case_active=0;case_done=0;commit_ready=1;
    fp_invalid_results=0;young_stores=0;old_stores=0;mdus=0;
    program_data=new(profile,32'(variant));physical=new();
    foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(3)@(negedge clk);
    require(backend_debug.occupancy==0&&dirty_count()==0&&!memory_busy&&!core_busy,"B3_CORE_RESET_DOMAIN");
    for(int i=0;i<64;i++)require(!cache.lines_q[i].valid&&!cache.lines_q[i].dirty,"B3_CORE_CACHE_RESET");
    rst_n=1;case_active=1;
  endtask
  task automatic finish_case;
    int cycles;cycles=0;
    while(!case_done&&cycles<100000)begin @(negedge clk);cycles++;end
    require(case_done,"B3_CORE_PROGRESS");case_active=0;tests++;
  endtask
  task automatic run_case(input int profile,input int variant);
    logic[7:0] observed_flags;
    origin=variant;start_case(profile,variant);finish_case();
    observed_flags=csrs.fcsr;
    if(mutate_flags&&!mutation_used)begin observed_flags^=8'h10;mutation_used=1;end
    require(observed_flags==8,"B3_CORE_PRECISE_FLAGS");
    require(fp_invalid_results>0&&young_stores>0,"B3_CORE_NONVACUITY");
    require(model.memory.read(program_data.data_base+8,8)==0&&physical.read(program_data.data_base+8,8)==0,"B3_CORE_MEMORY_UNCHANGED");
    require(model.x[13]==0&&model.x[14]==0&&model.x[15]==0,"B3_CORE_YOUNG_GPRS");
    $display("CPU%02d_BACKLOG3_CORE_CELL key=profile=%0d:delay=%0d:mode=%0d fp_invalid=%0d pending_stores=%0d checks=%0d events=%0d bus=%0d",STAGE,profile,max_delay,variant,fp_invalid_results,young_stores,checks,events,bus_checks);
  endtask
  task automatic reset_case(input int phase,input int duration);
    int cycles,dirty,occupancy;
    bit reached;
    start_case(2,1);cycles=0;reached=0;
    while(!reached&&cycles<100000)begin
      @(negedge clk);cycles++;
      if(old_stores>0&&dirty_count()>0&&backend_debug.occupancy>0)begin
        if(phase==0&&mdus>0)reached=1;
        if(phase==1&&fp_invalid_results>0)reached=1;
        if(phase==2&&memory_busy)reached=1;
      end
    end
    require(reached&&!case_done,"B3_CORE_RESET_REACHABLE");dirty=dirty_count();occupancy=int'(backend_debug.occupancy);
    rst_n=0;case_active=0;repeat(duration)@(negedge clk);
    require(dirty_count()==0&&backend_debug.occupancy==0&&!memory_busy&&!core_busy,"B3_CORE_RESET_OWNERSHIP");
    for(int i=0;i<64;i++)require(!cache.lines_q[i].valid&&!cache.lines_q[i].dirty,"B3_CORE_RESET_DIRTY_LINES");
    for(int p=0;p<cpu08_pkg::FU_COUNT;p++)require(!results[p].valid,"B3_CORE_RESET_RESULTS");
    // New memory contents and reference state embody the declared joint cold
    // reset policy. No pre-reset dirty write or response may reach this epoch.
    start_case(3,1);finish_case();
    require(model.x[1]==7&&model.x[2]==64'h123456789abcdef0&&csrs.fcsr==0,"B3_CORE_RESET_RESTART");
    reset_cells++;
    $display("CPU%02d_BACKLOG3_RESET_CORE_CELL key=phase=%0d:delay=%0d:duration=%0d dirty=%0d occupancy=%0d checks=%0d events=%0d bus=%0d",STAGE,phase,max_delay,duration,dirty,occupancy,checks,events,bus_checks);
  endtask
  initial begin
    golden_fp_t known;
    rst_n=0;seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    random_state=1;golden=new();
    // Independently fixed IEEE special-value witnesses; no DUT FP helper is used.
    known='0;known.value=64'h7ff0000000000000;known.flags=8;
    golden.cases_by_key[golden.key(rr(13,2,1,0,3,'h53),64'h3ff0000000000000,0,0,0,0)]=known;
    known.value=64'h7ff8000000000000;known.flags=16;
    golden.cases_by_key[golden.key(rr(13,2,2,0,4,'h53),0,0,0,0,0)]=known;
    mutate_flags=$test$plusargs("MUTATE_FLAGS");
    for(int delay_bin=0;delay_bin<2;delay_bin++)begin
      max_delay=delay_bin==0?0:7;
      for(int profile=0;profile<2;profile++)for(int mode_index=0;mode_index<3;mode_index++)run_case(profile,mode_index==2?3:mode_index);
      for(int phase=0;phase<3;phase++)for(int duration_bin=0;duration_bin<2;duration_bin++)reset_case(phase,duration_bin==0?1:3);
    end
    require(!mutate_flags,"B3_CORE_NEGATIVE");
    $display("CPU%02d_BACKLOG3_CORE_PASS cells=12 resets=%0d tests=%0d checks=%0d events=%0d bus=%0d",STAGE,reset_cells,tests,checks,events,bus_checks);$finish;
  end
endmodule
