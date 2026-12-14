`timescale 1ns/1ps
module cpu05_backlog3_core_tb;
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
        if(corrupt_fp && family==0 && fs_case!=0 && operation_case==0 && retired.pc==target_pc)
          observation.fflags=0;
        if(corrupt_privilege && family==1 && retired.pc==target_pc)
          observation.privilege=retired.privilege^2'b01;
        error_text=model.check(observation);
        if(error_text!="")$fatal(1,"CPU05_B3_CORE_MODEL %s",error_text);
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
          $fatal(1,"CPU05_B3_CSR_STATE family=%0d pc=%h FS=%0d/%0d fcsr=%h/%h mode=%0d/%0d status=%h/%h",family,retired.pc,
            csrs.mstatus[14:13],model.state.mstatus[14:13],csrs.fcsr,model.state.fcsr,
            csrs.privilege,model.state.privilege,csrs.mstatus,model.state.mstatus);
        events++;
        if(retired.pc==target_pc && !retired.interrupt_taken)begin
          target_seen++;
          if(retired.trap!=expected_target_trap)$fatal(1,"CPU05_B3_TARGET_LEGALITY");
          if(irq_case)irq_lines=12'(1<<irq_source);
        end
        if(retired.interrupt_taken)begin
          if(!irq_case||!expect_irq||retired.pc!=program_data.finish_pc)$fatal(1,"CPU05_B3_INTERRUPT_BOUNDARY");
          irq_seen++;irq_lines=0;model.irqs=0;
        end
        if(retired.trap && !retired.interrupt_taken && retired.pc==program_data.finish_pc)begin
          if(retired.cause!=3)$fatal(1,"CPU05_B3_FINAL_TRAP");case_done=1;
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
      $fatal(1,"CPU05_B3_CORE_COMPLETION family=%0d target=%0d interrupts=%0d/%0d",family,target_seen,irq_seen,expect_irq);
    case_active=0;tests++;
  endtask
  task automatic csr_literal(input int number,input logic[63:0] value);
    program_data.literal(31,value);program_data.emit(csr(number,31,1,0));
  endtask
  task automatic handler(input logic[63:0] address,input bit supervisor,advance,context_save);
    program_data.cursor=address;
    if(context_save)begin
      program_data.emit(csr('h300,0,2,21));
      program_data.emit(csr(3,0,2,22));
      // Save, overwrite and reload a live FP register through real memory.
      // The subsequent operation must consume the original bit pattern.
      program_data.emit((ss(128,1,29,3)&32'hffffff80)|32'h27);
      program_data.emit(rr('h79,0,0,0,1,'h53));
      program_data.emit(ri(128,29,3,1,7));
      program_data.emit(csr(1,0,1,0));
      program_data.emit(csr(3,22,1,0));
      program_data.emit(csr('h300,21,1,0));
    end
    if(advance)begin
      program_data.emit(csr(supervisor?'h141:'h341,0,2,20));
      program_data.emit(ri(4,20,0,20));
      program_data.emit(csr(supervisor?'h141:'h341,20,1,0));
    end
    program_data.emit(supervisor?32'h10200073:32'h30200073);
  endtask
  task automatic fp_state_case(input int fs,operation,context_phase,csr_order);
    family=0;fs_case=fs;operation_case=operation;prepare();
    csr_literal('h305,program_data.base+64'h1000);
    program_data.enable_fp();
    program_data.float_literal(1,operation==0?flag_a:64'h3ff0000000000000);
    program_data.float_literal(2,operation==0?flag_b:64'h8000000000000000);
    program_data.float_literal(3,flag_c);program_data.literal(1,flag_x);
    program_data.literal(29,program_data.data_base);program_data.literal(2,64'h65);
    csr_literal(3,64'h61);
    if(csr_order==0)program_data.emit(csr(1,0,1,0));
    csr_literal('h300,64'(fs)<<13);
    if(context_phase==1)program_data.emit(32'h00000073);
    target_pc=program_data.cursor;expected_target_trap=(fs==0);
    case(operation)
      0:program_data.emit(flag_insn);
      1:program_data.emit(rr('h11,2,1,0,3,'h53));
      2:program_data.emit(rr('h71,0,1,1,3,'h53));
      3:program_data.emit(csr(3,2,1,3));
      4:program_data.emit(csr(1,2,2,3));
      5:program_data.emit(csr(1,2,3,3));
      6:program_data.emit(ri(0,29,3,3,7));
      7:program_data.emit((ss(0,1,29,3)&32'hffffff80)|32'h27);
      default:$fatal(1,"bad operation");
    endcase
    if(context_phase==2)program_data.emit(32'h00000073);
    if(csr_order==1 && fs!=0)program_data.emit(csr(1,0,1,0));
    if(fs!=0)begin program_data.emit(csr(3,0,2,24));program_data.emit(csr('h300,0,2,25));end
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    handler(program_data.base+64'h1000,0,1,fs!=0);
    execute_program();
    $display("B3_CELL group=fp_state key=%0d/%0d/%0d/%0d",fs,operation,context_phase,csr_order);
  endtask
  task automatic privilege_setup(input int origin,delegation,enabled,vector_mode,input bit interrupt_case,input int source,restricted);
    logic[63:0] status,payload;
    prepare();payload=program_data.base+64'h800;
    csr_literal('h3b0,64'h003fffffffffffff);csr_literal('h3a0,64'h1f);
    csr_literal('h305,(program_data.base+64'h1000)|64'(vector_mode));
    csr_literal('h105,(program_data.base+64'h1800)|64'(vector_mode));
    // A delegated TSR fault uses an S->M ECALL service to clear TSR, since
    // S-mode itself cannot change that machine-owned restriction.
    csr_literal('h302,interrupt_case?0:(delegation!=0?(64'hb3ff&~(restricted!=0?64'h200:0)):0));
    csr_literal('h303,interrupt_case&&delegation!=0?64'h222:0);
    csr_literal('h304,interrupt_case?64'd1<<source:0);
    csr_literal('h141,payload+4);csr_literal('h341,payload+64'(origin==3?4:0));
    status=(64'(origin)<<11)|(enabled!=0?64'haa:0)|(restricted!=0?64'h400000:0);
    csr_literal('h300,status);
    if(origin==3)begin program_data.literal(28,payload);program_data.emit(ri(0,28,0,0,'h67));end
    else program_data.emit(32'h30200073);
    program_data.cursor=payload;target_pc=payload;
  endtask
  task automatic privilege_case(input int origin,delegation,cause,enabled,vector_mode);
    family=1;privilege_setup(origin,delegation,enabled,vector_mode,0,0,cause==6?1:0);
    expected_target_trap=(cause<=2)||(cause==3&&origin!=3)||
      ((cause==4||cause==6)&&(origin==0||(origin==1&&cause==6)))||(cause==5&&origin!=3);
    case(cause)
      0:program_data.emit(32'h00000073);
      1:program_data.emit(32'h00100073);
      2:program_data.emit(32'hffffffff);
      3:program_data.emit(32'h30200073);
      4,6:program_data.emit(32'h10200073);
      5:program_data.emit(csr('h300,0,2,3));
      default:$fatal(1,"bad cause");
    endcase
    program_data.emit(ri(17,0,0,10));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    handler(program_data.base+64'h1000,0,1,0);handler(program_data.base+64'h1800,1,1,0);
    if(cause==6)begin
      program_data.cursor=program_data.base+64'h1000;
      program_data.literal(31,64'h400000);program_data.emit(csr('h300,31,3,0));
      program_data.emit(csr('h341,0,2,20));program_data.emit(ri(4,20,0,20));
      program_data.emit(csr('h341,20,1,0));program_data.emit(32'h30200073);
      program_data.cursor=program_data.base+64'h1800;program_data.emit(32'h00000073);
      handler(program_data.base+64'h1804,1,1,0);
    end
    execute_program();
    if(model.x[10]!=17)$fatal(1,"CPU05_B3_RETURN_RESUME");
    $display("B3_CELL group=privilege key=%0d/%0d/%0d/%0d/%0d",origin,delegation,cause,enabled,vector_mode);
  endtask
  task automatic interrupt_case(input int origin,delegation,source_index,enabled,vector_mode);
    bit delegated;int source;
    case(source_index)0:source=1;1:source=3;2:source=5;3:source=7;4:source=9;default:source=11;endcase
    family=2;privilege_setup(origin,delegation,enabled,vector_mode,1,source,0);
    delegated=delegation!=0&&(source==1||source==5||source==9);
    expect_irq=delegated?(origin==0||(origin==1&&enabled!=0)):(origin!=3||enabled!=0);
    irq_case=1;irq_source=source;
    program_data.emit(ri(7,0,0,3));program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    handler(program_data.base+64'h1000+64'(vector_mode*4*source),0,0,0);
    handler(program_data.base+64'h1800+64'(vector_mode*4*source),1,0,0);
    execute_program();
    $display("B3_CELL group=interrupt key=%0d/%0d/%0d/%0d/%0d",origin,delegation,source_index,enabled,vector_mode);
  endtask
  initial begin
    int fd,n;string line;bit found;logic[63:0] expected;logic[4:0] flags;bit int_result,illegal;
    rst_n=0;irq_lines=0;seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    corrupt_fp=$test$plusargs("CORRUPT_FP");corrupt_privilege=$test$plusargs("CORRUPT_PRIVILEGE");
    random_state=seed==0?1:seed;golden=new();
    fd=$fopen("cores/cpu05/verification/vectors/fp/f64_div.hex","r");found=0;
    while(!found && $fgets(line,fd)!=0)begin
      n=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",flag_insn,flag_a,flag_b,flag_c,flag_x,flag_rm,expected,flags,int_result,illegal);
      if(n!=10)$fatal(1,"CPU05_B3_GOLDEN_INPUT");found=flags==8&&flag_rm==0&&!illegal;
    end
    $fclose(fd);if(!found)$fatal(1,"CPU05_B3_MISSING_FLAG_VECTOR");
    for(int fs=0;fs<4;fs++)for(int op=0;op<8;op++)for(int context_phase=0;context_phase<3;context_phase++)for(int ordering=0;ordering<2;ordering++)
      fp_state_case(fs,op,context_phase,ordering);
    for(int mode=0;mode<3;mode++)for(int delegation=0;delegation<2;delegation++)for(int cause=0;cause<7;cause++)
      for(int enabled=0;enabled<2;enabled++)for(int vector_mode=0;vector_mode<2;vector_mode++)
        privilege_case(mode==2?3:mode,delegation,cause,enabled,vector_mode);
    for(int mode=0;mode<3;mode++)for(int delegation=0;delegation<2;delegation++)for(int source=0;source<6;source++)
      for(int enabled=0;enabled<2;enabled++)for(int vector_mode=0;vector_mode<2;vector_mode++)
        interrupt_case(mode==2?3:mode,delegation,source,enabled,vector_mode);
    $display("CPU05_B3_CORE_PASS cases=%0d retirements=%0d bus_checks=%0d",tests,events,bus_checks);$finish;
  end
endmodule
