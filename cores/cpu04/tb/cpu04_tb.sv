`timescale 1ns/1ps
// Whole-pipeline differential regression. Architectural memory and external
// backing bytes are separate: cache writebacks must possess retired dirty data.
module cpu04_tb;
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

  initial begin : suite
    int unsigned before_traps,before_irqs,before_events,ticks;
    bit [31:0] main_resume,outer_resume;
    bit [31:0] saved_mepc;
    clk=0;rst_n=0;time_value=0;sampled_interrupt=0;
    reference=new();tests=0;comparisons=0;
    total_writeback_checks=0;total_held=0;total_m_busy=0;total_cache_busy=0;
    compressed_events=0;full_events=0;split_events=0;debug_stops=0;debug_steps=0;reset_cases=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");
    foreach(scenario_hits[i])scenario_hits[i]=0;
    if($value$plusargs("SEED=%d",seed))begin end
    if($value$plusargs("MAX_DELAY=%d",max_delay))begin end
    if(max_delay>128)$fatal(1,"MAX_DELAY bounded to128");
    if($test$plusargs("NO_STALLS"))random_stalls=0;
    i_rng=(seed^32'h1234567)|1;d_rng=(seed^32'h87654321)|1;
    if($test$plusargs("VCD"))begin $dumpfile("build/cpu04/cpu04.vcd");$dumpvars(0,cpu04_tb);end
    $display("CPU04 core fixture has driven time/IRQ; SoC companion tests devices UART=%08h timer=%08h GPIO=%08h DMA=%08h",cpu04_pkg::UART_BASE,cpu04_pkg::TIMER_BASE,cpu04_pkg::GPIO_BASE,cpu04_pkg::DMA_BASE);

    begin_test("six_CSR_forms_suppression_alias_and_WARL",1);
    li(1,32'h12345678);emit(enc_csr(12'h340,1,2,1));
    li(3,32'h00ff0000);emit(enc_csr(12'h340,2,4,3));
    emit(enc_csr(12'h340,3,5,3));
    emit(enc_csr(12'h340,5,6,31));emit(enc_csr(12'h340,6,7,4));
    emit(enc_csr(12'h340,7,8,3));
    emit(enc_csr(12'h340,2,9,0));emit(enc_csr(12'h340,3,10,0));
    emit(enc_csr(12'h340,6,11,0));emit(enc_csr(12'h340,7,12,0));
    emit(enc_csr(12'h340,1,1,1)); // rd aliases source: source is old register.
    write_csr(12'h301,0);emit(enc_csr(12'h301,2,13,0));
    write_csr(12'h300,32'hffffffff);emit(enc_csr(12'h300,2,14,0));
    write_csr(12'h300,32'h800);emit(enc_csr(12'h300,2,15,0));
    write_csr(12'h305,32'h1237);emit(enc_csr(12'h305,2,16,0));
    write_csr(12'h341,32'habcd);emit(enc_csr(12'h341,2,17,0));
    write_csr(12'h310,32'hffffffff);emit(enc_csr(12'h310,2,18,0));
    finish_program();run_test();
    if(reference.regs[13]!=32'h40101104||reference.regs[15]!=0||
       reference.regs[16]!=32'h1234||reference.regs[17]!=32'habcc||reference.regs[18]!=0)
      $fatal(1,"CPU04 hand-calculated WARL mismatch");

    begin_test("counter_reads_writes_rollover_and_inhibition",1);
    write_csr(12'h320,5);write_csr(12'hb80,32'h76543210);write_csr(12'hb00,32'hfffffffe);
    write_csr(12'hb82,32'h12345678);write_csr(12'hb02,32'hfffffffe);
    emit(enc_csr(12'hc00,2,1,0));emit(enc_csr(12'hc80,2,2,0));
    emit(enc_csr(12'hc02,2,3,0));emit(enc_csr(12'hc82,2,4,0));
    emit(enc_csr(12'hc01,2,5,0));emit(enc_csr(12'hc81,2,6,0));
    write_csr(12'h320,0);emit(enc_csr(12'hc00,2,7,0));emit(enc_csr(12'hc80,2,8,0));
    emit(enc_csr(12'hc02,2,9,0));emit(enc_csr(12'hc82,2,10,0));
    finish_program();run_test();
    if(reference.regs[1]!=32'hfffffffe||reference.regs[2]!=32'h76543210||
       reference.regs[3]!=32'hfffffffe||reference.regs[4]!=32'h12345678||
       reference.regs[8]!=32'h76543211||reference.regs[10]!=32'h12345679)
      $fatal(1,"CPU04 counter carry or inhibit mismatch");

    for(int bad=0;bad<4;bad++)begin
      begin_test($sformatf("illegal_CSR_write_or_address_%0d",bad),1);install_stop_handler();
      li(1,0);
      case(bad)
        0:emit(enc_csr(12'h7ff,2,2,0));
        1:emit(enc_csr(12'hc00,1,0,0)); // Suppressed read still illegal RO write.
        2:emit(enc_csr(12'hc00,2,2,1)); // Nonzero source register requests write even value0.
        default:emit(enc_csr(12'hc00,6,0,1));
      endcase
      run_test();if(trap_cause!=2)$fatal(1,"Illegal CSR did not trap");
    end

    for(int fault=0;fault<9;fault++)begin
      begin_test($sformatf("precise_M_fault_older_store_younger_kill_%0d",fault),2);
      install_stop_handler();li(30,32'h8000);li(1,32'hcafebabe);
      emit(enc_s(0,1,30,2));
      case(fault)
        0:emit(32'h00000073);
        1:emit(32'h00100073);
        2:emit(32'hffffffff);
        3:emit(enc_i(1,30,1,2,7'h03));
        4:emit(enc_s(1,1,30,1));
        5:begin
          fault_kind=2;fault_pc=program_end;fail_d=1;fail_d_addr=32'h8400;
          emit(enc_i(1024,30,2,2,7'h03));
        end
        6:begin
          fault_kind=2;fault_pc=program_end;fail_d=1;fail_d_addr=32'h8400;
          emit(enc_s(1024,1,30,2));
        end
        7:begin
          li(29,32'h200);fault_kind=1;fault_pc=32'h200;fault_tval=32'h200;
          fail_i=1;fail_i_addr=32'h200;emit(enc_i(0,29,0,0,7'h67));
        end
        default:emit_half(16'h9002);
      endcase
      emit(enc_s(4,1,30,2));run_test();
      if(reference.get_word(32'h8000)!=32'hcafebabe||reference.get_word(32'h8004)!=0)
        $fatal(1,"Precise trap lost older write or allowed younger store");
    end

    begin_test("MRET_to_U_ECALL_handler_resume_and_IMC",3);
    permit_all();write_csr(12'h305,32'h1000);user_entry(32'h200,32'h80);
    program_end=32'h200;li(1,21);li(2,2);emit(enc_r(1,2,1,0,3));emit_half(16'h0185);
    emit(32'h00000073);emit(enc_i(1,3,0,4));finish_program();
    put_word(32'h1000,enc_csr(12'h341,2,20,0));put_word(32'h1004,enc_i(4,20,0,20));
    put_word(32'h1008,enc_csr(12'h341,1,0,20));put_word(32'h100c,32'h30200073);
    run_test();if(reference.regs[3]!=43||reference.regs[4]!=44||reference.arch.privilege!=0)
      $fatal(1,"MRET user execution/resume differs");

    for(int bad=0;bad<4;bad++)begin
      begin_test($sformatf("U_privileged_instruction_or_counter_denial_%0d",bad),3);
      permit_all();install_stop_handler();user_entry(32'h200,bad==2?32'h200000:0);
      case(bad)
        0:put_word(32'h200,32'h30200073);
        1:put_word(32'h200,enc_csr(12'h340,2,1,0));
        2:put_word(32'h200,32'h10500073);
        default:put_word(32'h200,enc_csr(12'hc00,2,1,0));
      endcase
      run_test();if(trap_cause!=2||reference.arch.mstatus[12:11]!=0)$fatal(1,"U illegal trap state differs");
    end
    begin_test("U_allowed_counter_access_and_MPRV_restore",3);
    permit_all();write_csr(12'h306,7);user_entry(32'h200,32'h20080);
    program_end=32'h200;emit(enc_csr(12'hc00,2,1,0));emit(enc_csr(12'hc01,2,2,0));
    emit(enc_csr(12'hc02,2,3,0));finish_program();run_test();
    if(reference.arch.mstatus[17]||reference.arch.mstatus[12:11]!=0)$fatal(1,"MRET failed to clear MPRV/MPP");

    begin_test("nested_M_traps_software_saves_and_restores_stack",3);
    write_csr(12'h305,32'h1000);emit(32'h00000073);main_resume=program_end;finish_program();
    program_end=32'h1000;emit(enc_csr(12'h341,2,20,0));emit(enc_csr(12'h300,2,21,0));
    write_csr(12'h305,32'h1100);emit(32'h00000073);outer_resume=program_end;
    emit(enc_i(4,20,0,20));emit(enc_csr(12'h341,1,0,20));emit(enc_csr(12'h300,1,0,21));
    emit(32'h30200073);
    program_end=32'h1100;write_csr(12'h341,outer_resume);write_csr(12'h305,32'h1000);
    emit(32'h30200073);run_test();
    if(reference.arch.mepc!=main_resume||reference.arch.privilege!=3)$fatal(1,"Nested trap software stack failed");

    for(int mode=0;mode<3;mode++)begin
      begin_test($sformatf("U_PMP_ranges_byte_half_word_mode_%0d",mode),4);
      install_stop_handler();
      // Entry0 executable code [0,8000); entry1 independently chosen data region.
      write_csr(12'h3b0,32'h2000);
      case(mode)
        0:begin write_csr(12'h3b1,32'h2001);write_csr(12'h3a0,32'h0000090d);end // TOR data [8000,8004).
        1:begin write_csr(12'h3b1,32'h2000);write_csr(12'h3a0,32'h0000110d);end // NA4.
        default:begin write_csr(12'h3b1,32'h2000);write_csr(12'h3a0,32'h0000190d);end // NAPOT8.
      endcase
      user_entry(32'h200);program_end=32'h200;li(30,32'h8000);
      put_word(32'h8000,32'h807f80ff);
      emit(enc_i(3,30,4,1,7'h03));emit(enc_i(2,30,5,2,7'h03));emit(enc_i(0,30,2,3,7'h03));
      emit(enc_i(mode==2?8:4,30,0,4,7'h03));
      run_test();if(trap_cause!=5||reference.regs[1]!=32'h80||reference.regs[2]!=32'h807f)
        $fatal(1,"PMP range width or boundary result differs");
    end

    begin_test("PMP_full_instruction_cross_entry_denial",4);
    install_stop_handler();write_csr(12'h3b0,32'h84);write_csr(12'h3a0,32'h0d);
    user_entry(32'h20e);put_word(32'h20e,enc_i(1,0,0,1));run_test();
    if(trap_cause!=1||trap_pc!=32'h20e||trap_value!=32'h210)$fatal(1,"PMP split fetch attribution differs");

    for(int locked=0;locked<2;locked++)begin
      begin_test($sformatf("PMP_cache_primed_then_deny_lock_%0d",locked),5);
      install_stop_handler();li(30,32'h8000);put_word(32'h8000,32'h12345678);
      emit(enc_i(0,30,2,1,7'h03));
      write_csr(12'h3b0,32'h2000);write_csr(12'h3b1,32'h3fffffff);
      write_csr(12'h3a0,locked!=0?32'h00001f90:32'h00001f10);
      if(locked!=0)emit(enc_i(0,30,2,2,7'h03));
      else begin user_entry(32'h200);put_word(32'h200,enc_i(0,30,2,2,7'h03));end
      run_test();if(trap_cause!=5||reference.regs[2]!=0)$fatal(1,"PMP denial was bypassed after priming cache");
    end
    begin_test("PMP_first_match_and_locked_TOR_predecessor",5);
    install_stop_handler();write_csr(12'h3b0,32'h2000);write_csr(12'h3b1,32'h2400);
    write_csr(12'h3a0,32'h00008800);write_csr(12'h3b0,0);write_csr(12'h3b1,0);
    write_csr(12'h3a0,0);emit(enc_csr(12'h3b0,2,1,0));emit(enc_csr(12'h3b1,2,2,0));
    emit(enc_csr(12'h3a0,2,3,0));li(30,32'h8000);emit(enc_i(0,30,2,4,7'h03));
    deny_watch=1;deny_address=32'h8000;run_test();
    if(reference.regs[1]!=32'h2000||reference.regs[2]!=32'h2400||reference.regs[3]!=32'h8800)
      $fatal(1,"PMP lock predecessor mutation was accepted");
    begin_test("PMP_denied_MMIO_store_never_issues",5);
    install_stop_handler();write_csr(12'h3b0,32'h4000000);write_csr(12'h3a0,32'h90);
    li(30,32'h10000000);li(1,42);emit(enc_s(0,1,30,2));
    deny_watch=1;deny_address=32'h10000000;run_test();
    if(io_writes!=0||trap_cause!=7)$fatal(1,"Denied device write had an effect");

    for(int irq_case=0;irq_case<4;irq_case++)begin
      begin_test($sformatf("precise_interrupt_during_DIV_priority_%0d",irq_case),6);
      write_csr(12'h305,32'h1001);write_csr(12'h304,32'h888);write_csr(12'h300,8);
      li(1,32'h80000000);li(2,3);emit(enc_r(1,2,1,4,3));emit(enc_i(1,3,0,4));
      emit(enc_j(0,0));
      put_word(32'h100c,enc_j(32'h1100-32'h100c,0));
      put_word(32'h101c,enc_j(32'h1100-32'h101c,0));
      put_word(32'h102c,enc_j(32'h1100-32'h102c,0));
      put_word(32'h1100,32'h0000100f);put_word(32'h1104,enc_j(0,0));
      stop_pc=32'h1104;check_flushed=1;irq_on_m_busy=1;
      case(irq_case)0:inject_irqs=1;1:inject_irqs=2;2:inject_irqs=4;default:inject_irqs=7;endcase
      before_irqs=reference.interrupt_traps;run_test();
      if(!irq_injected||reference.interrupt_traps!=before_irqs+1||reference.regs[3]!=32'hd5555556)
        $fatal(1,"Interrupt did not preserve long-latency retirement");
      if(irq_case==3&&trap_cause!=32'h8000000b)$fatal(1,"Interrupt priority differs");
    end
    begin_test("pending_disabled_interrupt_does_not_preempt_M",6);
    write_csr(12'h304,32'h888);li(1,100);li(2,3);emit(enc_r(1,2,1,4,3));finish_program();
    irq_on_m_busy=1;inject_irqs=7;before_irqs=reference.interrupt_traps;run_test();
    if(reference.interrupt_traps!=before_irqs)$fatal(1,"MIE-off machine instruction was preempted");

    begin_test("pending_IRQ_rechecked_after_older_CSR_disables_MIE",6);
    write_csr(12'h304,32'h888);write_csr(12'h300,8);
    write_csr(12'h300,0);emit(enc_i(42,0,0,5));finish_program();
    before_irqs=reference.interrupt_traps;
    @(negedge clk);rst_n=1;ticks=0;
    while(!(control_data.csr_valid&&control_data.csr_addr==12'h300&&control_data.csr_source==0))begin
      observe_cycle();ticks++;if(ticks>20000)$fatal(1,"CSR-disable arrival phase absent");
    end
    irq_external=1;run_active();
    if(reference.interrupt_traps!=before_irqs||reference.regs[5]!=42)
      $fatal(1,"Pending interrupt used a stale enable after the older CSR retired");

    begin_test("older_synchronous_load_fault_wins_over_pending_IRQ",6);
    install_stop_handler();write_csr(12'h304,32'h888);write_csr(12'h300,8);
    li(30,32'h8000);fault_pc=program_end;fault_kind=2;
    fail_d=1;fail_d_addr=32'h8000;emit(enc_i(0,30,2,1,7'h03));
    emit(enc_i(42,0,0,2));before_irqs=reference.interrupt_traps;
    @(negedge clk);rst_n=1;ticks=0;
    while(!(d_pending&&d_saved_addr==32'h8000))begin
      observe_cycle();ticks++;if(ticks>20000)$fatal(1,"Fault/IRQ overlap phase absent");
    end
    irq_external=1;run_active();
    if(reference.interrupt_traps!=before_irqs||trap_cause!=5||reference.regs[2]!=0)
      $fatal(1,"IRQ bypassed an older synchronous fault");

    begin_test("WFI_wakes_with_local_enable_and_global_MIE_off",6);
    write_csr(12'h304,8);emit(32'h10500073);emit(enc_i(42,0,0,5));finish_program();
    before_irqs=reference.interrupt_traps;
    @(negedge clk);rst_n=1;ticks=0;
    while(!sleeping)begin observe_cycle();ticks++;if(ticks>20000)$fatal(1,"WFI never slept");end
    repeat(4)begin observe_cycle();if(trace_data.valid)$fatal(1,"Sleeping CPU retired an instruction");end
    irq_software=1;run_active();
    if(reference.interrupt_traps!=before_irqs||reference.regs[5]!=42||sleeping)
      $fatal(1,"WFI wake without globally enabled interrupt failed");

    begin_test("U_WFI_interrupt_ignores_machine_global_MIE",6);
    permit_all();install_stop_handler();write_csr(12'h304,8);user_entry(32'h200);
    put_word(32'h200,32'h10500073);put_word(32'h204,enc_i(42,0,0,5));
    before_irqs=reference.interrupt_traps;
    @(negedge clk);rst_n=1;ticks=0;
    while(!sleeping)begin observe_cycle();ticks++;if(ticks>20000)$fatal(1,"User WFI never slept");end
    irq_software=1;run_active();
    if(reference.interrupt_traps!=before_irqs+1||trap_cause!=32'h80000003||reference.regs[5]!=0)
      $fatal(1,"User interrupt eligibility depended on machine MIE");

    begin_test("debug_halt_DIV_boundary_step_resume",11);
    li(1,32'h80000000);li(2,3);emit(enc_r(1,2,1,4,3));
    for(int n=0;n<12;n++)emit(enc_i(1,10,0,10));finish_program();
    @(negedge clk);rst_n=1;ticks=0;
    while(!debug_data.m_busy)begin observe_cycle();ticks++;if(ticks>10000)$fatal(1,"Debug busy phase absent");end
    debug_halt=1;
    while(!control_data.debug_halted)begin observe_cycle();ticks++;if(ticks>20000)$fatal(1,"Debug halt did not complete");end
    debug_stops++;before_events=comparisons;saved_mepc=reference.pc;
    repeat(4)begin observe_cycle();if(trace_data.valid||reference.pc!=saved_mepc)$fatal(1,"Halted CPU executed work");end
    debug_halt=0;debug_step=1;observe_cycle();debug_step=0;
    ticks=0;
    while(!control_data.debug_halted)begin observe_cycle();ticks++;if(ticks>10000)$fatal(1,"Single step never halted");end
    if(comparisons!=before_events+1)$fatal(1,"Debug single step retired wrong number of instructions");
    debug_steps++;debug_resume=1;observe_cycle();debug_resume=0;run_active();
    if(reference.regs[10]!=12)$fatal(1,"Debug resume lost instructions");

    for(int reset_kind=0;reset_kind<2;reset_kind++)begin
      begin_test($sformatf("reset_active_setup_%0d",reset_kind));
      li(1,32'h80000000);li(2,3);li(30,32'h8000);
      emit(enc_r(1,2,1,4,3));emit(enc_i(0,30,2,4,7'h03));finish_program();
      @(negedge clk);rst_n=1;ticks=0;
      while(!((reset_kind==0&&debug_data.m_busy)||(reset_kind==1&&debug_data.dcache.refill&&d_pending)))begin
        observe_cycle();ticks++;if(ticks>10000)$fatal(1,"Reset condition not reached");
      end
      begin_test($sformatf("cold_reset_recovery_%0d",reset_kind),12);
      li(1,77);emit(enc_csr(12'h340,2,2,0));finish_program();run_test();reset_cases++;
      if(reference.regs[1]!=77||reference.regs[2]!=0||reference.arch.privilege!=3)
        $fatal(1,"Cold reset retained old architectural state");
    end

    for(int form=0;form<6;form++)begin
      if(reference.csr_form_hits[form]==0)$fatal(1,"Missing CSR instruction form%0d",form);
      $display("COVER CPU04-CSR%0d %0d",form,reference.csr_form_hits[form]);
    end
    for(int id=1;id<=12;id++)if(id<=6||id>=11)begin
      if(scenario_hits[id]==0)$fatal(1,"Missing CPU04-V%03d",id);
      $display("COVER CPU04-V%03d %0d",id,scenario_hits[id]);
    end
    before_traps=reference.sync_traps;
    if(before_traps==0||reference.interrupt_traps==0||reference.mret_hits==0||
       reference.pmp_denials[0]==0||reference.pmp_denials[1]==0||reference.pmp_denials[2]==0||
       debug_stops==0||debug_steps==0||reset_cases==0)$fatal(1,"CPU04 non-vacuity gate failed");
    $display("COVER CPU04 mechanisms csr_forms=6/6 sync_traps=%0d interrupt_traps=%0d mret=%0d pmp_fetch=%0d pmp_load=%0d pmp_store=%0d debug_stops=%0d debug_steps=%0d resets=%0d compressed=%0d full=%0d split=%0d wb_words=%0d stalls=%0d m_busy=%0d cache_busy=%0d sleeping=%0b",reference.sync_traps,reference.interrupt_traps,reference.mret_hits,reference.pmp_denials[0],reference.pmp_denials[1],reference.pmp_denials[2],debug_stops,debug_steps,reset_cases,compressed_events,full_events,split_events,total_writeback_checks,total_held,total_m_busy,total_cache_busy,sleeping);
    $display("PASS CPU04 tests=%0d compared_events=%0d csr_forms=6/6 sync_traps=%0d interrupt_traps=%0d pmp_denials=%0d seed=%0d stalls=%0d max_delay=%0d",tests,comparisons,reference.sync_traps,reference.interrupt_traps,reference.pmp_denials[0]+reference.pmp_denials[1]+reference.pmp_denials[2],seed,random_stalls,max_delay);
    $finish;
  end
endmodule
