`timescale 1ns/1ps
module cpu05_backlog4_core_tb;
  // Behavioral agents deliberately update their software state in clock order.
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic cvalid,cready,crvalid,crready,clear_res,halted;
  logic[11:0] irq_lines;
  int fs_case, operation_case, target_seen, irq_seen, irq_source;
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
  int suite,busy_unit,arrival_phase,fault_case,old_fetch_wait,reset_duration,reset_phase;
  bit irq_injected,reset_mode,reset_seen,corrupt_order,corrupt_core;
  logic[63:0] order_pc[3],accept_cycle[3],complete_cycle[3],retire_cycle[3],old_fetch_pa;
  int tracked_index,reset_stage_cycles;int last_completed;
  bit[63:0] expected_signature;bit check_signature;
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
        if(suite==3&&mreq.addr==old_fetch_pa)delay_count=old_fetch_wait;
        mrsp='0;mrsp.id=mreq.id;mrsp.error=physical.fault(mreq.addr,8);
        if(mreq.kind==MEM_READ)mrsp.rdata=physical.read(mreq.addr&~64'd7,8);
        else if(mreq.kind==MEM_WRITE)begin
          if((mreq.addr&64'hffffffff80000000)==64'h80000000)begin
            for(int k=0;k<8;k++)if(mreq.wstrb[k]&&mreq.wdata[k*8+:8]!=model.memory.get8((mreq.addr&~64'd7)+64'(k)))
              $fatal(1,"CPU05_WRITEBACK data is not independently retired memory");
          end else begin
            logic[31:0] store_insn;logic[63:0] reference_address,reference_data;logic[7:0] reference_mask;
            store_insn=32'(model.memory.read(model.pc,4));
            reference_address=model.x[store_insn[19:15]]+{{52{store_insn[31]}},store_insn[31:25],store_insn[11:7]};
            reference_data=model.x[store_insn[24:20]]<<(int'(reference_address[2:0])*8);
            reference_mask=8'(((64'd1<<(1<<int'(store_insn[14:12])))-1)<<reference_address[2:0]);
            if(store_insn[6:0]!=7'h23||mreq.addr!=reference_address||mreq.wstrb!=reference_mask||mreq.wdata!=reference_data)
              $fatal(1,"CPU05_B4_MMIO_ORACLE independent store decode rejected physical write");
          end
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
        held_core=creq;core_busy=1;tracked_index=-1;
        if(suite==0)for(int k=0;k<3;k++)if(dut.engine.pc==order_pc[k]&&!creq.instruction)begin
          tracked_index=k;accept_cycle[k]=time_value;
          if(k>0&&retire_cycle[k-1]==0)$fatal(1,"CPU05_B4_ORDER_GRAPH younger request before older retirement");
        end
        expected_word=model.memory.read(creq.addr&~64'd7,8);
        expected_sc=model.reservation_valid&&model.reservation_byte_address==creq.addr&&model.reservation_bytes==(1<<int'(creq.size));
      end
      if(crvalid&&crready)begin
        if(!core_busy||crsp.id!=held_core.id)$fatal(1,"Core response identity mismatch");

        if(!crsp.error&&(held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO))begin
          if(crsp.rdata!=expected_word)$fatal(1,"CPU05_BUS read mismatch addr=%h got=%h expected=%h kind=%d",held_core.addr,crsp.rdata,expected_word,held_core.kind);
        end
        if(held_core.kind==MEM_SC&&crsp.sc_success!=expected_sc)$fatal(1,"CPU05_RESERVATION false SC outcome");
        if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
        if(tracked_index>=0)complete_cycle[tracked_index]=time_value;
        core_busy=0;
      end
      #1;
      if(retired.valid)begin
        observation=retired;
        if(corrupt_core&&retired.pc==target_pc&&!retired.trap)observation.rd_data^=1;
        error_text=model.check(observation);
        if(error_text!="")$fatal(1,"CPU05_B4_CORE_MODEL %s",error_text);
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
          $fatal(1,"CPU05_B4_CSR_STATE family=%0d pc=%h FS=%0d/%0d fcsr=%h/%h mode=%0d/%0d status=%h/%h",suite,retired.pc,
            csrs.mstatus[14:13],model.state.mstatus[14:13],csrs.fcsr,model.state.fcsr,
            csrs.privilege,model.state.privilege,csrs.mstatus,model.state.mstatus);
        events++;
        if(suite==0)for(int k=0;k<3;k++)if(retired.pc==order_pc[k])retire_cycle[k]=time_value;
        if(retired.insn[6:0]==7'h0f&&retired.valid&&(!retired.trap))begin
          if(core_busy||dut.engine.outstanding||memory_busy)$fatal(1,"CPU05_B4_FENCE_PENDING_EXCLUSION");
        end
        if(suite==3&&memory_busy&&pending.addr==old_fetch_pa&&retired.mem_write)
          $fatal(1,"CPU05_B4_SERIALIZED_FETCH_EXCLUSION software store overlapped pending fetch");
        if(retired.pc==target_pc&&!retired.interrupt_taken&&
           (suite!=3||retired.trap||retired.insn==32'h02a00513))begin
          target_seen++;
          if(retired.trap!=expected_target_trap)$fatal(1,"CPU05_B4_TARGET_LEGALITY suite=%0d pc=%h",suite,retired.pc);
          if(suite==1&&fault_case!=0)begin
            if(!irq_injected||irq_seen!=0)$fatal(1,"CPU05_B4_FAULT_PRIORITY");case_done=1;
          end
        end
        if(retired.interrupt_taken)begin
          if(suite!=1||fault_case!=0||target_seen!=1||!irq_injected||retired.pc!=program_data.finish_pc)
            $fatal(1,"CPU05_B4_INTERRUPT_BOUNDARY");
          irq_seen++;irq_lines=0;model.irqs=0;case_done=1;
        end
        if(retired.trap&&!retired.interrupt_taken&&retired.pc==program_data.finish_pc)begin
          if(retired.cause!=program_data.finish_cause)$fatal(1,"CPU05_B4_FINAL_TRAP got=%0d expected=%0d",retired.cause,program_data.finish_cause);case_done=1;
        end
      end
    end
  end
  always @(negedge clk)begin
    if(!rst_n || !case_active)begin mready=0;mrvalid=0;end
    else begin
      if(suite==1&&!irq_injected&&dut.engine.pc==target_pc)begin
        bit at_phase;at_phase=0;
        if(busy_unit==3)at_phase=int'(dut.engine.mmu.state)==(arrival_phase==0?1:2)&&int'(dut.engine.access_kind)==2;
        else if(busy_unit>=2&&fault_case==0)at_phase=int'(dut.engine.state)==(arrival_phase==0?3:4)&&int'(dut.engine.access_kind)==2;
        else at_phase=int'(dut.engine.state)==(arrival_phase==0?6:(fault_case!=0?8:7));
        if(at_phase)begin irq_lines=12'(1<<irq_source);irq_injected=1;end
      end
      mready=!memory_busy && random_delay()%3!=1;
      if(memory_busy&&delay_count>0)delay_count--;
      mrvalid=memory_busy&&delay_count==0;
    end
  end
  task automatic prepare;
    @(negedge clk);rst_n=0;case_active=0;case_done=0;irq_lines=0;
    target_seen=0;irq_seen=0;irq_case=0;expect_irq=0;expected_target_trap=0;irq_injected=0;
    check_signature=0;reset_mode=0;reset_seen=0;tracked_index=-1;
    for(int k=0;k<3;k++)begin order_pc[k]='1;accept_cycle[k]=0;complete_cycle[k]=0;retire_cycle[k]=0;end
    program_data=new(0,1);program_data.memory.bytes.delete();program_data.cursor=program_data.base;
    program_data.constants=0;program_data.instructions=0;program_data.emit(32'h00007f17);
  endtask
  task automatic execute_program;
    int cycles;
    physical=new();foreach(program_data.memory.bytes[address])physical.bytes[address]=program_data.memory.bytes[address];
    foreach(program_data.memory.errors[address])physical.errors[address]=program_data.memory.errors[address];
    model=new(program_data.memory,golden);model.reset(64'h80000000,0);
    repeat(4)@(negedge clk);rst_n=1;case_active=1;cycles=0;
    while(!case_done&&cycles<50000)begin @(negedge clk);cycles++;end
    if(!case_done||target_seen!=1||irq_seen!=int'(expect_irq))
      $fatal(1,"CPU05_B4_CORE_COMPLETION suite=%0d unit=%0d fault=%0d phase=%0d target=%0d interrupts=%0d/%0d injected=%0d",suite,busy_unit,fault_case,arrival_phase,target_seen,irq_seen,expect_irq,irq_injected);
    if(check_signature&&model.x[10]!=expected_signature)$fatal(1,"CPU05_B4_SIGNATURE got=%h expected=%h",model.x[10],expected_signature);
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
  task automatic map_page(input logic[63:0] va,pa,input int level,input logic[7:0] flags,input bit malformed=0);
    logic[63:0] root,p2,p1,p0,leaf;
    root=64'h80010000;p2=root+64'(va[38:30])*8;
    p1=root+4096+64'(va[29:21])*8;p0=root+8192+64'(va[20:12])*8;
    program_data.memory.write(p2,((root+4096)>>2)|1,8);
    program_data.memory.write(p1,((root+8192)>>2)|1,8);
    leaf=((pa>>12)<<10)|64'(flags);if(malformed&&level>0)leaf|=64'h400;
    program_data.memory.write(level==2?p2:level==1?p1:p0,leaf,8);
  endtask
  task automatic enter_mode(input int mode,input logic[63:0] payload,input bit translated,input bit fp_enable=1,input bit mprv=0);
    logic[63:0] status;
    csr_literal('h3b0,64'h003fffffffffffff);csr_literal('h3a0,64'h1f);
    csr_literal('h305,program_data.base+64'h1000);
    if(translated)csr_literal('h180,64'h8001000000080010);
    csr_literal('h304,suite==1?(64'd1<<irq_source):0);
    csr_literal('h341,payload);
    status=(64'(mode)<<11)|64'h88|(fp_enable?64'h6000:0);
    if(mprv)status=(status&~64'h1800)|64'h20800;
    csr_literal('h300,status);
    if(mode==3)begin program_data.literal(28,payload);program_data.emit(ri(0,28,0,0,'h67));end
    else program_data.emit(32'h30200073);
    program_data.cursor=payload;
  endtask
  task automatic ordering_case(input int predecessor,successor,aqrl,pred_mask,succ_mask);
    logic[63:0] pa,sa;
    suite=0;prepare();pa=predecessor<2?64'h80004000:64'h10000000;
    sa=successor<2?64'h80004020:64'h10000008;
    program_data.literal(1,pa);program_data.literal(2,sa);program_data.literal(3,64'h80004040);program_data.literal(4,73);
    order_pc[0]=program_data.cursor;target_pc=order_pc[0];
    program_data.emit(predecessor%2==0?ri(0,1,3,5,3):ss(0,4,1,3));
    program_data.emit((32'(pred_mask)<<24)|(32'(succ_mask)<<20)|32'hf);
    order_pc[1]=program_data.cursor;program_data.emit(aa(0,4,3,3,6,aqrl));
    order_pc[2]=program_data.cursor;program_data.emit(successor%2==0?ri(0,2,3,5,3):ss(0,4,2,3));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    execute_program();
    if(corrupt_order)complete_cycle[0]=accept_cycle[1]+1;
    for(int k=0;k<3;k++)begin
      if(accept_cycle[k]==0||complete_cycle[k]<accept_cycle[k]||retire_cycle[k]<complete_cycle[k]||
         (k<2&&accept_cycle[k+1]<=retire_cycle[k]))$fatal(1,"CPU05_B4_ORDER_GRAPH observed SC relation is cyclic or incomplete");
    end
    $display("B4_ORDER key=%0d/%0d/%0d/%0d/%0d times=%0d,%0d,%0d;%0d,%0d,%0d;%0d,%0d,%0d",
      predecessor,successor,aqrl,pred_mask,succ_mask,accept_cycle[0],complete_cycle[0],retire_cycle[0],
      accept_cycle[1],complete_cycle[1],retire_cycle[1],accept_cycle[2],complete_cycle[2],retire_cycle[2]);
    $display("B4_CELL group=ordering key=%0d/%0d/%0d/%0d/%0d",predecessor,successor,aqrl,pred_mask,succ_mask);
  endtask
  task automatic interrupt_busy_case(input int unit_kind,kind,fault,mode,phase);
    logic[63:0] payload,address;
    suite=1;prepare();busy_unit=unit_kind;arrival_phase=phase;fault_case=fault;irq_source=kind==0?7:11;
    payload=program_data.base+64'h800;address=unit_kind==3?64'h40000200:64'h80004000;
    program_data.literal(1,address);program_data.literal(2,3);program_data.literal(3,11);
    if(unit_kind==3)begin
      map_page(64'h80000000,64'h80000000,2,mode==0?8'hdf:8'hcf);
      map_page(address,64'h90000000,0,fault!=0?8'h00:mode==0?8'hdf:8'hcf);
      program_data.memory.write(64'h90000200,64'h123456789abcdef0,8);
    end else if(fault!=0&&unit_kind>=2)program_data.memory.errors[address]=1;
    enter_mode(mode,payload,unit_kind==3,!(unit_kind==1&&fault!=0),unit_kind==3&&mode==3);
    target_pc=payload;expected_target_trap=fault!=0;expect_irq=fault==0;
    case(unit_kind)
      0:program_data.emit(rr(1,2,3,4,10));
      1:program_data.emit(rr('h79,0,3,0,10,'h53));
      2:program_data.emit(aa(0,2,1,3,10,3));
      default:program_data.emit(ri(0,1,3,10,3));
    endcase
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    if(fault!=0)begin
      program_data.finish_pc=target_pc;
      program_data.finish_cause=unit_kind==1?2:unit_kind==2?7:unit_kind==3?13:5;
    end
    execute_program();
    $display("B4_CELL group=busy_interrupt key=%0d/%0d/%0d/%0d/%0d",unit_kind,kind,fault,mode,phase);
  endtask
  task automatic boundary_fetch_case(input int level,boundary,ilen,malformed);
    logic[63:0] size,va,pa,nextpa,physical_address;
    logic[31:0] raw;
    int bytes_count;
    suite=2;prepare();size=64'd1<<(12+9*level);va=boundary==0?0:boundary==1?size-64'(ilen):size-2;
    pa=64'hc0000000;nextpa=64'h140000000;
    map_page(64'h80000000,64'h80000000,2,8'hcf);
    map_page(va,pa,level,8'hcf,malformed!=0);map_page(size,nextpa,level,8'hcf);
    target_pc=va;expected_target_trap=malformed!=0;enter_mode(1,program_data.base+64'h800,1);
    program_data.literal(28,va);program_data.emit(ri(0,28,0,0,'h67));
    raw=ilen==2?32'h00000505:32'h02a00513;bytes_count=ilen;
    for(int b=0;b<bytes_count;b++)begin
      physical_address=va+64'(b)<size?pa+va+64'(b):nextpa+va+64'(b)-size;
      program_data.memory.write(physical_address,64'(raw>>(b*8)),1);
    end
    for(int b=0;b<4;b++)begin
      physical_address=va+64'(ilen)+64'(b)<size?pa+va+64'(ilen)+64'(b):nextpa+va+64'(ilen)+64'(b)-size;
      program_data.memory.write(physical_address,64'(32'h00100073>>(b*8)),1);
    end
    program_data.finish_pc=malformed!=0?va:va+64'(ilen);program_data.finish_cause=malformed!=0?12:3;
    check_signature=malformed==0;expected_signature=ilen==2?1:42;
    execute_program();
    $display("B4_CELL group=fetch_boundary key=%0d/%0d/%0d/%0d",level,boundary,ilen,malformed);
  endtask
  task automatic selfmod_case(input int synonym,remap,permission,outstanding);
    logic[63:0] a_alias,b_alias,new_pa,pte_addr,pte,return_pc;
    suite=3;prepare();a_alias=64'h40000000;b_alias=a_alias+(synonym!=0?64'h200000:0);
    old_fetch_pa=64'h90000000;old_fetch_wait=outstanding!=0?31:0;new_pa=remap!=0?64'h90200000:old_fetch_pa;
    map_page(64'h80000000,64'h80000000,2,8'hcf);
    map_page(a_alias,old_fetch_pa,1,8'hcf);if(synonym!=0)map_page(b_alias,old_fetch_pa,1,8'hcf);
    pte_addr=64'h80011000+64'(b_alias[29:21])*8;
    pte=((new_pa>>12)<<10)|(permission!=0?64'hc7:64'hcf);
    program_data.memory.write(old_fetch_pa,64'h000d806700b00513,8);
    if(remap!=0)program_data.memory.write(new_pa,64'h0010007302a00513,8);
    program_data.literal(1,a_alias);program_data.literal(2,64'h02a00513);program_data.literal(3,b_alias);
    program_data.literal(4,pte_addr);program_data.literal(5,pte);program_data.literal(6,64'h00100073);
    enter_mode(1,program_data.base+64'h800,1);
    return_pc=program_data.cursor+8;program_data.literal(27,return_pc);program_data.emit(ri(0,1,0,0,'h67));
    program_data.emit(ss(0,2,1,2));program_data.emit(ss(4,6,1,2));program_data.emit(ss(0,5,4,3));
    program_data.emit(32'h0ff0000f);program_data.emit(32'h12000073);program_data.emit(32'h0000100f);
    program_data.emit(ri(0,3,0,0,'h67));
    target_pc=b_alias;expected_target_trap=permission!=0;program_data.finish_pc=permission!=0?b_alias:b_alias+4;
    program_data.finish_cause=permission!=0?12:3;check_signature=permission==0;expected_signature=42;
    execute_program();
    $display("B4_CELL group=selfmod key=%0d/%0d/%0d/%0d",synonym,remap,permission,outstanding);
  endtask
  task automatic sfence_encoding_case(input int scope,mode);
    suite=4;prepare();program_data.literal(1,64'h40000000);program_data.literal(2,1);
    enter_mode(mode,program_data.base+64'h800,0);target_pc=program_data.cursor;
    program_data.emit(32'h12000073|(32'(scope[0]?1:0)<<15)|(32'(scope[1]?2:0)<<20));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);execute_program();
    $display("B4_CELL group=sfence_encoding key=%0d/%0d",scope,mode);
  endtask
  task automatic dynamic_rounding_case(input int precision,sign_case,old_rm,new_rm,boxing);
    logic[63:0] av,bv,expected;logic[31:0] insn;golden_fp_t answer;
    suite=7;prepare();program_data.enable_fp();
    av=precision==0?64'hffffffff3f800000:64'h3ff0000000000000;
    bv=precision==0?64'hffffffff33800000:64'h3ca0000000000000;
    expected=av+64'(new_rm==4||(new_rm==3&&sign_case==0)||(new_rm==2&&sign_case!=0));
    if(sign_case!=0)begin av|=precision==0?64'h80000000:64'h8000000000000000;
      bv|=precision==0?64'h80000000:64'h8000000000000000;expected|=precision==0?64'h80000000:64'h8000000000000000;end
    if(boxing!=0)begin av[63:32]=32'h12345678;expected=64'hffffffff7fc00000;end
    insn=(32'(precision)<<25)|32'h0020f553;
    answer='0;answer.value=expected;answer.flags=boxing!=0?0:1;
    golden.cases_by_key[golden.key(insn,av,bv,0,0,3'(new_rm))]=answer;
    program_data.float_literal(1,av);program_data.float_literal(2,bv);
    csr_literal(3,(64'(old_rm)<<5)|16);csr_literal(2,64'(new_rm));
    target_pc=program_data.cursor;program_data.emit(insn);
    program_data.emit(csr(2,0,2,11));program_data.emit(csr(1,0,2,12));
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);execute_program();
    if(model.x[11]!=64'(new_rm)||model.x[12]!=(boxing!=0?64'd16:64'd17))$fatal(1,"CPU05_B4_DYNAMIC_FRM_ORACLE");
    $display("B4_CELL group=dynamic_frm key=%0d/%0d/%0d/%0d/%0d",precision,sign_case,old_rm,new_rm,boxing);
  endtask
  task automatic ptw_cache_case(input int requester,pressure,error_level);
    logic[63:0] payload,va,physical_data,first_pte,second_pte,last_pte,victim;
    suite=6;prepare();payload=program_data.base+64'h800;va=requester==0?64'h40000000:64'h40000200;
    physical_data=64'h90000000;victim=64'h80010400;
    map_page(64'h80000000,64'h80000000,2,8'hcf);map_page(va,physical_data,0,8'hcf);
    first_pte=64'h80010000+64'(va[38:30])*8;
    second_pte=64'h80011000+64'(va[29:21])*8;
    last_pte=64'h80012000+64'(va[20:12])*8;
    program_data.literal(1,va);program_data.literal(2,victim);program_data.literal(3,64'h0123456789abcdef);
    enter_mode(1,payload,1);
    // A serialized client can have one owner. A completed dirty/clean line
    // can still force PTW eviction; it need not invent a simultaneous walker.
    program_data.emit(pressure==2?ss(0,3,2,3):pressure==1?ri(0,2,3,9,3):ri(0,0,0,0));
    if(requester==0)begin
      program_data.emit(ri(0,1,0,0,'h67));target_pc=va;
      program_data.memory.write(physical_data,64'h0010007302a00513,8);
    end else begin
      target_pc=program_data.cursor;program_data.emit(ri(0,1,3,10,3));
      program_data.memory.write(physical_data+(va&4095),42,8);
    end
    program_data.finish_pc=target_pc+4;program_data.emit(32'h00100073);
    if(error_level!=0)begin
      program_data.memory.errors[error_level==1?first_pte:error_level==2?second_pte:last_pte]=1;
      expected_target_trap=1;program_data.finish_pc=target_pc;program_data.finish_cause=requester==0?1:5;
    end else begin check_signature=1;expected_signature=42;end
    execute_program();
    if(pressure==2&&writebacks==0)$fatal(1,"CPU05_B4_PTW_PRESSURE dirty victim was not written back");
    if(dut.engine.walks==0)$fatal(1,"CPU05_B4_PTW_PRESSURE no real translation walk");
    $display("B4_PTW requester=%0d pressure=%0d error=%0d walks=%0d writebacks=%0d",requester,pressure,error_level,dut.engine.walks,writebacks);
    $display("B4_CELL group=ptw_cache key=%0d/%0d/%0d",requester,pressure,error_level);
  endtask
  task automatic reset_busy_case(input int subsystem,phase,duration,reuse);
    logic[63:0] payload,address;
    logic[15:0] canceled_id;
    int watchdog,desired_level;bit reached;
    suite=5;prepare();payload=program_data.base+64'h800;
    address=subsystem==1?64'h40000200:64'h80004000;
    program_data.literal(1,address);program_data.literal(2,3);program_data.literal(3,11);
    if(subsystem==1)begin
      map_page(64'h80000000,64'h80000000,2,8'hcf);map_page(address,64'h90000000,0,8'hcf);
      program_data.memory.write(64'h90000200,64'h123456789abcdef0,8);
    end
    enter_mode(subsystem==1?1:3,payload,subsystem==1);
    target_pc=payload;
    case(subsystem)
      0:program_data.emit(rr('h79,0,3,0,10,'h53));
      2:program_data.emit(aa(0,2,1,3,10,3));
      default:program_data.emit(ri(0,1,3,10,3));
    endcase
    program_data.finish_pc=program_data.cursor;program_data.emit(32'h00100073);
    canceled_id=0;
    for(int epoch=0;epoch<=reuse;epoch++)begin
      physical=new();foreach(program_data.memory.bytes[address_byte])physical.bytes[address_byte]=program_data.memory.bytes[address_byte];
      model=new(program_data.memory,golden);model.reset(64'h80000000,0);
      repeat(4)@(negedge clk);rst_n=1;case_active=1;watchdog=0;reached=0;
      while(!reached&&watchdog<50000)begin
        @(negedge clk);watchdog++;
        if(dut.engine.pc==target_pc)begin
          if(subsystem==0)reached=int'(dut.engine.state)==(phase==0?6:7);
          else if(subsystem==1)begin
            desired_level=2-phase/2;
            reached=int'(dut.engine.access_kind)==2&&int'(dut.engine.mmu.level)==desired_level&&int'(dut.engine.mmu.state)==(phase%2==0?1:2);
          end else reached=int'(dut.engine.access_kind)==2&&int'(dut.engine.state)==(phase==0?3:phase==1?4:7);
        end
      end
      if(!reached||target_seen!=0||case_done)$fatal(1,"CPU05_B4_RESET_PHASE subsystem=%0d phase=%0d",subsystem,phase);
      if(epoch==0)canceled_id=dut.engine.next_id;
      else if(canceled_id!=dut.engine.next_id)$fatal(1,"CPU05_B4_RESET_EPOCH_REUSE");
      rst_n=0;case_active=0;repeat(duration==0?1:4)@(negedge clk);
      if(dut.engine.outstanding||cvalid||memory_busy||core_busy||mrvalid||retired.valid)
        $fatal(1,"CPU05_B4_COLD_RESET_OWNERSHIP stale owner survived joint reset");
    end
    execute_program();
    $display("B4_CELL group=core_reset key=%0d/%0d/%0d/%0d",subsystem,phase,duration,reuse);
  endtask
  initial begin
    int group_only;
    rst_n=0;irq_lines=0;seed=1;max_delay=7;tests=0;events=0;bus_checks=0;time_value=0;mrsp='0;mready=0;mrvalid=0;
    memory_busy=0;core_busy=0;case_active=0;case_done=0;group_only=-1;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));void'($value$plusargs("GROUP=%d",group_only));
    corrupt_order=$test$plusargs("CORRUPT_ORDER");corrupt_core=$test$plusargs("CORRUPT_CORE");
    random_state=seed==0?1:seed;golden=new();
    if(group_only<0||group_only==0)for(int p=0;p<4;p++)for(int s=0;s<4;s++)for(int aq=0;aq<4;aq++)
      for(int pm=0;pm<16;pm++)for(int sm=0;sm<16;sm++)ordering_case(p,s,aq,pm,sm);
    if(group_only<0||group_only==1)for(int unit_kind=0;unit_kind<5;unit_kind++)for(int kind=0;kind<2;kind++)
      for(int fault=0;fault<2;fault++)if(unit_kind!=0||fault==0)for(int mode=0;mode<3;mode++)for(int phase=0;phase<2;phase++)
        interrupt_busy_case(unit_kind,kind,fault,mode==2?3:mode,phase);
    if(group_only<0||group_only==2)for(int level=0;level<3;level++)for(int boundary=0;boundary<3;boundary++)
      for(int len=2;len<=4;len+=2)if(boundary<2||len==4)for(int malformed=0;malformed<(level==0?1:2);malformed++)
        boundary_fetch_case(level,boundary,len,malformed);
    if(group_only<0||group_only==3)for(int synonym=0;synonym<2;synonym++)for(int remap=0;remap<2;remap++)
      for(int permission=0;permission<2;permission++)for(int outstanding=0;outstanding<2;outstanding++)selfmod_case(synonym,remap,permission,outstanding);
    if(group_only<0||group_only==4)for(int scope=0;scope<4;scope++)for(int mode=1;mode<=3;mode+=2)sfence_encoding_case(scope,mode);
    if(group_only<0||group_only==5)for(int subsystem=0;subsystem<4;subsystem++)
      for(int phase=0;phase<(subsystem==0?2:subsystem==1?6:subsystem==2?3:2);phase++)
      for(int duration=0;duration<2;duration++)for(int reuse=0;reuse<2;reuse++)reset_busy_case(subsystem,phase,duration,reuse);
    if(group_only<0||group_only==6)for(int requester=0;requester<2;requester++)for(int pressure=0;pressure<3;pressure++)
      for(int error_level=0;error_level<4;error_level++)ptw_cache_case(requester,pressure,error_level);
    if(group_only<0||group_only==7)for(int precision=0;precision<2;precision++)for(int sign_case=0;sign_case<2;sign_case++)
      for(int old_rm=0;old_rm<5;old_rm++)for(int new_rm=0;new_rm<5;new_rm++)for(int boxing=0;boxing<(precision==0?2:1);boxing++)
        dynamic_rounding_case(precision,sign_case,old_rm,new_rm,boxing);
    $display("CPU05_B4_CORE_PASS cases=%0d retirements=%0d bus_checks=%0d",tests,events,bus_checks);$finish;
  end
endmodule
