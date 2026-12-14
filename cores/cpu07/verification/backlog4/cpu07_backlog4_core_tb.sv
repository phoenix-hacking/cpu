`timescale 1ns/1ps
module cpu07_backlog4_core_tb;
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  logic clk,rst_n;
  logic[11:0] irqs=0;
  bit inject_irq=0,irq_seen;
  logic[63:0] target_pc=0,other_pc=0;
  logic[1:0] prior_target_mask;
  int target_seen,other_seen,candidate_seen,candidate_masks;
  int checks,cells,reset_cells,request_holds,data_requests,fetch_requests;
  int epoch_events,target_prefix,ready_hold_left,physical_waits,case_request_start,case_response_start,case_recoveries;
  string current="startup",mutation="";
  task automatic require(input bit ok,input string label);checks++;if(!ok)$fatal(1,"%s cell=%s",label,current);endtask
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  mem_req_t creq,mreq,pending,held_core;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready,flush_done,flush_error;
  logic [63:0] hits,misses,writebacks,time_value;
  retire_t retired,retired1;cpu07_pkg::core_debug_t debug_state;int pair_events;
  csr_state_t csrs;
  program_image program_data;
  rv64_model model;
  rv64_memory physical;
  fp_vectors golden;
  bit memory_busy,core_busy,expected_sc,case_active,case_done;
  bit[63:0] expected_word;
  int delay_count,seed,max_delay,random_state,tests,events,bus_checks;
  string error_text;
  cpu07_core #(.RESET_PC(64'h80000000)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(irqs),.time_i(time_value),
    .dual_issue_enable_i(1'b1),.prediction_enable_i(1'b1),.gshare_i(1'b0),.debug_o(debug_state),
    .req_valid_o(cvalid),.req_ready_i(cready),.req_o(creq),.rsp_valid_i(crvalid),.rsp_ready_o(crready),.rsp_i(crsp),
    .reservation_clear_o(clear_res),.retire0_o(retired),.retire1_o(retired1),.csr_state_o(csrs),.halted_o(halted));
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
      model.tick(time_value,irqs);
      if(dut.engine.state==dut.engine.DECODE&&dut.candidate_pc[0]==target_pc)begin prior_target_mask=dut.candidate_valid;if(dut.candidate_valid!=0)begin candidate_seen++;candidate_masks|=1<<dut.candidate_valid;end end
      if((cvalid&&!cready)||(mvalid&&!mready))request_holds++;
      if(memory_busy&&!mrvalid)physical_waits++;
      if(dut.predictor_recovery)case_recoveries++;
      if(cvalid&&cready)begin if(creq.instruction)fetch_requests++;else data_requests++;end
      if(mvalid&&mready)begin
        if(memory_busy)$fatal(1,"External memory accepted duplicate request");
        pending=mreq;memory_busy=1;delay_count=max_delay;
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
        if(crsp.error)$fatal(1,"Unexpected core bus error in fixture");
        if(held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)begin
          if(crsp.rdata!=expected_word)$fatal(1,"CPU05_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU05_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        core_busy=0;
      end
      #1;
      if(retired1.valid)pair_events++;
      for(int lane=0;lane<2;lane++)begin
      retire_t observed;observed=lane==0?retired:retired1;
      if(observed.valid)begin
        if(mutation=="retire"&&epoch_events==0)observed.rd_data^=1;
        error_text=model.check(observed);
        if(error_text!="")$fatal(1,"CPU05_DIFF profile=%0d %s",program_data.profile,error_text);
        events++;epoch_events++;
        if(observed.pc==target_pc)begin target_seen++;target_prefix=retired1.valid?2:1;end if(observed.pc==other_pc)other_seen++;
        if(observed.interrupt_taken)irq_seen=1;
        if(observed.trap)begin
          if(observed.cause!=program_data.finish_cause||(!observed.interrupt_taken&&observed.pc!=program_data.finish_pc))
            $fatal(1,"Unexpected early trap profile=%0d pc=%h cause=%d",program_data.profile,observed.pc,observed.cause);
          case_done=1;
        end
      end
    end
    end
  end
  always @(negedge clk)begin
    if(!rst_n || !case_active)begin mready=0;mrvalid=0;end
    else begin
      if(mvalid&&!memory_busy&&ready_hold_left>0)begin mready=0;ready_hold_left--;end
      else mready=!memory_busy;
      // The IRQ pin changes only after this group's boundary check. An
      // executing synchronous fault must retain priority at retirement.
      if(inject_irq&&dut.engine.pc==target_pc&&dut.engine.state==dut.engine.DECODE)begin irqs[11]=1;irq_seen=1;end
      if(memory_busy&&delay_count>0)delay_count--;
      mrvalid=memory_busy&&delay_count==0;
    end
  end

  task automatic empty_image;
    program_data=new(0,1);program_data.memory=new();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.finish_cause=3;
    program_data.emit(32'h00007f17);
  endtask
  task automatic align_target(input int position);
    while(int'(program_data.cursor[2:0])!=position)program_data.half(16'h0001);
    target_pc=program_data.cursor;
  endtask
  function automatic bit[31:0] class_insn(input int kind,input int dest);
    case(kind)
      0:return ri(17,0,0,dest);
      1:return ri(0,29,3,dest,3);
      2:return ss(0,1,29,3);
      3:return rr('h79,0,1,0,0,'h53); // writable f0, real FP instruction
      default:return rr(1,2,1,4,dest);
    endcase
  endfunction
  task automatic prepare_operands;
    program_data.literal(29,program_data.data_base);program_data.emit(ri(733,0,0,1));program_data.emit(ri(7,0,0,2));
    program_data.enable_fp();program_data.memory.write(program_data.data_base,64'h123456789abcdef0,8);
  endtask
  task automatic start_program;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;irqs=0;
    target_seen=0;other_seen=0;candidate_seen=0;candidate_masks=0;epoch_events=0;irq_seen=0;target_prefix=0;prior_target_mask=0;case_recoveries=0;ready_hold_left=max_delay!=0?3:0;case_request_start=request_holds;case_response_start=physical_waits;
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(3)@(negedge clk);rst_n=1;case_active=1;
  endtask
  task automatic finish_program;
    int watchdog;watchdog=0;
    while(!case_done&&watchdog<50000)begin @(negedge clk);watchdog++;end
    require(case_done&&epoch_events>0,"B4_CORE_PROGRESS");case_active=0;tests++;
    require(model.state.fcsr==csrs.fcsr&&model.state.mcause==csrs.mcause&&model.state.mepc==csrs.mepc,"B4_CORE_CSR");
  endtask
  task automatic done_cell(input string id,input string key);
    $display("CPU07_BACKLOG4_CORE_CELL id=%s key=%s checks=%0d events=%0d bus=%0d target=%0d other=%0d masks=%0d irq=%0d",id,key,checks,events,bus_checks,target_seen,other_seen,candidate_masks,irq_seen);cells++;
  endtask
  task automatic serial_matrix;
    for(int older=0;older<5;older++)for(int younger=0;younger<5;younger++)for(int mask=0;mask<2;mask++)for(int delay_kind=0;delay_kind<2;delay_kind++)begin
      current=$sformatf("older=%0d:younger=%0d:mask=%0d:delay=%0d",older,younger,mask,delay_kind);
      empty_image();prepare_operands();align_target(mask==0?0:6);program_data.emit(class_insn(older,5));other_pc=program_data.cursor;program_data.emit(class_insn(younger,6));
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);max_delay=delay_kind==0?0:15;inject_irq=0;
      start_program();finish_program();require(target_seen==1&&other_seen==1,"B4_SERIAL_ARCH");
      require(candidate_seen>0&&(candidate_masks&(1<<(mask==0?3:1)))!=0,"B4_CANDIDATE_MASK");
      require(target_prefix==(older==0&&younger==0&&mask==0?2:1),"B4_SERIAL_ACCEPTED_PREFIX");
      if(delay_kind!=0)require(request_holds>case_request_start&&physical_waits>case_response_start,"B4_PHYSICAL_STALL_WITNESS");
      $display("CPU07_BACKLOG4_SERIAL_STATE key=%s prefix=%0d request_holds=%0d response_waits=%0d recoveries=%0d",current,target_prefix,request_holds-case_request_start,physical_waits-case_response_start,case_recoveries);
      done_cell("CPU07-V011",current);
    end
  endtask
  task automatic fault_matrix;
    bit[31:0] fault_insn;logic[63:0] first_pc,fault_pc;
    for(int lane=0;lane<2;lane++)for(int fault=0;fault<5;fault++)for(int other=0;other<5;other++)for(int irq=0;irq<2;irq++)begin
      current=$sformatf("lane=%0d:fault=%0d:other=%0d:irq=%0d",lane,fault,other,irq);
      empty_image();prepare_operands();
      if(irq!=0)begin program_data.literal(28,64'h800);program_data.emit(csr('h304,28,1,0));program_data.emit(ri(8,0,0,28));program_data.emit(csr('h300,28,2,0));end
      align_target(0);first_pc=program_data.cursor;
      case(fault)0:fault_insn=32'hffffffff;1:fault_insn=ri(1,29,3,9,3);2:fault_insn=ss(1,1,29,3);default:fault_insn=32'h00100073;endcase
      if(lane==0)begin fault_pc=program_data.cursor;if(fault==4)program_data.half(0);else program_data.emit(fault_insn);other_pc=program_data.cursor;program_data.emit(class_insn(other,5));end
      else begin other_pc=program_data.cursor;program_data.emit(class_insn(other,5));fault_pc=program_data.cursor;if(fault==4)program_data.half(0);else program_data.emit(fault_insn);end
      program_data.finish_pc=fault_pc;program_data.finish_cause=(fault==0||fault==4)?2:(fault==1?4:(fault==2?6:3));
      target_pc=fault_pc;max_delay=7;inject_irq=irq!=0;start_program();finish_program();
      require(target_seen==1&&other_seen==lane,"B4_PRECISE_PREFIX");
      require(model.interrupt_events==0&&irq_seen==bit'(irq),"B4_FAULT_IRQ_PRIORITY");
      require(model.x[9]==0,"B4_FAULT_DESTINATION");
      if(fault==4&&lane==0)require(prior_target_mask==2,"B4_ILLEGAL_COMPRESSED_CANDIDATE10");
      done_cell("CPU07-V005",current);
    end
  endtask
  task automatic branch_matrix;
    logic[63:0] first_target,second_target,first_pc,second_pc;
    bit[31:0] instruction;
    for(int kind=0;kind<3;kind++)for(int second=0;second<4;second++)for(int outcome=0;outcome<2;outcome++)
    for(int outcome2=0;outcome2<(second==1?2:1);outcome2++)for(int lane=0;lane<2;lane++)for(int alignment=0;alignment<2;alignment++)begin
      if(kind!=0&&outcome==0)continue;
      current=$sformatf("kind=%0d:second=%0d:outcome=%0d:outcome2=%0d:lane=%0d:alignment=%0d",kind,second,outcome,outcome2,lane,alignment);
      empty_image();first_target=program_data.base+64'h400+64'(alignment*2);second_target=program_data.base+64'h500+64'(alignment*2);
      program_data.emit(ri(outcome==0?1:0,0,0,1));program_data.emit(ri(outcome2==0?1:0,0,0,2));program_data.literal(3,first_target);program_data.literal(4,second_target);
      align_target(lane==0?0:4);first_pc=program_data.cursor;
      case(kind)0:instruction=ref_branch(int'(first_target-first_pc),1,0);1:instruction=ref_jump(int'(first_target-first_pc),10);default:instruction=ri(0,3,0,10,'h67);endcase
      program_data.emit(instruction);second_pc=program_data.cursor;other_pc=second_pc;
      case(second)0:instruction=ri(19,0,0,11);1:instruction=ref_branch(int'(second_target-second_pc),2,0);2:instruction=ref_jump(int'(second_target-second_pc),11);default:instruction=ri(0,4,0,11,'h67);endcase
      program_data.emit(instruction);
      program_data.finish_pc=outcome!=0?first_target:((second>=2||(second==1&&outcome2!=0))?second_target:program_data.cursor);
      program_data.emit(32'h00100073);program_data.memory.write(first_target,64'h00100073,4);program_data.memory.write(second_target,64'h00100073,4);
      max_delay=alignment==0?0:7;inject_irq=0;start_program();finish_program();
      require(target_seen==1&&other_seen==(outcome==0?1:0),"B4_BRANCH_OLDER_PRIORITY");
      require(candidate_seen>0&&target_prefix==1,"B4_BRANCH_CANDIDATE");
      require((case_recoveries!=0)==(outcome!=0||second>=2||(second==1&&outcome2!=0)),"B4_BRANCH_RECOVERY_WITNESS");
      if(alignment!=0)require(request_holds>case_request_start&&physical_waits>case_response_start,"B4_BRANCH_STALL_WITNESS");
      $display("CPU07_BACKLOG4_BRANCH_STATE key=%s prefix=%0d request_holds=%0d response_waits=%0d recoveries=%0d",current,target_prefix,request_holds-case_request_start,physical_waits-case_response_start,case_recoveries);
      done_cell("CPU07-V004",current);
    end
  endtask
  task automatic reset_matrix;
    int watchdog,old_events;bit found;
    for(int response_kind=0;response_kind<3;response_kind++)for(int mask=0;mask<2;mask++)for(int presented=0;presented<2;presented++)begin
      current=$sformatf("response=%0d:layout=%0d:presented=%0d",response_kind,mask,presented);
      empty_image();prepare_operands();align_target(mask==0?0:6);program_data.emit(class_insn(1,5));other_pc=program_data.cursor;program_data.emit(ri(17,0,0,6));
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);max_delay=31;inject_irq=0;
      start_program();watchdog=0;found=0;
      while(!found&&watchdog<50000)begin
        @(negedge clk);#1;watchdog++;
        found=core_busy&&(presented!=0?crvalid:!crvalid)&&
          (response_kind==0?held_core.instruction:(response_kind==1?!held_core.instruction:(held_core.instruction&&dut.predictor_debug.pending)));
        if(response_kind!=0)found&=candidate_seen!=0;
        require(!case_done,"B4_RESET_BEFORE_COMPLETION");
      end
      require(found,"B4_RESET_RESPONSE_REACHED");old_events=events;
      if(response_kind!=0)require((candidate_masks&(1<<(mask==0?3:1)))!=0,"B4_RESET_VALID_MASK_REACHED");
      require(dut.candidate_valid==0,"B4_RESET_CURRENT_CANDIDATES");
      require((dut.group_live_q?(dut.engine.pair_q?3:1):0)==(response_kind==0?0:1),"B4_RESET_ALLOCATED_GROUP");
      $display("CPU07_BACKLOG4_RESET_STATE response=%0d layout=%0d presented=%0d prior_candidate=%0d current_candidate=%0d allocated=%0d pending=%0d physical=%0d",response_kind,mask,presented,prior_target_mask,dut.candidate_valid,dut.group_live_q?(dut.engine.pair_q?3:1):0,dut.predictor_debug.pending,memory_busy);
      // Joint cold reset includes the bus endpoint and caches. Their old
      // response ownership is invalid after the edge, so it cannot retire.
      rst_n=0;case_active=0;repeat(3)@(negedge clk);
      require(events==old_events&&!memory_busy&&!core_busy&&!dut.predictor_debug.pending,"B4_RESET_OWNERSHIP");
      empty_image();program_data.emit(ri(123,0,0,9));target_pc=program_data.base+4;other_pc=0;program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
      max_delay=presented!=0?0:7;start_program();finish_program();require(model.x[9]==123&&target_seen==1,"B4_RESET_SLOT_REUSE");
      reset_cells++;done_cell("CPU07-V012",current);
    end
  endtask

  task automatic reset_boundary_matrix;
    int watchdog,old_events;bit found;logic[63:0] destination;
    for(int boundary=0;boundary<2;boundary++)for(int layout=0;layout<2;layout++)for(int after_edge=0;after_edge<2;after_edge++)begin
      current=$sformatf("boundary=%0d:layout=%0d:after=%0d",boundary,layout,after_edge);
      empty_image();align_target(layout==0?0:6);destination=program_data.base+64'h400;
      if(boundary==0)program_data.emit(ref_jump(int'(destination-program_data.cursor),10));else program_data.emit(32'hffffffff);
      other_pc=program_data.cursor;program_data.emit(ri(17,0,0,5));
      program_data.finish_pc=boundary==0?destination:target_pc;program_data.finish_cause=boundary==0?3:2;
      program_data.memory.write(destination,64'h00100073,4);max_delay=7;inject_irq=0;start_program();watchdog=0;found=0;
      while(!found&&watchdog<50000)begin
        @(negedge clk);#1;watchdog++;
        found=boundary==0?(dut.engine.state==dut.engine.COMMIT&&dut.predictor_recovery):(dut.engine.state==dut.engine.TRAP&&dut.prediction_cancel);
        require(!case_done,"B4_BOUNDARY_BEFORE_COMPLETION");
      end
      require(found&&dut.predictor_debug.pending,"B4_RESET_BOUNDARY_REACHED");
      require(prior_target_mask==(layout==0?3:1)&&dut.candidate_valid==0&&dut.group_live_q&&!dut.engine.pair_q,"B4_RESET_BOUNDARY_GROUP");
      require(!core_busy&&!memory_busy&&!dut.engine.outstanding,"B4_REDIRECT_HAS_NO_PENDING_RESPONSE");
      $display("CPU07_BACKLOG4_BOUNDARY_STATE boundary=%0d layout=%0d after=%0d prior_candidate=%0d current_candidate=%0d allocated=%0d recovery=%0d cancel=%0d pending_response=%0d",boundary,layout,after_edge,prior_target_mask,dut.candidate_valid,1,dut.predictor_recovery,dut.prediction_cancel,core_busy||memory_busy||dut.engine.outstanding);
      old_events=events;
      if(after_edge!=0)begin @(posedge clk);#2;require(events==old_events+1&&target_seen==1,"B4_RESET_AFTER_BOUNDARY_EVENT");end
      else require(target_seen==0,"B4_RESET_BEFORE_BOUNDARY_EVENT");
      rst_n=0;case_active=0;old_events=events;repeat(3)@(negedge clk);
      require(events==old_events&&!memory_busy&&!core_busy&&!dut.predictor_debug.pending,"B4_BOUNDARY_RESET_OWNERSHIP");
      empty_image();program_data.emit(ri(123,0,0,9));target_pc=program_data.base+4;other_pc=0;program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
      max_delay=0;start_program();finish_program();require(model.x[9]==123&&target_seen==1,"B4_BOUNDARY_RESET_SLOT_REUSE");
      reset_cells++;done_cell("CPU07-V012",current);
    end
  endtask

  task automatic paired_reset_matrix;
    int watchdog,old_events;bit found;
    for(int phase_kind=0;phase_kind<2;phase_kind++)for(int edge_kind=0;edge_kind<2;edge_kind++)begin
      current=$sformatf("paired=%0d:edge=%0d",phase_kind,edge_kind);
      empty_image();align_target(0);program_data.emit(ri(17,0,0,5));other_pc=program_data.cursor;program_data.emit(ri(19,0,0,6));
      program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);max_delay=7;inject_irq=0;start_program();watchdog=0;found=0;
      while(!found&&watchdog<50000)begin
        @(negedge clk);#1;watchdog++;
        if(phase_kind==0)found=core_busy&&held_core.instruction&&(edge_kind!=0?crvalid:!crvalid)&&dut.predictor_debug.pending&&prior_target_mask==3&&dut.engine.pair_q&&dut.engine.pc==target_pc;
        else found=dut.engine.state==dut.engine.COMMIT&&dut.engine.pair_q&&dut.engine.pc==target_pc;
        require(!case_done,"B4_PAIRED_RESET_BEFORE_COMPLETION");
      end
      require(found&&prior_target_mask==3&&dut.candidate_valid==0&&dut.group_live_q&&dut.engine.pair_q&&dut.predictor_debug.pending,"B4_PAIRED_RESET_GROUP");
      if(phase_kind==1)require(!core_busy&&!memory_busy&&!dut.engine.outstanding,"B4_PAIRED_COMMIT_NO_RESPONSE");
      $display("CPU07_BACKLOG4_PAIR_RESET_STATE paired=%0d edge=%0d prior_candidate=%0d current_candidate=%0d allocated=%0d pending=%0d response=%0d presented=%0d",phase_kind,edge_kind,prior_target_mask,dut.candidate_valid,3,dut.predictor_debug.pending,core_busy,crvalid);
      old_events=events;
      if(phase_kind==1&&edge_kind!=0)begin @(posedge clk);#2;require(events==old_events+2&&target_seen==1&&other_seen==1&&target_prefix==2,"B4_PAIRED_RESET_AFTER_COMMIT");end
      else require(target_seen==0&&other_seen==0,"B4_PAIRED_RESET_BEFORE_COMMIT");
      rst_n=0;case_active=0;old_events=events;repeat(3)@(negedge clk);
      require(events==old_events&&!memory_busy&&!core_busy&&!dut.predictor_debug.pending,"B4_PAIRED_RESET_OWNERSHIP");
      empty_image();program_data.emit(ri(123,0,0,9));target_pc=program_data.base+4;other_pc=0;program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
      max_delay=0;start_program();finish_program();require(model.x[9]==123&&target_seen==1,"B4_PAIRED_RESET_SLOT_REUSE");
      reset_cells++;done_cell("CPU07-V012",current);
    end
  endtask
  initial begin
    checks=0;cells=0;reset_cells=0;request_holds=0;physical_waits=0;case_recoveries=0;ready_hold_left=0;target_prefix=0;case_request_start=0;case_response_start=0;prior_target_mask=0;data_requests=0;fetch_requests=0;epoch_events=0;target_seen=0;other_seen=0;candidate_seen=0;candidate_masks=0;irq_seen=0;
    rst_n=0;seed=1;max_delay=0;random_state=1;tests=0;events=0;bus_checks=0;pair_events=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;golden=new();
    void'($value$plusargs("MUTATE=%s",mutation));
    serial_matrix();fault_matrix();branch_matrix();reset_matrix();reset_boundary_matrix();paired_reset_matrix();
    require(cells==304&&reset_cells==24&&request_holds>0&&data_requests>0&&fetch_requests>0,"B4_CORE_CAMPAIGN");
    require(mutation=="","B4_CORE_MUTATION");
    $display("CPU07_BACKLOG4_CORE_PASS cells=%0d resets=%0d checks=%0d events=%0d bus=%0d holds=%0d data=%0d fetch=%0d",cells,reset_cells,checks,events,bus_checks,request_holds,data_requests,fetch_requests);$finish;
  end
endmodule
