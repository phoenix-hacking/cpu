`timescale 1ns/1ps
// Whole-pipeline differential regression. Architectural memory and external
// backing bytes are separate: cache writebacks must possess retired dirty data.
module cpu03_tb;
  import cpu01_pkg::*;
  import cpu03_pkg::*;
  import cpu03_ref_pkg::*;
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
  cpu03_reference reference;
  cpu03_core dut(
    .clk_i(clk),.rst_ni(rst_n),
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
  typedef struct packed {bit write;bit [31:0] addr,wdata;bit [3:0] mask;} io_access_t;
  io_access_t planned_io[$];
  bit i_pending,d_pending;
  bit [31:0] i_saved_addr,i_saved_data,d_saved_addr,d_saved_data,d_saved_wdata;
  bit [3:0] d_saved_mask;
  bit i_saved_error,d_saved_error,d_saved_write;
  int unsigned i_delay,d_delay;
  bit [31:0] i_rng,d_rng,program_rng;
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
  int unsigned illegal_cases;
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
    io_access_t expected_io;
    bit owned_line;
    if(!rst_n) begin
      i_pending<=0;d_pending<=0;i_delay<=0;d_delay<=0;
      i_saved_addr<=0;i_saved_data<=0;i_saved_error<=0;
      d_saved_addr<=0;d_saved_data<=0;d_saved_wdata<=0;d_saved_mask<=0;
      d_saved_error<=0;d_saved_write<=0;
      held_i<=0;held_d<=0;held_i_addr<=0;held_d_payload<=0;
      i_requests<=0;d_reads<=0;d_writes<=0;io_reads<=0;io_writes<=0;writeback_checks<=0;
    end else begin
      i_rng<=random_next(i_rng);d_rng<=random_next(d_rng);
      if(held_i&&(!i_req_valid||i_req_addr!==held_i_addr)) $fatal(1,"CPU03_IF_OWNER %s",test_name);
      if(held_d&&(!d_req_valid||{d_req_write,d_req_wstrb,d_req_addr,d_req_wdata}!==held_d_payload))
        $fatal(1,"CPU03_DATA_OWNER %s",test_name);
      held_i<=i_req_valid&&!i_req_ready;held_i_addr<=i_req_addr;
      held_d<=d_req_valid&&!d_req_ready;held_d_payload<={d_req_write,d_req_wstrb,d_req_addr,d_req_wdata};
      if(held_i||held_d) total_held<=total_held+1;
      if(debug_data.m_busy) total_m_busy<=total_m_busy+1;
      if(debug_data.icache.busy||debug_data.dcache.busy) total_cache_busy<=total_cache_busy+1;
      if(i_pending&&i_delay!=0)i_delay<=i_delay-1;
      if(d_pending&&d_delay!=0)d_delay<=d_delay-1;
      if(i_rsp_valid&&i_rsp_ready)begin
        if(i_saved_addr[1:0]!=0)$fatal(1,"CPU03 response lost aligned fetch ownership %08h",i_saved_addr);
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
        if(i_req_addr[1:0]!=0||is_device(i_req_addr))$fatal(1,"CPU03 forbidden instruction bus read");
        i_pending<=1;i_saved_addr<=i_req_addr;i_saved_data<=backing_word(i_req_addr);
        i_saved_error<=i_req_addr>REF_MEM_BYTES-4||(fail_i&&i_req_addr==fail_i_addr);
        i_delay<=random_stalls?(i_rng>>8)%(max_delay+1):0;i_requests<=i_requests+1;
      end
      if(d_req_valid&&d_req_ready) begin
        if(d_req_addr[1:0]!=0)$fatal(1,"CPU03 unaligned bus beat");
        if(is_device(d_req_addr)) begin
          if(planned_io.size()==0)$fatal(1,"CPU03_IO_EXACT_ONCE unsolicited MMIO addr=%08h",d_req_addr);
          expected_io=planned_io.pop_front();
          if(d_req_addr!==expected_io.addr||d_req_write!==expected_io.write||
             d_req_wstrb!==expected_io.mask||(d_req_write&&d_req_wdata!==expected_io.wdata))
            $fatal(1,"CPU03_IO_EXACT_ONCE request differs from independent program plan");
          if(d_req_write)io_writes<=io_writes+1;else io_reads<=io_reads+1;
        end else if(d_req_write&&d_req_addr<REF_MEM_BYTES-3) begin
          // Dirty ownership is architectural: the backing agent cannot invent
          // a cache victim or accept a value not produced by an older store.
          if(d_req_addr[3:0]==0)begin
            owned_line=0;
            for(int b=0;b<16;b++)owned_line|=dirty_bytes[d_req_addr+32'(b)];
            if(!owned_line)$fatal(1,"CPU03_DIRTY_OWNER writeback has no retired dirty owner");
          end
          for(int b=0;b<4;b++) if(d_req_wstrb[b])
            if(d_req_wdata[8*b +: 8]!==reference.get_byte(d_req_addr+32'(b)))
              $fatal(1,"CPU03_DIRTY_OWNER wrong victim/data %s addr=%08h lane=%0d got=%02h expected=%02h",test_name,d_req_addr,b,d_req_wdata[8*b +: 8],reference.get_byte(d_req_addr+32'(b)));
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
  task automatic finish_program(input bit ecall=0);
    emit(32'h0000100f);emit(ecall?32'h00000073:32'h00100073);check_flushed=1;
  endtask
  task automatic begin_test(input string name,input int unsigned id=0);
    @(negedge clk);rst_n=0;repeat(2)@(negedge clk);
    reference.reset_state();terminal_trace='0;
    foreach(memory[i])begin memory[i]=0;reference.memory[i]=0;dirty_bytes[i]=0;end
    foreach(device_memory[i])begin device_memory[i]=0;reference.device_memory[i]=0;end
    planned_io.delete();test_name=name;scenario=id;program_end=0;
    fail_i=0;fail_d=0;fail_d_write_only=0;fail_i_addr=0;fail_d_addr=0;
    fault_pc=0;fault_tval=0;fault_kind=0;check_flushed=0;
  endtask
  function automatic cpu01_retire_t expected_step(input cpu03_reference model);
    cpu01_retire_t e;
    if(fault_kind==3&&model.pc==fault_pc)begin
      e='0;e.valid=1;e.order=model.order;e.pc=model.pc;e.next_pc=model.pc;
      e.insn=model.get_word(model.pc);e.trap=1;e.cause=7;e.tval=fault_tval;model.halted=1;
      return e;
    end
    return model.step(fault_kind==1&&model.pc==fault_pc,
      fault_kind==2&&model.pc==fault_pc,fault_kind==1?fault_tval:32'hffffffff);
  endfunction
  task automatic prepare_plan();
    cpu03_reference planner;
    /* verilator lint_off UNUSEDSIGNAL */
    cpu01_retire_t e;
    /* verilator lint_on UNUSEDSIGNAL */
    io_access_t io_item;
    planner=new();
    foreach(memory[i])planner.memory[i]=memory[i];
    foreach(device_memory[i])planner.device_memory[i]=device_memory[i];
    for(int n=0;n<30000;n++)begin
      e=expected_step(planner);
      if(e.trap)return;
      if(is_device(e.mem_addr)&&(e.mem_rmask!=0||e.mem_wmask!=0))begin
        io_item='0;io_item.write=e.mem_wmask!=0;io_item.addr=e.mem_addr&32'hfffffffc;
        io_item.wdata=e.mem_wdata;io_item.mask=e.mem_wmask;planned_io.push_back(io_item);
      end
    end
    $fatal(1,"CPU03 independent program does not terminate: %s",test_name);
  endtask
  task automatic compare_event();
    cpu01_retire_t expected,observed;
    if(!trace_data.valid)return;
    observed=trace_data;expected=expected_step(reference);
    if(mutate_trace&&!mutation_done&&observed.rd_we)begin
      observed.rd_wdata^=1;mutation_done=1;$display("MUTATION_TRIGGERED CPU03 retirement-data checker");
    end
    if(observed!==expected)begin
      $display("expected %p",expected);$display("observed %p",observed);
      $fatal(1,"CPU03_DIFF %s event=%0d pc=%08h insn=%08h expectedpc=%08h",test_name,comparisons,observed.pc,observed.insn,expected.pc);
    end
    comparisons++;
    if(expected.trap)terminal_trace=expected;
    if(!expected.trap)begin
      if(expected.insn[1:0]!=3)compressed_events++;
      else begin full_events++;if(expected.pc[3:0]==14)split_events++;end
      if(expected.mem_wmask!=0&&expected.mem_addr<REF_MEM_BYTES)
        for(int b=0;b<4;b++)if(expected.mem_wmask[b])dirty_bytes[(expected.mem_addr&32'hfffffffc)+32'(b)]=1;
    end
  endtask
  task automatic run_test(input int unsigned timeout_cycles=300000);
    prepare_plan();@(negedge clk);rst_n=1;
    for(int unsigned n=0;n<timeout_cycles;n++)begin
      @(negedge clk);compare_event();
      if(halted)begin
        if(!reference.halted||trap_pc!==terminal_trace.pc||trap_cause!==terminal_trace.cause||trap_value!==terminal_trace.tval)
          $fatal(1,"CPU03 terminal trap sideband mismatch");
        if(i_pending||d_pending)$fatal(1,"CPU03 halt retained external ownership");
        if(instret!==reference.order)$fatal(1,"CPU03 instret mismatch");
        if(planned_io.size()!=0)$fatal(1,"CPU03 missing MMIO accesses");
        if(check_flushed)foreach(memory[i])
          if(memory[i]!==reference.memory[i])$fatal(1,"CPU03 backing mismatch after FENCE.I byte=%08h",i);
        foreach(device_memory[i])if(device_memory[i]!==reference.device_memory[i])$fatal(1,"CPU03 device bytes differ");
        tests++;if(scenario!=0)scenario_hits[scenario]++;
        $display("PASS %-45s CPU03-V%03d events=%0d cycles=%0d bus_i=%0d d_read=%0d d_write=%0d wb_checked=%0d io=%0d/%0d",test_name,scenario,reference.order+1,cycles,i_requests,d_reads,d_writes,writeback_checks,io_reads,io_writes);
        return;
      end
    end
    $fatal(1,"CPU03 watchdog %s pc=%08h debug=%p",test_name,reference.pc,debug_data);
  endtask
  task automatic illegal_test(input string name,input bit [31:0] instruction);
    begin_test(name,4);emit(instruction);run_test();
    if(trap_cause!=2)$fatal(1,"Expected illegal instruction");illegal_cases++;
  endtask

  initial begin : suite
    bit [31:0] corners[8];
    bit [15:0] compressed_examples[26];
    int immediates[5];
    int f3,f7,rs1,rs2,rd,selector,offset;
    int unsigned cancel_ticks;
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;illegal_cases=0;
    total_writeback_checks=0;total_held=0;total_m_busy=0;total_cache_busy=0;
    compressed_events=0;full_events=0;split_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");
    foreach(scenario_hits[i])scenario_hits[i]=0;
    if($value$plusargs("SEED=%d",seed))begin end
    if($value$plusargs("MAX_DELAY=%d",max_delay))begin end
    if(max_delay>128)$fatal(1,"MAX_DELAY bounded to128");
    if($test$plusargs("NO_STALLS"))random_stalls=0;
    i_rng=(seed^32'h1234567)|1;d_rng=(seed^32'h87654321)|1;program_rng=seed|32'h100;
    if($test$plusargs("VCD"))begin $dumpfile("build/cpu03/cpu03.vcd");$dumpvars(0,cpu03_tb);end
    corners[0]=0;corners[1]=1;corners[2]=32'hffffffff;corners[3]=32'h80000000;
    corners[4]=32'h7fffffff;corners[5]=31;corners[6]=32;corners[7]=32'ha5a55a5a;
    immediates[0]=-2048;immediates[1]=-1;immediates[2]=0;immediates[3]=1;immediates[4]=2047;
    begin_test("rv32i_register_corner_matrix");
    foreach (corners[a]) foreach (corners[b]) begin
      li(1, corners[a]); li(2, corners[b]);
      for (int op = 0; op < 10; op++) begin
        case (op)
          0: begin f3=0; f7=0; end
          1: begin f3=0; f7=32; end
          2: begin f3=1; f7=0; end
          3: begin f3=2; f7=0; end
          4: begin f3=3; f7=0; end
          5: begin f3=4; f7=0; end
          6: begin f3=5; f7=0; end
          7: begin f3=5; f7=32; end
          8: begin f3=6; f7=0; end
          default: begin f3=7; f7=0; end
        endcase
        emit(enc_r(f7, 2, 1, f3, 3));
        emit(enc_r(f7, 2, 1, f3, 0)); // Every ALU operation must preserve x0.
      end
    end
    finish_program();
    run_test();

    begin_test("immediates_shift_amounts");
    foreach (corners[a]) begin
      li(1, corners[a]);
      foreach (immediates[k])
        for (int op = 0; op < 6; op++) begin
          case (op)
            0:f3=0; 1:f3=2; 2:f3=3; 3:f3=4; 4:f3=6; default:f3=7;
          endcase
          emit(enc_i(immediates[k], 1, f3, 2));
        end
      for (int shamt = 0; shamt < 32; shamt++) begin
        emit(enc_i(shamt, 1, 1, 2));
        emit(enc_i(shamt, 1, 5, 3));
        emit(enc_i(shamt+1024, 1, 5, 4));
      end
    end
    finish_program(1);
    run_test();

    begin_test("branch_jump_call_return_loop");
    li(1, 32'hffffffff); li(2, 1);
    for (int pred = 0; pred < 6; pred++) begin
      case(pred) 0:f3=0; 1:f3=1; 2:f3=4; 3:f3=5; 4:f3=6; default:f3=7; endcase
      emit(enc_b(8, 2, 1, f3)); emit(enc_i(1, 10, 0, 10));
      emit(enc_b(8, 1, 1, f3)); emit(enc_i(1, 11, 0, 11));
      emit(enc_b(8, 1, 2, f3)); emit(enc_i(1, 12, 0, 12));
    end
    emit(enc_i(7, 0, 0, 5));
    emit(enc_i(0, 0, 0, 6));
    offset = int'(program_end);
    emit(enc_r(0, 5, 6, 0, 6));
    emit(enc_i(-1, 5, 0, 5));
    emit(enc_b(offset-int'(program_end), 0, 5, 1));
    emit(enc_j(8, 7));
    emit(32'hffffffff); // Must be skipped.
    emit({20'h12345, 5'd8, 7'h17});
    // JALR reads the old rs1 even when rd aliases it and clears target bit 0.
    li(9, program_end + 13);
    emit(enc_i(0, 9, 0, 9, 7'h67));
    emit(enc_i(17, 0, 0, 13));
    emit(enc_b(2, 1, 2, 0)); // Not taken: misaligned target must NOT trap.
    finish_program();
    run_test();
    if (reference.regs[6] != 28 || reference.regs[13] != 17)
      $fatal(1, "Hand-calculated control-flow result differs");

    begin_test("little_endian_lanes_signs",8);
    li(30, 32'h8000); li(1, 32'h807f80ff);
    emit(enc_s(0, 1, 30, 2));
    for (int lane_i=0; lane_i<4; lane_i++) begin
      emit(enc_i(lane_i, 30, 0, lane_i+2, 7'h03));
      emit(enc_i(lane_i, 30, 4, lane_i+6, 7'h03));
    end
    emit(enc_i(0, 30, 1, 10, 7'h03)); emit(enc_i(2, 30, 1, 11, 7'h03));
    emit(enc_i(0, 30, 5, 12, 7'h03)); emit(enc_i(2, 30, 5, 13, 7'h03));
    emit(enc_i(0, 30, 2, 14, 7'h03));
    li(15, 32'h123456ab);
    for (int lane_i=0; lane_i<4; lane_i++) emit(enc_s(4+lane_i, 15, 30, 0));
    emit(enc_s(8, 15, 30, 1)); emit(enc_s(10, 1, 30, 1));
    emit(enc_i(4, 30, 2, 16, 7'h03)); emit(enc_i(8, 30, 2, 17, 7'h03));
    emit(enc_i(0, 30, 2, 0, 7'h03)); // A load to x0 still accesses memory.
    emit(32'h0ff0000f); // FENCE iorw,iorw.
    emit(32'hf0f0808f); // Reserved fm/rs1/rd FENCE fields are ignored.
    finish_program();
    run_test();
    if (reference.regs[2] != 32'hffffffff || reference.regs[6] != 32'h000000ff ||
        reference.regs[10] != 32'hffff80ff || reference.regs[16] != 32'habababab ||
        reference.regs[17] != 32'h80ff56ab) $fatal(1, "Hand-calculated byte lanes differ");

    begin_test("seeded_mixed_stream");
    for (int r=1; r<29; r++) begin program_rng=random_next(program_rng); li(r,program_rng); end
    li(30, 32'h8000);
    for (int i=0; i<256; i++) begin program_rng=random_next(program_rng); put_word(32'h8000+4*i,program_rng); end
    for (int i=0; i<2000; i++) begin
      program_rng=random_next(program_rng);
      selector=int'(program_rng % 16);
      rd=int'((program_rng >> 6)%29); rs1=int'((program_rng>>12)%29); rs2=int'((program_rng>>18)%29);
      case (selector)
        0,1,2,3,4,5,6,7: begin
          f3=selector; f7=((f3==0 || f3==5) && program_rng[30]) ? 32 : 0;
          emit(enc_r(f7,rs2,rs1,f3,rd));
        end
        8,9,10: begin
          f3=int'((program_rng>>25)%8); offset=int'(program_rng[11:0]);
          if (f3==1) offset &= 31;
          if (f3==5) offset=(offset&31)+(program_rng[31] ? 1024 : 0);
          emit(enc_i(offset,rs1,f3,rd));
        end
        11: begin offset=int'((program_rng>>10)%256)*4; emit(enc_s(offset,rs2,30,2)); end
        12: begin offset=int'((program_rng>>10)%1024); emit(enc_s(offset,rs2,30,0)); end
        13: begin offset=int'((program_rng>>10)%256)*4; emit(enc_i(offset,30,2,rd,7'h03)); end
        14: begin offset=int'((program_rng>>10)%1024); emit(enc_i(offset,30,0,rd,7'h03)); end
        default: emit(enc_b(8,rs2,rs1,0));
      endcase
    end
    emit(32'h00000013); finish_program();
    run_test();

    illegal_test("illegal_zero",32'h00000000);
    illegal_test("illegal_funct7",enc_r(2,2,1,0,3));
    illegal_test("illegal_sub_encoding",enc_r(32,2,1,1,3));
    illegal_test("illegal_slli_upper",enc_i(32,1,1,3));
    illegal_test("illegal_srli_upper",enc_i(64,1,5,3));
    illegal_test("illegal_branch_funct3",enc_b(4,1,1,2));
    illegal_test("illegal_jalr_funct3",enc_i(0,0,1,1,7'h67));
    illegal_test("illegal_load_funct3",enc_i(0,0,3,1,7'h03));
    illegal_test("illegal_store_funct3",enc_s(0,1,0,3));
    illegal_test("illegal_fence_funct3",32'h0000200f);
    illegal_test("unsupported_csr",32'hc00020f3);
    illegal_test("unsupported_mret",32'h30200073);
    illegal_test("malformed_system",32'h000000f3);

    for (int kind=0; kind<6; kind++) begin
      begin_test($sformatf("misaligned_access_%0d",kind));
      li(1,32'h8000); li(2,32'hcafebabe);
      case(kind)
        0:emit(enc_i(1,1,1,3,7'h03));
        1:emit(enc_i(2,1,2,3,7'h03));
        2:emit(enc_s(1,2,1,1));
        3:emit(enc_s(2,2,1,2));
        4:emit(enc_i(1,1,5,3,7'h03));
        default:emit(enc_i(1,1,2,0,7'h03));
      endcase
      run_test();
      if (d_reads+d_writes!=0) $fatal(1,"Misaligned data access reached bus");
    end
    begin_test("M_signed_unsigned_corner_matrix",1);
    foreach(corners[a])foreach(corners[b])begin
      li(1,corners[a]);li(2,corners[b]);
      for(int op=0;op<8;op++)begin
        emit(enc_r(1,2,1,op,3));emit(enc_r(1,2,1,op,0));
      end
    end
    finish_program();run_test();
    begin_test("M_seeded_division_remainder_stream",2);
    for(int n=0;n<192;n++)begin
      program_rng=random_next(program_rng);li(1,program_rng);
      program_rng=random_next(program_rng);li(2,program_rng);
      for(int op=0;op<8;op++)emit(enc_r(1,2,1,op,3+op));
    end
    finish_program();run_test();

    compressed_examples[0]=16'h0040;compressed_examples[1]=16'h4004;
    compressed_examples[2]=16'hc004;compressed_examples[3]=16'h0485;
    compressed_examples[4]=16'h2009;compressed_examples[5]=16'h4485;
    compressed_examples[6]=16'h6141;compressed_examples[7]=16'h6485;
    compressed_examples[8]=16'h8005;compressed_examples[9]=16'h8405;
    compressed_examples[10]=16'h8805;compressed_examples[11]=16'h8c05;
    compressed_examples[12]=16'h8c25;compressed_examples[13]=16'h8c45;
    compressed_examples[14]=16'h8c65;compressed_examples[15]=16'ha009;
    compressed_examples[16]=16'hc009;compressed_examples[17]=16'he009;
    compressed_examples[18]=16'h0486;compressed_examples[19]=16'h4482;
    compressed_examples[20]=16'h8282;compressed_examples[21]=16'h84aa;
    compressed_examples[22]=16'h9002;compressed_examples[23]=16'h9282;
    compressed_examples[24]=16'h94aa;compressed_examples[25]=16'hc026;
    foreach(compressed_examples[c])begin
      begin_test($sformatf("compressed_family_%0d",c),4);
      li(2,32'h8000);li(8,32'h8000);li(9,7);li(10,9);
      put_word(32'h8000,32'hcafebabe);
      if(c==16)li(8,0);
      if(c==20||c==23)li(5,program_end+10);
      emit_half(compressed_examples[c]);
      if(c!=22)finish_program();
      run_test();
    end
    begin_test("compressed_hints_and_halfword_32bit_offsets",4);
    emit_half(16'h0001); // C.NOP; next instruction starts at byte2.
    emit(enc_i(7,0,0,1));emit(enc_i(9,1,0,2));emit(enc_i(5,2,0,3));
    emit(enc_i(13,3,0,4)); // Starts at offset14, straddling a cacheline.
    emit_half(16'h0005); // C.ADDI x0,1 hint.
    emit_half(16'h4005); // C.LI x0,1 hint.
    emit_half(16'h6005); // C.LUI x0,1 hint.
    emit_half(16'h0006); // C.SLLI x0,1 hint.
    emit_half(16'h8006); // C.MV x0,x1 hint.
    emit_half(16'h9006); // C.ADD x0,x1 hint.
    emit_half(16'h8001); // C.SRLI x8,0 hint.
    emit_half(16'h8401); // C.SRAI x8,0 hint.
    finish_program();run_test();scenario_hits[5]++;
    for(int bad=0;bad<9;bad++)begin
      begin_test($sformatf("compressed_reserved_%0d",bad),4);
      case(bad)
        0:emit_half(16'h0000); // ADDI4SPN zero.
        1:emit_half(16'h6101); // ADDI16SP zero.
        2:emit_half(16'h6481); // LUI zero.
        3:emit_half(16'h4002); // LWSP rd0.
        4:emit_half(16'h8002); // JR rs1=0.
        5:emit_half(16'h9001); // RV32 SRLI bit12.
        6:emit_half(16'h1002); // RV32 SLLI bit12.
        7:emit_half(16'h9c01); // RV64 arithmetic.
        default:emit_half(16'h2000); // Floating load unsupported.
      endcase
      run_test();if(trap_cause!=2)$fatal(1,"Reserved C encoding did not trap");
    end
    begin_test("split_instruction_second_half_bus_error",5);
    repeat(7)emit_half(16'h0001);
    fault_pc=program_end;fault_tval=program_end+2;fault_kind=1;
    emit(enc_i(42,0,0,1));
    fail_i=1;fail_i_addr=16;run_test();
    if(trap_pc!=14||trap_value!=16)$fatal(1,"Split fetch lost original PC");

    begin_test("same_index_dirty_victim_and_masked_reload",6);
    li(30,32'h8000);li(1,32'h11223344);li(2,32'haabbccdd);
    emit(enc_s(0,1,30,2));emit(enc_s(1,2,30,0));emit(enc_s(2,2,30,1));
    emit(enc_i(1024,30,2,3,7'h03)); // Evictsdirtyline8000.
    emit(enc_s(1024,2,30,2));
    emit(enc_i(0,30,2,4,7'h03)); // Evictsdirtyline8400 andreloads8000.
    emit(enc_i(1024,30,2,5,7'h03));
    finish_program();run_test();
    if(reference.regs[4]!=32'hccdddd44||reference.regs[5]!=32'haabbccdd)
      $fatal(1,"Hand-calculated dirty mask result differs");
    if(writeback_checks<8)$fatal(1,"Dirty eviction path was not exercised");
    scenario_hits[7]++;

    for(int beat=0;beat<4;beat++)begin
      begin_test($sformatf("data_refill_fault_beat_%0d",beat),9);
      li(30,32'h8000);fault_pc=program_end;fault_kind=2;
      emit(enc_i(0,30,2,4,7'h03));
      fail_d=1;fail_d_addr=32'h8000+4*32'(beat);run_test();
    end
    for(int beat=0;beat<4;beat++)begin
      begin_test($sformatf("dirty_writeback_fault_beat_%0d",beat),9);
      li(30,32'h8000);li(1,32'hdeadbeef);emit(enc_s(0,1,30,2));
      fault_pc=program_end;fault_kind=2;emit(enc_i(1024,30,2,4,7'h03));
      fail_d=1;fail_d_write_only=1;fail_d_addr=32'h8000+4*32'(beat);run_test();
    end
    begin_test("FENCE_I_writeback_fault_at_victim_word",9);
    li(30,32'h8000);li(1,32'hdeadc0de);emit(enc_s(0,1,30,2));
    fault_pc=program_end;fault_tval=32'h8008;fault_kind=3;emit(32'h0000100f);
    fail_d=1;fail_d_write_only=1;fail_d_addr=32'h8008;run_test();

    begin_test("self_modifying_function_requires_FENCE_I",10);
    li(30,32'h400);emit(enc_i(0,30,0,1,7'h67));
    li(2,enc_i(99,0,0,7));emit(enc_s(0,2,30,2));
    emit(32'h0000100f);emit(enc_i(0,30,0,1,7'h67));
    finish_program();
    put_word(32'h400,enc_i(1,0,0,7));put_word(32'h404,enc_i(0,1,0,0,7'h67));
    run_test();if(reference.regs[7]!=99)$fatal(1,"Self-modified instruction did not execute");

    begin_test("uncached_exact_once_lane_side_effects",11);
    li(30,32'h10000000);li(1,32'h12345678);
    emit(enc_s(0,1,30,2));emit(enc_s(1,1,30,0));emit(enc_s(2,1,30,1));
    emit(enc_i(0,30,2,2,7'h03));emit(enc_i(1,30,4,3,7'h03));
    emit(enc_i(2,30,5,4,7'h03));emit(enc_i(0,30,2,0,7'h03));
    finish_program();run_test();
    if(io_writes!=3||io_reads!=4||debug_data.dcache.hits!=0||debug_data.dcache.misses!=0)
      $fatal(1,"Uncached data allocated or repeated device operations");

    // Reset jointly cancels CPU and endpoint credits; modified fresh image
    // proves that a pre-reset completion cannot write a new architectural state.
    for(int reset_kind=0;reset_kind<3;reset_kind++)begin
      begin_test($sformatf("reset_active_setup_%0d",reset_kind));
      li(1,32'h80000000);li(2,3);li(30,32'h8000);
      emit(enc_r(1,2,1,4,3));emit(enc_i(0,30,2,4,7'h03));finish_program();
      prepare_plan();@(negedge clk);rst_n=1;cancel_ticks=0;
      while(!((reset_kind==0&&debug_data.m_busy)||
              (reset_kind==1&&debug_data.icache.refill&&i_pending)||
              (reset_kind==2&&debug_data.dcache.refill&&d_pending)))begin
        @(negedge clk);compare_event();cancel_ticks++;
        if(cancel_ticks>10000)$fatal(1,"Reset phase was never reached");
      end
      begin_test($sformatf("reset_active_recovery_%0d",reset_kind),reset_kind==0?3:12);
      li(1,77);li(30,32'h8000);put_word(32'h8000,32'habcdef01);
      emit(enc_i(0,30,2,2,7'h03));finish_program();run_test();
      if(reference.regs[1]!=77||reference.regs[2]!=32'habcdef01)$fatal(1,"Reset leaked old ownership");
    end

    for(int op=0;op<40;op++)begin
      if(reference.op_hits[op]==0)$fatal(1,"Missing base operation %s",reference.op_name(op));
      $display("COVER %-7s %0d",reference.op_name(op),reference.op_hits[op]);
    end
    for(int op=0;op<8;op++)begin
      if(reference.m_hits[op]==0)$fatal(1,"Missing M operation%0d",op);
      $display("COVER CPU03-M%0d %0d",op,reference.m_hits[op]);
    end
    for(int family=0;family<int'(COMPRESSED_FAMILIES);family++)begin
      if(reference.compressed_hits[family]==0)$fatal(1,"Missing C family%0d",family);
      $display("COVER CPU03-C%02d %0d",family,reference.compressed_hits[family]);
    end
    for(int id=1;id<=12;id++)begin
      if(scenario_hits[id]==0)$fatal(1,"Missing CPU03-V%03d",id);
      $display("COVER CPU03-V%03d %0d",id,scenario_hits[id]);
    end
    if(illegal_cases!=13||total_writeback_checks==0||total_m_busy==0||
       total_cache_busy==0||split_events==0||compressed_events==0||full_events==0)
      $fatal(1,"CPU03 non-vacuity gate failed");
    $display("COVER CPU03 mechanisms wb_words=%0d held=%0d m_busy=%0d cache_busy=%0d compressed=%0d full=%0d split=%0d fence_i=%0d",total_writeback_checks,total_held,total_m_busy,total_cache_busy,compressed_events,full_events,split_events,reference.fence_i_hits);
    $display("PASS CPU03 tests=%0d compared_events=%0d base_operations=40/40 illegal_encodings=%0d m_operations=8/8 compressed_families=26/26 seed=%0d stalls=%0d max_delay=%0d",tests,comparisons,illegal_cases,seed,random_stalls,max_delay);
    $finish;
  end
endmodule
