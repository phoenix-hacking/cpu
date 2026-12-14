`timescale 1ns/1ps
module cpu05_backlog5_core_tb;
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  logic[11:0] irq_lines;
  int family, fs_case, operation_case, target_seen, irq_seen, irq_source;
  bit irq_case, expect_irq, expected_target_trap;
  bit corrupt_fp, corrupt_privilege;
  logic[63:0] target_pc;
  logic[31:0] flag_insn;
  logic[63:0] flag_a,flag_b,flag_c,flag_x;
  logic[2:0] flag_rm;
  retire_t observation;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic [63:0] hits,misses,writebacks,time_value;
  retire_t retired;
  csr_state_t csrs;
  program_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  string error_text;
  bit allow_mid_trap=0;bit[63:0] intermediate_pc;int intermediate_cause;
  cpu05_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(irq_lines),.time_i(time_value),
    .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
    .reservation_clear_o(clear_res),.retire_o(retired),.csr_state_o(csrs),.halted_o(halted));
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
      model.tick(time_value); model.irqs=irq_lines;
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"External memory accepted duplicate request");
        pending=mreq;memory_busy=1;delay_count=random_delay();
        mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(mreq.wstrb[k] && mreq.wdata[k*8+:8]!=model.memory.get8((mreq.addr&~64'd7)+64'(k)))
            $fatal(1,"CPU05_WRITEBACK data is not independently retired memory");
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
          if(crsp.rdata!=expected_word)$fatal(1,"CPU05_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU05_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        core_busy=0;
      end
      #1;
      if(retired.valid)begin
        observation=retired;
        if(corrupt_fp && retired.pc==target_pc) observation.fflags^=1;
        if(corrupt_privilege && family==1 && retired.pc==target_pc)
          observation.privilege=retired.privilege^2'b01;
        error_text=model.check(observation);
        if(error_text!="")$fatal(1,"CPU05_B5_CORE_MODEL %s",error_text);
        // The architecture permits conservative FS dirtiness. This engine
        // explicitly marks successful FP stores dirty, too. Apply that declared
        // policy from the independently decoded retired opcode, never DUT state.
        if(!observation.trap && observation.insn[6:0]==7'h27)begin
          model.state.mstatus[14:13]=3;model.state.mstatus[63]=1;
        end
        if(csrs.privilege!=model.state.privilege ||
           (csrs.mstatus&64'h80000000007e79aa)!=(model.state.mstatus&64'h80000000007e79aa) ||
           csrs.fcsr!=model.state.fcsr || csrs.mepc!=model.state.mepc ||
           csrs.sepc!=model.state.sepc || csrs.mcause!=model.state.mcause || csrs.scause!=model.state.scause)
          $fatal(1,"CPU05_B5_CSR_STATE family=%0d pc=%h FS=%0d/%0d fcsr=%h/%h mode=%0d/%0d status=%h/%h",family,retired.pc,
            csrs.mstatus[14:13],model.state.mstatus[14:13],csrs.fcsr,model.state.fcsr,
            csrs.privilege,model.state.privilege,csrs.mstatus,model.state.mstatus);
        events++;
        if(retired.pc==target_pc && !retired.interrupt_taken)begin
          target_seen++;
          if(retired.trap!=expected_target_trap)$fatal(1,"CPU05_B5_TARGET_LEGALITY");
          if(irq_case)irq_lines=12'(1<<irq_source);
        end
        if(retired.interrupt_taken)begin
          if(!irq_case||!expect_irq||retired.pc!=program_data.finish_pc)$fatal(1,"CPU05_B5_INTERRUPT_BOUNDARY");
          irq_seen++;irq_lines=0;model.irqs=0;
        end
        if(retired.trap && !retired.interrupt_taken && retired.pc==program_data.finish_pc)begin
          if(retired.cause!=3)$fatal(1,"CPU05_B5_FINAL_TRAP");case_done=1;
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
  task automatic prepare;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;irq_lines=0;
    target_seen=0;irq_seen=0;irq_case=0;expect_irq=0;expected_target_trap=0;
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.emit(32'h00007f17);
  endtask
  task automatic execute_program;
    int cycles;
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<50000)begin @(negedge clk);cycles++;end
    if(!case_done||target_seen!=1||irq_seen!=int'(expect_irq))
      $fatal(1,"CPU05_B5_CORE_COMPLETION family=%0d target=%0d interrupts=%0d/%0d",family,target_seen,irq_seen,expect_irq);
    case_active=0;tests++;
  endtask
  task automatic csr_literal(input int number,input logic[63:0] value);
    program_data.literal(31,value);program_data.emit(csr(number,31,1,0));
  endtask

  initial begin
    int file,n,raw_op,precision,ac,bc,cc,expected_flag,dynamic_select;
    bit[31:0] encoded;
    bit[63:0] av,bv,cv,iv,unused_value;
    bit[4:0] unused_flags;
    bit unused_integer,unused_illegal;
    bit[2:0] rounding;
    string line,key,opname,matrix;
    rst_n=0;case_active=0;case_done=0;time_value=0;irq_lines=0;
    tests=0;events=0;bus_checks=0;seed=1;max_delay=0;
    corrupt_fp=$test$plusargs("CORRUPT_CORE_FP");corrupt_privilege=0;irq_source=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));random_state=seed;
    golden=new();matrix="cores/cpu05/verification/backlog5/fp-witnesses.hex";
    file=$fopen(matrix,"r");if(file==0)$fatal(1,"missing FP core witness inputs");
    while($fgets(line,file)!=0)begin
      n=$sscanf(line,"%s %h %h %h %h %h %h %h %h %h %h",key,encoded,av,bv,cv,iv,rounding,
        unused_value,unused_flags,unused_integer,unused_illegal);
      if(n!=11)$fatal(1,"malformed FP core witness");
      family=99;prepare();program_data.enable_fp();csr_literal(3,64'(rounding)<<5);
      program_data.float_literal(1,av);program_data.float_literal(2,bv);program_data.float_literal(3,cv);
      program_data.literal(1,iv);
      // Register allocation changes only operand/destination fields. FCVT's
      // rs2 subtype field remains untouched; FMA uses actual f3 as its addend.
      raw_op=int'(encoded[31:27]);encoded[11:7]=5'd4;encoded[19:15]=5'd1;
      if(encoded[6:0]!=7'h53)begin encoded[24:20]=5'd2;encoded[31:27]=5'd3;end
      else if(raw_op inside {0,1,2,3,4,5,20})encoded[24:20]=5'd2;
      dynamic_select=tests%2;
      if((encoded[6:0]!=7'h53||raw_op inside {0,1,2,3,8,11,24,26})&&dynamic_select!=0)
        encoded[14:12]=7;
      target_pc=program_data.cursor;program_data.emit(encoded);
      program_data.emit(csr(1,0,2,8));program_data.emit(csr(3,0,2,9));
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
      execute_program();
      $display("B5_CORE_FP_CELL key=%s delay=%0d dynamic=%0d",key,max_delay,dynamic_select);
    end
    $fclose(file);
    if(tests!=12302)$fatal(1,"incomplete FP core semantic matrix: %0d",tests);
    $display("CPU05_B5_CORE_FP_PASS cells=%0d retirements=%0d bus_checks=%0d seed=%0d delay=%0d",tests,events,bus_checks,seed,max_delay);
    $finish;
  end
endmodule
