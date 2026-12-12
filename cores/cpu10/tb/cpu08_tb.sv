`timescale 1ns/1ps
module cpu08_tb #(parameter int STAGE=8);
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu08_program_pkg::*;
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
  scheduling_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  longint unsigned total_cycles,total_ooo,total_recoveries,max_occupancy;
  string error_text;
  if(STAGE==8)begin: stage_8
    cpu08_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(1'b1),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(),.issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),
      .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  else if(STAGE==9)begin: stage_9
    cpu09_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(1'b1),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(),.issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),
      .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  else if(STAGE==10)begin: stage_10
    cpu10_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(time_value),
      .prediction_enable_i(1'b1),.gshare_i(1'b1),.commit_ready_i(1'b1),
      .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
      .reservation_clear_o(clear_res),.retire0_o(retired[0]),.retire1_o(retired[1]),.csr_state_o(csrs),.halted_o(halted),
      .debug_o(backend_debug),.allocation_o(),.issue_o(),.issue_ready_o(),.result_o(),.result_ready_o(),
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
        if(retired[lane].trap)begin
          if(retired[lane].pc!=program_data.finish_pc||retired[lane].cause!=program_data.finish_cause)
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,retired[lane].pc,retired[lane].cause);
          case_done=1;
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
    @(negedge clk);rst_n=0;case_active=0;case_done=0;
    program_data=new(profile,32'(variant));physical=new();
    foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);
    rst_n=1;case_active=1;cycles=0;
    while(!case_done && cycles<100000)begin @(negedge clk);cycles++;end
    if(!case_done)$fatal(1,"CPU08_SCHEDULE timeout profile=%0d pc=%h",profile,model.pc);
    total_cycles+=backend_debug.cycles;total_ooo+=backend_debug.out_of_order_completions;
    total_recoveries+=backend_debug.recoveries;
    if(64'(backend_debug.max_occupancy)>max_occupancy)max_occupancy=64'(backend_debug.max_occupancy);
    case_active=0;tests++;
  endtask
  initial begin
    rst_n=0;
    seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    random_state=seed==0 ? 1 : seed;golden=new();
    total_cycles=0;total_ooo=0;total_recoveries=0;max_occupancy=0;
    for(int profile=8;profile<15;profile++)for(int n=0;n<2;n++)run_case(profile,seed+n);
    if(total_ooo==0||total_recoveries==0||max_occupancy<4)$fatal(1,"Vacuous scheduling campaign");
    $display("CPU08_SCHEDULE_PASS stage=%0d tests=%0d events=%0d bus_checks=%0d seed=%0d max_delay=%0d cycles=%0d out_of_order=%0d recoveries=%0d max_occupancy=%0d",STAGE,tests,events,bus_checks,seed,max_delay,total_cycles,total_ooo,total_recoveries,max_occupancy);
    $finish;
  end
endmodule
