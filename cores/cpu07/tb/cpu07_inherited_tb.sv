`timescale 1ns/1ps
module cpu07_inherited_tb;
  localparam int STAGE=7;
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic [63:0] hits,misses,writebacks,time_value;
  retire_t retired[2];
  cpu07_pkg::core_debug_t backend_debug;
  csr_state_t csrs;
  program_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  int unsigned profiles[8],fp_events,compressed_events,atomic_events,trap_events;
  int unsigned final_register_checks,final_cache_bytes;
  bit [4:0] rounding_mask;
  bit [5:0] fault_mask;
  bit [22:0] case_mask;
  bit mutate_final_cache,mutation_used;
  string error_text;
  bit dual_cfg=1,predict_cfg=1,gshare_cfg=1;
  cpu07_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
    .dual_issue_enable_i(dual_cfg),.prediction_enable_i(predict_cfg),.gshare_i(gshare_cfg),
    .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
    .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
    .debug_o(backend_debug));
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
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"External memory accepted duplicate request");
        pending=mreq;memory_busy=1;delay_count=random_delay();
        mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k] && mreq.wdata[k*8+:8]!=model.memory.get8((mreq.addr&~64'd7)+64'(k)))
            $fatal(1,"CPU07_INHERITED_WRITEBACK data is not independently retired memory");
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
          if(crsp.rdata!=expected_word)$fatal(1,"CPU07_INHERITED_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU07_INHERITED_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        core_busy=0;
      end
      #1;
      for(int lane=0;lane<2;lane++)if(retired[lane].valid)begin
        error_text=model.check(retired[lane]);
        if(error_text!="")$fatal(1,"CPU07_INHERITED_DIFF profile=%0d %s",program_data.profile,error_text);
        events++;
        if(retired[lane].fp_write)fp_events++;
        if(retired[lane].length==2)compressed_events++;
        if(retired[lane].insn[6:0]==7'h2f)atomic_events++;
        if(retired[lane].trap)begin
          if(retired[lane].pc!=program_data.finish_pc||retired[lane].cause!=program_data.finish_cause)
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,retired[lane].pc,retired[lane].cause);
          case_done=1;
          trap_events++;
        end
      end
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
  task automatic run_case(input int profile,variant);
    int cycles;
    csr_state_t observed_state,expected_state;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;
    program_data=new(profile,32'(variant));physical=new();
    foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);
    rst_n=1;case_active=1;cycles=0;
    while(!case_done && cycles<100000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU07_INHERITED timeout profile=%0d pc=%h",profile,model.pc);
    // Retirement comparison alone can miss an unreported write to a register
    // that is never read again. Compare the actual architectural arrays before
    // reset, including FP state from the independent golden-vector interpreter.
    for(int r=0;r<32;r++)begin
      if(dut.engine.x[r]!=model.x[r]||dut.engine.f[r]!=model.f[r])
        $fatal(1,"CPU07_INHERITED_FINAL_REGISTER profile=%0d register=%0d",profile,r);
      final_register_checks+=2;
    end
    observed_state=csrs;expected_state=model.state;
    // mcycle measures implementation time, not architectural work. All other
    // exposed CSRs, including minstret, must match the independent model.
    observed_state.mcycle=0;expected_state.mcycle=0;
    if(observed_state!=expected_state)$fatal(1,"CPU07_INHERITED_FINAL_CSR profile=%0d",profile);
    // End-of-program dirty bytes may never reach backing RAM before the next
    // cold reset. Check every resident byte directly against independently
    // retired memory so a last-store payload corruption cannot disappear.
    foreach(cache.lines_q[line])if(cache.lines_q[line].valid)
      for(int b=0;b<16;b++)begin
        byte unsigned observed_byte;
        observed_byte=cache.lines_q[line].data[b*8+:8];
        if(mutate_final_cache&&!mutation_used&&cache.lines_q[line].dirty)begin
          observed_byte^=8'h01;mutation_used=1;
        end
        if(observed_byte!=model.memory.get8(cache.lines_q[line].base+64'(b)))
          $fatal(1,"CPU07_INHERITED_FINAL_CACHE profile=%0d line=%0d byte=%0d",profile,line,b);
        final_cache_bytes++;
      end
    if(case_mask[tests])$fatal(1,"CPU07_INHERITED_DUPLICATE_CASE");
    case_mask[tests]=1;profiles[profile]++;
    if(profile==4)rounding_mask[variant%5]=1;
    if(profile==7)fault_mask[variant%6]=1;
    case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;
    seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    void'($value$plusargs("DUAL=%d",dual_cfg));void'($value$plusargs("PREDICT=%d",predict_cfg));
    void'($value$plusargs("GSHARE=%d",gshare_cfg));
    mutate_final_cache=$test$plusargs("MUTATE_FINAL_CACHE");mutation_used=0;
    random_state=seed==0 ? 1 : seed;golden=new();
    for(int profile=0;profile<8;profile++)for(int n=0;n<(profile==7 ? 6 : (profile==4 ? 5 : 2));n++)run_case(profile,seed+n);
    foreach(profiles[p])if(profiles[p]!=32'(p==7?6:(p==4?5:2)))$fatal(1,"CPU07_INHERITED_PROFILE_COUNT profile=%0d",p);
    if(tests!=23||case_mask!=23'h7fffff||rounding_mask!=5'h1f||fault_mask!=6'h3f||trap_events!=23||
       fp_events<100||compressed_events==0||atomic_events==0||final_register_checks!=1472||final_cache_bytes==0)
      $fatal(1,"CPU07_INHERITED_NONVACUOUS");
    if(mutate_final_cache)$fatal(1,"CPU07_INHERITED_MUTATION_MISSED");
    $display("CPU07_INHERITED_PASS stage=%0d tests=%0d events=%0d bus_checks=%0d seed=%0d max_delay=%0d dual=%0d prediction=%0d gshare=%0d case_mask=%0d rounding_mask=%0d fault_mask=%0d fp_events=%0d compressed_events=%0d atomic_events=%0d trap_events=%0d final_register_checks=%0d final_cache_bytes=%0d",STAGE,tests,events,bus_checks,seed,max_delay,dual_cfg,predict_cfg,gshare_cfg,case_mask,rounding_mask,fault_mask,fp_events,compressed_events,atomic_events,trap_events,final_register_checks,final_cache_bytes);
    $finish;
  end
endmodule
