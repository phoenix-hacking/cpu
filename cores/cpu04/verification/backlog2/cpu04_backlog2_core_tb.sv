`timescale 1ns/1ps
// Whole-pipeline differential regression. Architectural memory and external
// backing bytes are separate: cache writebacks must possess retired dirty data.
module cpu04_backlog2_core_tb;
  import cpu01_pkg::*;
  import cpu03_pkg::*;
  import cpu03_ref_pkg::*;
  import cpu04_ref_pkg::*;
  import cpu04_pkg::csr_state_t;
  logic clk;
  always #5 clk=~clk;
  logic rst_n;
  logic i_req_valid,i_req_ready,i_rsp_valid,i_rsp_ready,i_rsp_error;
  logic [31:0] i_req_addr,i_rsp_rdata;
  logic d_req_valid,d_req_ready,d_req_write,d_rsp_valid,d_rsp_ready,d_rsp_error;
  logic [31:0] d_req_addr,d_req_wdata,d_rsp_rdata;
  logic [3:0] d_req_wstrb;
  logic halted;
  logic [31:0] trap_pc,trap_cause,trap_value;
  logic [63:0] cycles,instret;
  cpu01_retire_t trace_data;
  /* verilator lint_off UNUSEDSIGNAL */
  cpu01_retire_t terminal_trace;
  /* verilator lint_on UNUSEDSIGNAL */
  cpu03_debug_t debug_data;
  csr_state_t csr_data;
  /* verilator lint_off UNUSEDSIGNAL */
  priv_req_t control_data;
  /* verilator lint_on UNUSEDSIGNAL */
  logic sleeping;
  logic irq_software,irq_timer,irq_external;
  logic [63:0] time_value;
  logic debug_halt,debug_resume,debug_step;
  bit sampled_interrupt;
  bit [31:0] stop_pc;
  bit irq_on_m_busy;
  bit [2:0] inject_irqs;
  bit irq_injected;
  int unsigned debug_stops,debug_steps,reset_cases;
  bit deny_watch;
  bit [31:0] deny_address;
  int unsigned denied_bus_requests;
  cpu04_reference reference;
  cpu04_core dut(
    .clk_i(clk),.rst_ni(rst_n),
    .irq_software_i(irq_software),.irq_timer_i(irq_timer),.irq_external_i(irq_external),
    .time_i(time_value),.debug_halt_i(debug_halt),.debug_resume_i(debug_resume),.debug_step_i(debug_step),
    .sleeping_o(sleeping),.csr_o(csr_data),.control_o(control_data),
    .imem_req_valid_o(i_req_valid),.imem_req_ready_i(i_req_ready),
    .imem_req_addr_o(i_req_addr),.imem_rsp_valid_i(i_rsp_valid),
    .imem_rsp_ready_o(i_rsp_ready),.imem_rsp_rdata_i(i_rsp_rdata),.imem_rsp_error_i(i_rsp_error),
    .dmem_req_valid_o(d_req_valid),.dmem_req_ready_i(d_req_ready),
    .dmem_req_addr_o(d_req_addr),.dmem_req_write_o(d_req_write),
    .dmem_req_wdata_o(d_req_wdata),.dmem_req_wstrb_o(d_req_wstrb),
    .dmem_rsp_valid_i(d_rsp_valid),.dmem_rsp_ready_o(d_rsp_ready),
    .dmem_rsp_rdata_i(d_rsp_rdata),.dmem_rsp_error_i(d_rsp_error),
    .halted_o(halted),.trap_pc_o(trap_pc),.trap_cause_o(trap_cause),.trap_value_o(trap_value),
    .cycle_o(cycles),.instret_o(instret),.retire_o(trace_data),.debug_o(debug_data)
  );
  bit [7:0] memory[REF_MEM_BYTES];
  bit [7:0] device_memory[4096];
  bit dirty_bytes[REF_MEM_BYTES];
  bit i_pending,d_pending;
  bit [31:0] i_saved_addr,i_saved_data,d_saved_addr,d_saved_data,d_saved_wdata;
  bit [3:0] d_saved_mask;
  bit i_saved_error,d_saved_error,d_saved_write;
  int unsigned i_delay,d_delay;
  bit [31:0] i_rng,d_rng;
  int unsigned seed=1,max_delay=5;
  bit random_stalls=1;
  bit fail_i,fail_d,fail_d_write_only;
  bit [31:0] fail_i_addr,fail_d_addr,fault_pc,fault_tval;
  int unsigned fault_kind;
  bit check_flushed;
  bit held_i,held_d;
  bit [31:0] held_i_addr;
  bit [68:0] held_d_payload;
  int unsigned tests,comparisons,program_end,scenario;
  int unsigned scenario_hits[13];
  int unsigned i_requests,d_reads,d_writes,io_reads,io_writes,writeback_checks;
  int unsigned total_writeback_checks,total_held,total_m_busy,total_cache_busy;
  int unsigned compressed_events,full_events,split_events;
  bit mutate_trace,mutation_done;
  string test_name;

  function automatic bit [31:0] random_next(input bit [31:0] value);
    bit [31:0] x;
    x=value^(value<<13);x^=x>>17;x^=x<<5;return x;
  endfunction
  function automatic bit is_device(input bit [31:0] address);
    return address>=32'h10000000 && address<32'h10001000;
  endfunction
  function automatic bit [31:0] backing_word(input bit [31:0] address);
    bit [31:0] result;
    result=0;
    for(int b=0;b<4;b++) begin
      if(address<REF_MEM_BYTES-3) result[8*b +: 8]=memory[address+32'(b)];
      else if(is_device(address)) result[8*b +: 8]=device_memory[address-32'h10000000+32'(b)];
    end
    return result;
  endfunction
  assign i_req_ready=rst_n&&!i_pending&&(!random_stalls||i_rng[1:0]!=0);
  assign d_req_ready=rst_n&&!d_pending&&(!random_stalls||d_rng[1:0]!=0);
  assign i_rsp_valid=rst_n&&i_pending&&i_delay==0;
  assign d_rsp_valid=rst_n&&d_pending&&d_delay==0;
  assign i_rsp_rdata=i_saved_data;
  assign d_rsp_rdata=d_saved_data;
  assign i_rsp_error=i_saved_error;
  assign d_rsp_error=d_saved_error;

  /* verilator lint_off BLKSEQ */
  always @(posedge clk or negedge rst_n) begin : endpoints
    bit owned_line;
    if(!rst_n) begin
      i_pending<=0;d_pending<=0;i_delay<=0;d_delay<=0;
      i_saved_addr<=0;i_saved_data<=0;i_saved_error<=0;
      d_saved_addr<=0;d_saved_data<=0;d_saved_wdata<=0;d_saved_mask<=0;
      d_saved_error<=0;d_saved_write<=0;
      held_i<=0;held_d<=0;held_i_addr<=0;held_d_payload<=0;
      i_requests<=0;d_reads<=0;d_writes<=0;io_reads<=0;io_writes<=0;writeback_checks<=0;denied_bus_requests<=0;
    end else begin
      i_rng<=random_next(i_rng);d_rng<=random_next(d_rng);
      if(held_i&&(!i_req_valid||i_req_addr!==held_i_addr)) $fatal(1,"CPU04_IF_OWNER %s",test_name);
      if(held_d&&(!d_req_valid||{d_req_write,d_req_wstrb,d_req_addr,d_req_wdata}!==held_d_payload))
        $fatal(1,"CPU04_DATA_OWNER %s",test_name);
      held_i<=i_req_valid&&!i_req_ready;held_i_addr<=i_req_addr;
      held_d<=d_req_valid&&!d_req_ready;held_d_payload<={d_req_write,d_req_wstrb,d_req_addr,d_req_wdata};
      if(held_i||held_d) total_held<=total_held+1;
      if(debug_data.m_busy) total_m_busy<=total_m_busy+1;
      if(debug_data.icache.busy||debug_data.dcache.busy) total_cache_busy<=total_cache_busy+1;
      if(i_pending&&i_delay!=0)i_delay<=i_delay-1;
      if(d_pending&&d_delay!=0)d_delay<=d_delay-1;
      if(i_rsp_valid&&i_rsp_ready)begin
        if(i_saved_addr[1:0]!=0)$fatal(1,"CPU04 response lost aligned fetch ownership %08h",i_saved_addr);
        i_pending<=0;
      end
      if(d_rsp_valid&&d_rsp_ready) begin
        if(d_saved_write&&!d_saved_error) begin
          for(int b=0;b<4;b++) if(d_saved_mask[b]) begin
            if(d_saved_addr<REF_MEM_BYTES-3) begin
              memory[d_saved_addr+32'(b)]<=d_saved_wdata[8*b +: 8];
              dirty_bytes[d_saved_addr+32'(b)]<=0;
            end else if(is_device(d_saved_addr))
              device_memory[d_saved_addr-32'h10000000+32'(b)]<=d_saved_wdata[8*b +: 8];
          end
        end
        d_pending<=0;
      end
      if(i_req_valid&&i_req_ready) begin
        if(i_req_addr[1:0]!=0||is_device(i_req_addr))$fatal(1,"CPU04 forbidden instruction bus read");
        i_pending<=1;i_saved_addr<=i_req_addr;i_saved_data<=backing_word(i_req_addr);
        i_saved_error<=i_req_addr>REF_MEM_BYTES-4||(fail_i&&i_req_addr==fail_i_addr);
        i_delay<=random_stalls?(i_rng>>8)%(max_delay+1):0;i_requests<=i_requests+1;
      end
      if(d_req_valid&&d_req_ready) begin
        if(d_req_addr[1:0]!=0)$fatal(1,"CPU04 unaligned bus beat");
        if(deny_watch && d_req_addr==deny_address) denied_bus_requests<=denied_bus_requests+1;
        if(is_device(d_req_addr)) begin
          if(d_req_write)io_writes<=io_writes+1;else io_reads<=io_reads+1;
        end else if(d_req_write&&d_req_addr<REF_MEM_BYTES-3) begin
          // Dirty ownership is architectural: the backing agent cannot invent
          // a cache victim or accept a value not produced by an older store.
          if(d_req_addr[3:0]==0)begin
            owned_line=0;
            for(int b=0;b<16;b++)owned_line|=dirty_bytes[d_req_addr+32'(b)];
            if(!owned_line)$fatal(1,"CPU04_DIRTY_OWNER writeback has no retired dirty owner");
          end
          for(int b=0;b<4;b++) if(d_req_wstrb[b])
            if(d_req_wdata[8*b +: 8]!==reference.get_byte(d_req_addr+32'(b)))
              $fatal(1,"CPU04_DIRTY_OWNER wrong victim/data %s addr=%08h lane=%0d got=%02h expected=%02h",test_name,d_req_addr,b,d_req_wdata[8*b +: 8],reference.get_byte(d_req_addr+32'(b)));
          writeback_checks<=writeback_checks+1;total_writeback_checks<=total_writeback_checks+1;
        end
        d_pending<=1;d_saved_addr<=d_req_addr;d_saved_data<=backing_word(d_req_addr);
        d_saved_wdata<=d_req_wdata;d_saved_mask<=d_req_wstrb;d_saved_write<=d_req_write;
        d_saved_error<=(!is_device(d_req_addr)&&d_req_addr>REF_MEM_BYTES-4)||
          (fail_d&&d_req_addr==fail_d_addr&&(!fail_d_write_only||d_req_write));
        d_delay<=random_stalls?(d_rng>>8)%(max_delay+1):0;
        if(d_req_write)d_writes<=d_writes+1;else d_reads<=d_reads+1;
      end
    end
  end
  /* verilator lint_on BLKSEQ */

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic bit [31:0] enc_i(input int imm,rs1,f3,rd,input bit [6:0] opcode=7'h13);
    return {12'(imm),5'(rs1),3'(f3),5'(rd),opcode};
  endfunction
  function automatic bit [31:0] enc_r(input int f7,rs2,rs1,f3,rd);
    return {7'(f7),5'(rs2),5'(rs1),3'(f3),5'(rd),7'h33};
  endfunction
  function automatic bit [31:0] enc_s(input int imm,rs2,rs1,f3);
    bit [11:0] k;k=12'(imm);return {k[11:5],5'(rs2),5'(rs1),3'(f3),k[4:0],7'h23};
  endfunction
  function automatic bit [31:0] enc_b(input int imm,rs2,rs1,f3);
    bit [12:0] k;k=13'(imm);return {k[12],k[10:5],5'(rs2),5'(rs1),3'(f3),k[4:1],k[11],7'h63};
  endfunction
  function automatic bit [31:0] enc_j(input int imm,rd);
    bit [20:0] k;k=21'(imm);return {k[20],k[10:1],k[11],k[19:12],5'(rd),7'h6f};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  task automatic put_word(input int unsigned address,input bit [31:0] value);
    reference.put_word(address,value);
    for(int b=0;b<4;b++)memory[address+32'(b)]=value[8*b +: 8];
  endtask
  task automatic emit(input bit [31:0] instruction);
    put_word(program_end,instruction);program_end+=4;
  endtask
  task automatic emit_half(input bit [15:0] instruction);
    reference.put_half(program_end,instruction);
    memory[program_end]=instruction[7:0];memory[program_end+1]=instruction[15:8];program_end+=2;
  endtask
  task automatic li(input int rd,input bit [31:0] value);
    /* verilator lint_off UNUSEDSIGNAL */
    bit [31:0] upper;upper=value+32'h800;
    /* verilator lint_on UNUSEDSIGNAL */
    emit({upper[31:12],5'(rd),7'h37});emit(enc_i(int'(value[11:0]),rd,0,rd));
  endtask
  task automatic finish_program();
    emit(32'h0000100f);stop_pc=program_end;emit(enc_j(0,0));check_flushed=1;
  endtask
  task automatic begin_test(input string name,input int unsigned id=0);
    @(negedge clk);rst_n=0;repeat(2)@(negedge clk);
    reference.reset_state();terminal_trace='0;
    foreach(memory[i])begin memory[i]=0;reference.memory[i]=0;dirty_bytes[i]=0;end
    foreach(device_memory[i])begin device_memory[i]=0;reference.device_memory[i]=0;end
    test_name=name;scenario=id;program_end=0;
    stop_pc=32'hffffffff;irq_on_m_busy=0;inject_irqs=0;irq_injected=0;
    irq_software=0;irq_timer=0;irq_external=0;
    debug_halt=0;debug_resume=0;debug_step=0;deny_watch=0;deny_address=0;
    fail_i=0;fail_d=0;fail_d_write_only=0;fail_i_addr=0;fail_d_addr=0;
    fault_pc=0;fault_tval=0;fault_kind=0;check_flushed=0;
  endtask
  // Inputs are generated by this bench. Cycle/time expectations advance on
  // physical clock edges and never copy a DUT counter or CSR result.
  /* verilator lint_off BLKSEQ */
  always @(posedge clk) begin
    if(!rst_n)begin time_value<=0;sampled_interrupt<=0;end
    else begin
      reference.tick(time_value,irq_software,irq_timer,irq_external);
      time_value<=time_value+1;
      sampled_interrupt<=control_data.trap_valid&&control_data.trap_interrupt;
    end
  end
  /* verilator lint_on BLKSEQ */
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic bit [31:0] enc_csr(input bit [11:0] number,input int f3,rd,rs);
    return {number,5'(rs),3'(f3),5'(rd),7'h73};
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */
  task automatic write_csr(input bit [11:0] number,input bit [31:0] value);
    li(31,value);emit(enc_csr(number,1,0,31));
  endtask
  task automatic permit_all();
    write_csr(12'h3b0,32'h3fffffff);write_csr(12'h3a0,32'h0000001f);
  endtask
  task automatic install_stop_handler(input bit vector_mode=0);
    write_csr(12'h305,vector_mode?32'h1001:32'h1000);
    put_word(32'h1000,32'h0000100f);put_word(32'h1004,enc_j(0,0));
    stop_pc=32'h1004;check_flushed=1;
  endtask
  task automatic user_entry(input bit [31:0] address,input bit [31:0] status=0);
    write_csr(12'h341,address);write_csr(12'h300,status);emit(32'h30200073);
  endtask
  task automatic compare_event();
    cpu01_retire_t expected,observed;
    if(!trace_data.valid)return;
    observed=trace_data;
    if(sampled_interrupt)expected=reference.interrupt_event();
    else expected=reference.step(fault_kind==1&&reference.pc==fault_pc,
              fault_kind==2&&reference.pc==fault_pc,fault_kind==1?fault_tval:32'hffffffff);
    if(mutate_trace&&!mutation_done&&observed.rd_we)begin
      observed.rd_wdata^=1;mutation_done=1;$display("MUTATION_TRIGGERED CPU04 retirement-data checker");
    end
    if(observed!==expected)begin
      $display("expected %p",expected);$display("observed %p",observed);
      $fatal(1,"CPU04_DIFF %s event=%0d pc=%08h insn=%08h expectedpc=%08h",test_name,comparisons,observed.pc,observed.insn,expected.pc);
    end
    comparisons++;
    if(expected.trap)begin
      terminal_trace=expected;
      if(trap_pc!==expected.pc||trap_cause!==expected.cause||trap_value!==expected.tval)
        $fatal(1,"CPU04 trap sideband mismatch");
    end else begin
      if(expected.insn[1:0]!=3)compressed_events++;
      else begin full_events++;if(expected.pc[3:0]==14)split_events++;end
      if(expected.mem_wmask!=0&&expected.mem_addr<REF_MEM_BYTES)
        for(int b=0;b<4;b++)if(expected.mem_wmask[b])dirty_bytes[(expected.mem_addr&32'hfffffffc)+32'(b)]=1;
    end
  endtask
  task automatic observe_cycle();
    @(negedge clk);compare_event();
    if(csr_data!==reference.arch)begin
      $display("expected CSR %p",reference.arch);$display("observed CSR %p",csr_data);
      $fatal(1,"CPU04_CSR_STATE %s atpc=%08h",test_name,reference.pc);
    end
    if(sampled_interrupt)begin irq_software=0;irq_timer=0;irq_external=0;end
    if(irq_on_m_busy&&!irq_injected&&debug_data.m_busy)begin
      irq_software=inject_irqs[0];irq_timer=inject_irqs[1];irq_external=inject_irqs[2];irq_injected=1;
    end
  endtask
  task automatic finish_checks();
    if(!control_data.debug_halted||!halted)$fatal(1,"CPU04 debug boundary was not reached");
    if(instret!==reference.arch.minstret||cycles!==reference.arch.mcycle)$fatal(1,"CPU04 public counter mismatch");
    if(check_flushed)foreach(memory[i])
      if(memory[i]!==reference.memory[i])$fatal(1,"CPU04 backing mismatch after FENCE.I byte=%08h",i);
    if(deny_watch&&denied_bus_requests!=0)$fatal(1,"CPU04_PMP_BUS_DENIAL forbidden address reached fabric");
    tests++;if(scenario!=0)scenario_hits[scenario]++;
    $display("PASS %-45s CPU04-V%03d order=%0d cycles=%0d trap=%08h pmp_bus=%0d",test_name,scenario,reference.order,cycles,trap_cause,denied_bus_requests);
  endtask
  task automatic run_active(input int unsigned timeout_cycles=100000);
    bit reached;
    reached=0;
    for(int unsigned n=0;n<timeout_cycles;n++)begin
      observe_cycle();
      if(trace_data.valid&&!trace_data.trap&&trace_data.pc==stop_pc)begin debug_halt=1;reached=1;end
      if(reached&&control_data.debug_halted)begin finish_checks();return;end
    end
    $fatal(1,"CPU04 watchdog %s pc=%08h debug=%p csr=%p",test_name,reference.pc,debug_data,csr_data);
  endtask
  task automatic run_test();
    @(negedge clk);rst_n=1;run_active();
  endtask

  initial begin : b2suite
    int cells,ticks,before_irqs,before_sync,forms[6];logic[11:0] addresses[15];
    bit[31:0] values[4],at_pc,main_resume,outer_resume;bit must_trap,can_write,irq_allowed;
    clk=0;rst_n=0;time_value=0;sampled_interrupt=0;reference=new();tests=0;comparisons=0;
    total_writeback_checks=0;total_held=0;total_m_busy=0;total_cache_busy=0;
    compressed_events=0;full_events=0;split_events=0;debug_stops=0;debug_steps=0;reset_cases=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");cells=0;
    foreach(scenario_hits[i])scenario_hits[i]=0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))random_stalls=0;
    i_rng=(seed^32'h1234567)|1;d_rng=(seed^32'h87654321)|1;
    forms='{1,2,3,5,6,7};addresses='{12'h340,12'h300,12'h304,12'h305,12'h306,12'h320,12'h341,12'h342,12'h343,12'h301,12'h310,12'hc00,12'hf11,12'hf13,12'h7ff};
    values='{32'h0,32'h1,32'hffffffff,32'ha55a5aa5};
    for(int form=0;form<6;form++)for(int suppress=0;suppress<4;suppress++)for(int kind=0;kind<15;kind++)
      for(int value_class=0;value_class<4;value_class++)for(int mode=0;mode<2;mode++)begin
        begin_test("CSR_full_form_suppression_type_value_matrix",1);
        permit_all();install_stop_handler();write_csr(12'h306,7);
        // Keep interrupt sources deasserted. Vary old RW state independently
        // of the tested operand, including zero-valued non-x0 register sources.
        write_csr(12'h340,values[value_class]);li(1,values[value_class]);
        if(mode==1)begin user_entry(32'h200);program_end=32'h200;end
        at_pc=program_end;
        emit(enc_csr(addresses[kind],forms[form],suppress[0]?0:2,
          suppress[1]?0:(form<3?1:(value_class==0?0:value_class==1?1:value_class==2?31:16))));
        can_write=(form==0||form==3)||!(suppress[1]||(form>=3&&value_class==0));
        must_trap=kind==14||(mode==1&&kind!=11)||(can_write&&kind inside{11,12,13});
        if(!must_trap)finish_program();
        before_sync=int'(reference.sync_traps);run_test();
        if(must_trap)begin
          if(reference.sync_traps!=32'(before_sync+1)||terminal_trace.pc!=at_pc||terminal_trace.cause!=2)
            $fatal(1,"CPU04_B2_CSR exact illegal access and instruction identity");
        end else if(reference.sync_traps!=32'(before_sync))$fatal(1,"CPU04_B2_CSR legal access trapped");
        $display("B2_CELL group=csr key=%0d/%0d/%0d/%0d/%0d",form,suppress,kind,value_class,mode);cells++;
      end
    for(int previous=0;previous<4;previous++)for(int enable=0;enable<4;enable++)for(int return_kind=0;return_kind<3;return_kind++)if(return_kind!=2||(previous==0&&enable<2))begin
      begin_test("MRET_stack_nested_and_illegal_matrix",3);permit_all();install_stop_handler();
      if(return_kind==2)begin
        user_entry(32'h200,32'(enable&1)*128);put_word(32'h200,32'h30200073);
        run_test();if(terminal_trace.pc!=32'h200||terminal_trace.cause!=2)$fatal(1,"CPU04_B2_RETURN illegal U MRET");
      end else if(return_kind==0)begin
        write_csr(12'h341,32'h200);write_csr(12'h300,(32'(previous)<<11)|(32'(enable&1)<<3)|(32'(enable>>1)<<7)|32'h20000);
        emit(32'h30200073);program_end=32'h200;emit(enc_i(41,0,0,5));finish_program();run_test();
        if(reference.arch.privilege!=(previous==3?3:0)||reference.arch.mstatus[3]!=1'(enable>>1)||
          reference.arch.mstatus[7]!=1||reference.arch.mstatus[12:11]!=0||
          reference.arch.mstatus[17]!=(previous==3))$fatal(1,"CPU04_B2_RETURN valid WARL stack transition");
      end else begin
        write_csr(12'h300,(32'(previous)<<11)|(32'(enable&1)<<3)|(32'(enable>>1)<<7));
        emit(32'h00000073);main_resume=program_end;finish_program();
        program_end=32'h1000;emit(enc_csr(12'h341,2,20,0));emit(enc_csr(12'h300,2,21,0));
        write_csr(12'h305,32'h1100);emit(32'h00000073);outer_resume=program_end;
        emit(enc_i(4,20,0,20));emit(enc_csr(12'h341,1,0,20));emit(enc_csr(12'h300,1,0,21));emit(32'h30200073);
        program_end=32'h1100;write_csr(12'h341,outer_resume);write_csr(12'h305,32'h1000);emit(32'h30200073);
        run_test();if(reference.arch.mepc!=main_resume||reference.arch.privilege!=3||reference.arch.mstatus[3]!=1'(enable&1))
          $fatal(1,"CPU04_B2_RETURN nested software restore");
      end
      $display("B2_CELL group=return key=%0d/%0d/%0d",previous,enable,return_kind);cells++;
    end
    for(int source=0;source<7;source++)for(int local_enable=0;local_enable<8;local_enable++)
      for(int global_enable=0;global_enable<2;global_enable++)for(int mode=0;mode<2;mode++)for(int sync=0;sync<2;sync++)begin
        begin_test("interrupt_enable_privilege_and_fault_matrix",6);permit_all();install_stop_handler();
        write_csr(12'h304,(32'(local_enable&1)<<3)|(32'((local_enable>>1)&1)<<7)|(32'((local_enable>>2)&1)<<11));
        if(mode==1)begin user_entry(32'h200,32'(global_enable)*128);program_end=32'h200;end
        else write_csr(12'h300,32'(global_enable)*8);
        li(30,32'h8000);put_word(32'h8000,42);at_pc=program_end;
        emit(enc_i(0,30,2,1,7'h03));emit(enc_i(17,0,0,2));
        irq_allowed=((source+1)&local_enable)!=0&&(mode==1||global_enable!=0);
        if(sync==0&&!irq_allowed)finish_program();
        else emit(enc_j(0,0));
        if(sync!=0)begin fault_pc=at_pc;fault_kind=2;fail_d=1;fail_d_addr=32'h8000;end
        before_irqs=int'(reference.interrupt_traps);before_sync=int'(reference.sync_traps);
        @(negedge clk);rst_n=1;ticks=0;
        while(!(d_pending&&d_saved_addr==32'h8000))begin
          observe_cycle();ticks++;if(ticks>20000)$fatal(1,"CPU04_B2_IRQ overlap boundary absent");
        end
        {irq_external,irq_timer,irq_software}=3'(source+1);run_active();
        if(sync!=0)begin
          if(reference.sync_traps!=32'(before_sync+1)||reference.interrupt_traps!=32'(before_irqs)||terminal_trace.cause!=5||terminal_trace.pc!=at_pc||reference.regs[2]!=0)
            $fatal(1,"CPU04_B2_IRQ synchronous fault wins with no younger side effect");
        end else if(irq_allowed)begin
          if(reference.interrupt_traps!=32'(before_irqs+1)||terminal_trace.cause!=(((source+1)&local_enable&4)!=0?32'h8000000b:((source+1)&local_enable&1)!=0?32'h80000003:32'h80000007)||reference.regs[1]!=42)
            $fatal(1,"CPU04_B2_IRQ exact priority and completed older load");
        end else if(reference.interrupt_traps!=32'(before_irqs)||reference.regs[2]!=17)$fatal(1,"CPU04_B2_IRQ disabled interrupt changed progress");
        $display("B2_CELL group=irq key=%0d/%0d/%0d/%0d/%0d",source,local_enable,global_enable,mode,sync);cells++;
      end
    $display("B2_PASS cells=%0d checks=%0d",cells,comparisons);$finish;
  end
endmodule
