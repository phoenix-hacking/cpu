`timescale 1ns/1ps
module cpu01_backlog4_resource_tb;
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

`ifdef CPU01_RESOURCE_BASELINE
  cpu01_resource_baseline dut (
`else
  cpu01_core dut (
`endif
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

  int resource_mix,resource_size,resource_owned,resource_peak,resource_bus_peak;
  int resource_events,resource_serial_waits;
  bit resource_active,resource_negative;
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&resource_active)begin
    if(trace_data.valid)begin
      resource_owned--;
      resource_events++;
      $display("CPU01_RESOURCE_TRACE mix=%0d size=%0d event=%0d trace=%h",resource_mix,resource_size,resource_events,trace_data);
    end
    if(req_valid&&req_ready&&req_instr)resource_owned++;
    if(resource_negative&&resource_events==3)resource_owned+=2;
    if(resource_owned<0||resource_owned>1)$fatal(1,"CPU01_RESOURCE_OWNER");
    if(resource_owned>resource_peak)resource_peak=resource_owned;
    if(pending)resource_bus_peak=1;
    if(resource_owned==1&&!req_valid)resource_serial_waits++;
  end
  /* verilator lint_on BLKSEQ */
  task automatic resource_case(input int mix,input int length);
    resource_active=0;begin_test("controlled_controller_reuse");
    resource_mix=mix;resource_size=length;resource_owned=0;resource_peak=0;resource_bus_peak=0;resource_events=0;resource_serial_waits=0;
    random_stalls=0;li(30,32'h8000);li(1,3);put_word(32'h8000,7);
    for(int n=0;n<length;n++)begin
      case(mix)
        0:emit(enc_i(1,1,0,1));
        1:begin emit(enc_i(0,30,2,2,3));emit(enc_r(0,2,1,0,1));emit(enc_s(0,1,30,2));end
        default:begin emit(enc_b(8,1,1,0));emit(32'hffffffff);emit(enc_i(1,1,0,1));end
      endcase
    end
    emit(32'h00100073);resource_active=1;run_test(50000);resource_active=0;
    if(resource_peak!=1||resource_bus_peak!=1||resource_owned!=0||resource_events!=int'(instret)+1||resource_serial_waits==0)
      $fatal(1,"CPU01_RESOURCE_LIMIT");
    $display("CPU01_RESOURCE_CELL mix=%0d size=%0d retired=%0d events=%0d cycles=%0d requests=%0d data=%0d writes=%0d peak_instructions=%0d peak_bus=%0d serial_cycles=%0d",mix,length,instret,resource_events,cycles,request_count,data_requests,write_requests,resource_peak,resource_bus_peak,resource_serial_waits);
  endtask
  initial begin
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;bus_rng=32'h12345678;program_rng=1;
    resource_active=0;resource_negative=$test$plusargs("CORRUPT_WITNESS");
    for(int m=0;m<3;m++)begin resource_case(m,64);resource_case(m,256);end
    $display("CPU01_RESOURCE_PASS cases=%0d compared=%0d",tests,comparisons);$finish;
  end
  initial begin #10000000;$fatal(1,"CPU01_RESOURCE_TIMEOUT");end
endmodule
