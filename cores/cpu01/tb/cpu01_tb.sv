`timescale 1ns/1ps
module cpu01_tb;
  import cpu01_pkg::*;
  import cpu01_ref_pkg::*;

  logic clk;
  always #5 clk = ~clk;
  logic rst_n;
  logic req_valid, req_ready, req_write, req_instr;
  logic [31:0] req_addr, req_wdata;
  logic [3:0] req_wstrb;
  logic rsp_valid, rsp_ready, rsp_error;
  logic [31:0] rsp_rdata;
  logic halted;
  logic [31:0] trap_pc, trap_cause, trap_value;
  logic [63:0] cycles, instret;
  cpu01_retire_t trace_data;
  cpu01_reference reference;

  cpu01_core dut (
    .clk_i(clk), .rst_ni(rst_n),
    .mem_req_valid_o(req_valid), .mem_req_ready_i(req_ready),
    .mem_req_addr_o(req_addr), .mem_req_write_o(req_write),
    .mem_req_wdata_o(req_wdata), .mem_req_wstrb_o(req_wstrb),
    .mem_req_instr_o(req_instr),
    .mem_rsp_valid_i(rsp_valid), .mem_rsp_ready_o(rsp_ready),
    .mem_rsp_rdata_i(rsp_rdata), .mem_rsp_error_i(rsp_error),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(trap_cause),
    .trap_value_o(trap_value), .cycle_o(cycles), .instret_o(instret),
    .retire_o(trace_data)
  );

  // Independent bus memory and transaction state. The reference owns a second
  // memory image; DUT data and expected data never alias the same byte array.
  bit [7:0] memory [REF_MEM_BYTES];
  bit pending, saved_write, saved_error;
  bit [31:0] saved_addr, saved_wdata;
  bit [3:0] saved_wstrb;
  int unsigned delay_left;
  bit [31:0] bus_rng;
  int unsigned max_delay = 5;
  bit random_stalls = 1;
  bit fail_fetch, fail_data;
  bit [31:0] fail_addr;
  int unsigned request_count, response_count;
  int unsigned data_requests, write_requests;
  int unsigned request_stalls, response_waits;
  bit held_request;
  bit [69:0] held_payload;
  int unsigned tests, comparisons, program_end;
  int unsigned seed = 1;
  bit [31:0] program_rng;
  string test_name;

  function automatic bit [31:0] random_next(input bit [31:0] old_value);
    bit [31:0] x;
    x = old_value ^ (old_value << 13);
    x ^= x >> 17;
    x ^= x << 5;
    return x;
  endfunction

  assign req_ready = rst_n && !pending && (!random_stalls || bus_rng[1:0] != 0);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pending <= 0;
      rsp_valid <= 0;
      rsp_error <= 0;
      rsp_rdata <= 0;
      saved_write <= 0;
      saved_error <= 0;
      saved_addr <= 0;
      saved_wdata <= 0;
      saved_wstrb <= 0;
      delay_left <= 0;
      request_count <= 0;
      response_count <= 0;
      data_requests <= 0;
      write_requests <= 0;
      request_stalls <= 0;
      response_waits <= 0;
      held_request <= 0;
      held_payload <= 0;
    end else begin
      bus_rng <= random_next(bus_rng);
      if (held_request && ({req_instr, req_write, req_wstrb, req_addr, req_wdata} != held_payload || !req_valid))
        $fatal(1, "Request changed while backpressured in %s", test_name);
      held_request <= req_valid && !req_ready;
      held_payload <= {req_instr, req_write, req_wstrb, req_addr, req_wdata};
      if (req_valid && !req_ready) request_stalls <= request_stalls + 1;
      if (rsp_ready && !rsp_valid) response_waits <= response_waits + 1;
      if (req_valid && req_ready) begin
        if (pending) $fatal(1, "More than one outstanding request");
        if (req_addr[1:0] != 0) $fatal(1, "Unaligned bus beat");
        if (req_instr && req_write) $fatal(1, "Instruction write request");
        if (!req_write && req_wstrb != 0) $fatal(1, "Read has write strobes");
        pending <= 1;
        saved_write <= req_write;
        saved_addr <= req_addr;
        saved_wdata <= req_wdata;
        saved_wstrb <= req_wstrb;
        saved_error <= (req_addr > REF_MEM_BYTES-4) ||
                       (req_addr == fail_addr && (req_instr ? fail_fetch : fail_data));
        delay_left <= random_stalls ? ((bus_rng >> 8) % (max_delay+1)) : 0;
        request_count <= request_count + 1;
        if (!req_instr) data_requests <= data_requests + 1;
        if (req_write) write_requests <= write_requests + 1;
      end
      if (pending && !rsp_valid) begin
        if (delay_left != 0) delay_left <= delay_left - 1;
        else begin
          rsp_valid <= 1;
          rsp_error <= saved_error;
          rsp_rdata <= 0;
          if (!saved_error && !saved_write)
            for (int i = 0; i < 4; i++) rsp_rdata[8*i +: 8] <= memory[saved_addr+i];
        end
      end
      if (rsp_valid && rsp_ready) begin
        if (!pending) $fatal(1, "Response without request");
        if (!saved_error && saved_write)
          for (int i = 0; i < 4; i++)
            if (saved_wstrb[i]) memory[saved_addr+i] <= saved_wdata[8*i +: 8];
        pending <= 0;
        rsp_valid <= 0;
        response_count <= response_count + 1;
      end
    end
  end

  // Encoder arguments intentionally truncate to instruction field widths.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic bit [31:0] enc_i(input int imm, input int rs1,
      input int f3, input int rd, input bit [6:0] opcode = 7'h13);
    return {12'(imm), 5'(rs1), 3'(f3), 5'(rd), 7'(opcode)};
  endfunction
  function automatic bit [31:0] enc_r(input int f7, input int rs2,
      input int rs1, input int f3, input int rd);
    return {7'(f7), 5'(rs2), 5'(rs1), 3'(f3), 5'(rd), 7'h33};
  endfunction
  function automatic bit [31:0] enc_s(input int imm, input int rs2,
      input int rs1, input int f3);
    bit [11:0] k;
    k = 12'(imm);
    return {k[11:5], 5'(rs2), 5'(rs1), 3'(f3), k[4:0], 7'h23};
  endfunction
  function automatic bit [31:0] enc_b(input int imm, input int rs2,
      input int rs1, input int f3);
    bit [12:0] k;
    k = 13'(imm);
    return {k[12], k[10:5], 5'(rs2), 5'(rs1), 3'(f3), k[4:1], k[11], 7'h63};
  endfunction
  function automatic bit [31:0] enc_j(input int imm, input int rd);
    bit [20:0] k;
    k = 21'(imm);
    return {k[20], k[10:1], k[11], k[19:12], 5'(rd), 7'h6f};
  endfunction

  task automatic put_word(input int unsigned address, input bit [31:0] value);
    reference.put_word(address, value);
    for (int i = 0; i < 4; i++) memory[address+i] = value[8*i +: 8];
  endtask

  task automatic emit(input bit [31:0] instruction);
    put_word(program_end, instruction);
    program_end += 4;
  endtask

  task automatic li(input int rd, input bit [31:0] value);
    bit [31:0] upper;
    upper = value + 32'h800;
    emit({upper[31:12], 5'(rd), 7'h37});
    emit(enc_i(int'(value[11:0]), rd, 0, rd));
  endtask

  /* verilator lint_on UNUSEDSIGNAL */

  task automatic begin_test(input string name);
    @(negedge clk);
    rst_n = 0;
    repeat (2) @(negedge clk);
    test_name = name;
    reference.reset_state();
    foreach (memory[i]) begin memory[i] = 0; reference.memory[i] = 0; end
    program_end = 0;
    fail_fetch = 0;
    fail_data = 0;
    fail_addr = 0;
  endtask

  task automatic run_test(input int unsigned timeout_cycles = 100000);
    cpu01_retire_t expected;
    int unsigned start_comparisons;
    bit ref_fetch_error, ref_data_error, finished;
    bit [63:0] stopped_cycles;
    start_comparisons = comparisons;
    finished = 0;
    @(negedge clk);
    rst_n = 1;
    for (int unsigned tick = 0; tick < timeout_cycles; tick++) begin
      @(negedge clk);
      if (trace_data.valid) begin
        ref_fetch_error = fail_fetch && (reference.pc == fail_addr);
        // All injected data-error cases execute one offending access. The
        // reference only consults data_error for a legal aligned load/store.
        ref_data_error = fail_data;
        expected = reference.step(ref_fetch_error, ref_data_error);
        comparisons++;
        if (trace_data !== expected) begin
          $display("Mismatch test=%s order=%0d pc=%08h insn=%08h", test_name,
                   expected.order, expected.pc, expected.insn);
          $display("DUT next=%08h rd_we=%0b rd=%0d value=%08h trap=%0b cause=%0d tval=%08h",
                   trace_data.next_pc, trace_data.rd_we, trace_data.rd_addr,
                   trace_data.rd_wdata, trace_data.trap, trace_data.cause, trace_data.tval);
          $display("REF next=%08h rd_we=%0b rd=%0d value=%08h trap=%0b cause=%0d tval=%08h",
                   expected.next_pc, expected.rd_we, expected.rd_addr,
                   expected.rd_wdata, expected.trap, expected.cause, expected.tval);
          $display("DUT mem=%08h rmask=%x wmask=%x rdata=%08h wdata=%08h",
                   trace_data.mem_addr, trace_data.mem_rmask, trace_data.mem_wmask,
                   trace_data.mem_rdata, trace_data.mem_wdata);
          $display("REF mem=%08h rmask=%x wmask=%x rdata=%08h wdata=%08h",
                   expected.mem_addr, expected.mem_rmask, expected.mem_wmask,
                   expected.mem_rdata, expected.mem_wdata);
          $fatal(1, "Architectural retirement mismatch");
        end
        if (trace_data.rd_we && trace_data.rd_addr == 0) $fatal(1, "x0 write");
      end
      if (halted) begin
        if (!reference.halted) $fatal(1, "Halt without terminal trace");
        if (!trace_data.trap || trap_pc !== trace_data.pc ||
            trap_cause !== trace_data.cause || trap_value !== trace_data.tval)
          $fatal(1, "Trap output mismatch");
        if (instret !== reference.order) $fatal(1, "instret counted a trap");
        if (request_count != response_count || pending) $fatal(1, "Outstanding access at halt");
        foreach (memory[i])
          if (memory[i] !== reference.memory[i]) $fatal(1, "Memory mismatch at %08h", i);
        stopped_cycles = cycles;
        repeat (3) begin
          @(negedge clk);
          if (req_valid || trace_data.valid || cycles !== stopped_cycles)
            $fatal(1, "Terminal halt was not quiescent");
        end
        tests++;
        $display("PASS %-32s retired=%0d cycles=%0d requests=%0d stall=%0d wait=%0d compared=%0d",
                 test_name, instret, cycles, request_count, request_stalls,
                 response_waits, comparisons-start_comparisons);
        finished = 1;
        break;
      end
    end
    if (!finished) $fatal(1, "Watchdog expired in %s", test_name);
  endtask

  task automatic illegal_test(input string name, input bit [31:0] instruction);
    begin_test(name);
    emit(instruction);
    run_test();
    if (trap_cause != 2 || instret != 0 || data_requests != 0)
      $fatal(1, "Illegal instruction caused side effects");
  endtask

  initial begin : suite
    bit [31:0] corners [8];
    int immediates [5];
    int f3, f7, rs1, rs2, rd, selector, offset;
    int unsigned cancel_ticks;
    clk = 0;
    rst_n = 0;
    reference = new();
    tests = 0;
    comparisons = 0;
    program_end = 0;
    test_name = "startup";
    if ($value$plusargs("SEED=%d", seed)) begin end
    bus_rng = (32'h31415926 ^ seed) | 32'h1; // Xorshift must not start at zero.
    program_rng = seed | 32'h100;
    if ($test$plusargs("NO_STALLS")) random_stalls = 0;
    if ($value$plusargs("MAX_DELAY=%d", max_delay)) begin end
    if ($test$plusargs("VCD")) begin
      $dumpfile("build/cpu01.vcd");
      $dumpvars(0, cpu01_tb);
    end
    corners[0] = 0; corners[1] = 1; corners[2] = 32'hffffffff;
    corners[3] = 32'h80000000; corners[4] = 32'h7fffffff;
    corners[5] = 31; corners[6] = 32; corners[7] = 32'ha5a55a5a;
    immediates[0] = -2048; immediates[1] = -1; immediates[2] = 0;
    immediates[3] = 1; immediates[4] = 2047;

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
    emit(32'h00100073);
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
    emit(32'h00000073);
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
    emit(32'h00100073);
    run_test();
    if (reference.regs[6] != 28 || reference.regs[13] != 17)
      $fatal(1, "Hand-calculated control-flow result differs");

    begin_test("little_endian_lanes_signs");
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
    emit(32'h00100073);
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
    emit(32'h00000013); emit(32'h00100073);
    run_test();

    illegal_test("illegal_zero",32'h00000000);
    illegal_test("illegal_mul_extension",enc_r(1,2,1,0,3));
    illegal_test("illegal_sub_encoding",enc_r(32,2,1,1,3));
    illegal_test("illegal_slli_upper",enc_i(32,1,1,3));
    illegal_test("illegal_srli_upper",enc_i(64,1,5,3));
    illegal_test("illegal_branch_funct3",enc_b(4,1,1,2));
    illegal_test("illegal_jalr_funct3",enc_i(0,0,1,1,7'h67));
    illegal_test("illegal_load_funct3",enc_i(0,0,3,1,7'h03));
    illegal_test("illegal_store_funct3",enc_s(0,1,0,3));
    illegal_test("unsupported_fence_i",32'h0000100f);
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
      if (data_requests!=0) $fatal(1,"Misaligned data access reached bus");
    end
    begin_test("taken_branch_misaligned"); emit(enc_b(2,0,0,0)); run_test();
    begin_test("jal_misaligned_no_link"); emit(enc_j(2,1)); run_test();
    begin_test("jalr_misaligned_after_bit0"); emit(enc_i(3,0,0,1,7'h67)); run_test();
    for (int fault=0; fault<3; fault++) begin
      begin_test($sformatf("bus_error_%0d",fault));
      if (fault==0) begin fail_fetch=1; fail_addr=0; emit(32'h00100073); end
      else begin
        fail_data=1; fail_addr=32'h8000; li(1,32'h8000); li(2,32'h1234);
        if (fault==1) emit(enc_i(0,1,2,0,7'h03)); // Fault even with rd=x0.
        else emit(enc_s(0,2,1,2));
      end
      run_test();
    end

    // Reset both participants while a request is outstanding. No stale response
    // may become the first instruction of the next image.
    begin_test("reset_outstanding_fetch");
    emit(32'h00100073);
    @(negedge clk); rst_n=1;
    cancel_ticks=0;
    while (!pending && cancel_ticks<100) begin @(negedge clk); cancel_ticks++; end
    if (!pending) $fatal(1,"No outstanding request for reset test");
    begin_test("restart_after_cancelled_fetch");
    emit(enc_i(42,0,0,1)); emit(32'h00100073); run_test();
    if(reference.regs[1]!=42) $fatal(1,"Reset did not restart architectural state");

    for(int op=0;op<40;op++) begin
      if(reference.op_hits[op]==0) $fatal(1,"Missing operation %s",reference.op_name(op));
      $display("COVER %-7s %0d",reference.op_name(op),reference.op_hits[op]);
    end
    $display("PASS CPU01 tests=%0d compared_events=%0d base_operations=40/40 illegal_encodings=%0d seed=%0d stalls=%0d max_delay=%0d",
             tests,comparisons,reference.illegal_hits,seed,random_stalls,max_delay);
    $finish;
  end
endmodule
