`timescale 1ns/1ps
// Standalone SV regression. The architectural oracle is unchanged CPU1 code;
// none of the checking below calls the DUT decoder, ALU, or forwarding logic.
module cpu02_tb;
  import cpu01_pkg::*;
  import cpu01_ref_pkg::*;
  import cpu02_pkg::*;

  logic clk;
  always #5 clk = ~clk;
  logic rst_n;
  logic i_req_valid, i_req_ready, i_rsp_valid, i_rsp_ready, i_rsp_error;
  logic [31:0] i_req_addr, i_rsp_rdata;
  logic d_req_valid, d_req_ready, d_req_write;
  logic [31:0] d_req_addr, d_req_wdata;
  logic [3:0] d_req_wstrb;
  logic d_rsp_valid, d_rsp_ready, d_rsp_error;
  logic [31:0] d_rsp_rdata;
  logic halted;
  logic [31:0] trap_pc, trap_cause, trap_value;
  logic [63:0] cycles, instret;
  cpu01_retire_t trace_data;
  /* verilator lint_off UNUSEDSIGNAL */
  cpu02_debug_t debug_data;
  /* verilator lint_on UNUSEDSIGNAL */
  cpu01_reference reference;

  cpu02_core dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_valid_o(i_req_valid), .imem_req_ready_i(i_req_ready),
    .imem_req_addr_o(i_req_addr), .imem_rsp_valid_i(i_rsp_valid),
    .imem_rsp_ready_o(i_rsp_ready), .imem_rsp_rdata_i(i_rsp_rdata),
    .imem_rsp_error_i(i_rsp_error),
    .dmem_req_valid_o(d_req_valid), .dmem_req_ready_i(d_req_ready),
    .dmem_req_addr_o(d_req_addr), .dmem_req_write_o(d_req_write),
    .dmem_req_wdata_o(d_req_wdata), .dmem_req_wstrb_o(d_req_wstrb),
    .dmem_rsp_valid_i(d_rsp_valid), .dmem_rsp_ready_o(d_rsp_ready),
    .dmem_rsp_rdata_i(d_rsp_rdata), .dmem_rsp_error_i(d_rsp_error),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(trap_cause),
    .trap_value_o(trap_value), .cycle_o(cycles), .instret_o(instret),
    .retire_o(trace_data), .debug_o(debug_data)
  );

  // Three independent memories exist during execution: endpoint bytes, live
  // reference bytes, and a temporary planner's bytes. No array aliases another.
  bit [7:0] memory [REF_MEM_BYTES];
  bit [7:0] saved_image [REF_MEM_BYTES];
  typedef struct packed {
    bit write;
    bit error;
    bit [31:0] addr;
    bit [31:0] wdata;
    bit [3:0] wstrb;
    bit [31:0] rdata;
  } data_access_t;
  data_access_t expected_accesses[$];
  data_access_t d_expected;
  cpu01_retire_t baseline_trace[$];
  /* verilator lint_off UNUSEDSIGNAL */
  cpu01_retire_t terminal_trace; // Retain full event for waveform inspection.
  /* verilator lint_on UNUSEDSIGNAL */
  int unsigned expected_data_count;
  bit i_pending, d_pending;
  bit [31:0] i_saved_addr, i_saved_data;
  bit i_saved_error;
  bit [31:0] d_saved_addr, d_saved_wdata, d_saved_data;
  bit [3:0] d_saved_wstrb;
  bit d_saved_write, d_saved_error;
  int unsigned i_delay_left, d_delay_left;
  bit [31:0] i_rng, d_rng, program_rng;
  int unsigned seed = 1;
  int unsigned max_delay = 5;
  bit random_stalls = 1;
  bit force_fast_i, force_fast_d;
  bit fail_fetch, fail_data;
  bit [31:0] fail_fetch_addr, fail_data_addr;
  bit hold_i_request, hold_d_request;
  bit [31:0] i_hold_addr, d_hold_addr;
  int unsigned i_hold_left, d_hold_left;
  bit delay_i_at_addr, delay_d_at_addr;
  bit [31:0] i_slow_addr, d_slow_addr;
  int unsigned i_slow_cycles, d_slow_cycles;
  bit held_i, held_d;
  bit [31:0] held_i_addr;
  bit [68:0] held_d_payload;
  int unsigned i_requests, i_responses, d_requests, d_responses, writes;
  int unsigned i_request_stalls, d_request_stalls, simultaneous_ports;
  int unsigned total_i_stalls, total_d_stalls, total_port_overlap;
  int unsigned tests, comparisons, program_end, current_scenario;
  int unsigned scenario_hits [13];
  int unsigned dependency_hits [4][2];
  int unsigned dependency_cells [4][2][10][3][2];
  bit dependency_active;
  bit [31:0] dependency_pc;
  int unsigned dependency_source,dependency_executions,dependency_retirements;
  int unsigned dependency_forward;
  int unsigned reset_hits [10];
  bit reset_prelude_active;
  bit [31:0] reset_zero_mask,reset_dirty_mask;
  int unsigned metamorphic_mode, metamorphic_index, metamorphic_events;
  bit mutate_trace, mutation_done;
  string test_name;

  // Debug events are sampled before the edge; retire_o is sampled at negedge.
  // Counter declarations are intentionally public to wave viewers.
  int unsigned load_interlocks, memory_stalls, redirects, stale_fetches;
  int unsigned forward_mem, forward_wb, redirect_held_fetch, pipeline_overlap;
  bit [4:0] occupied_stages;
  int unsigned double_match_rs1, double_match_rs2;
  /* verilator lint_off UNUSEDSIGNAL */
  cpu02_debug_t previous_debug;
  /* verilator lint_on UNUSEDSIGNAL */
  bit previous_debug_valid;
  int unsigned checked_stall_holds;
  int unsigned wb_operand_captures, fetch_turnovers;

  /* verilator lint_off UNUSEDSIGNAL */
  function automatic bit writes_register(input bit [31:0] insn);
    if (insn[11:7] == 0) return 0;
    case(insn[6:0])
      7'h37,7'h17,7'h6f,7'h67,7'h03,7'h13,7'h33:return 1;
      default:return 0;
    endcase
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      previous_debug <= '0;
      previous_debug_valid <= 0;
    end else begin
      if (previous_debug_valid && !previous_debug.redirect && !previous_debug.trap_pending) begin
        if (previous_debug.stage_valid[0] && !previous_debug.if_fire &&
            (!debug_data.stage_valid[0] || {debug_data.if_seq,debug_data.if_pc,debug_data.if_insn} !==
             {previous_debug.if_seq,previous_debug.if_pc,previous_debug.if_insn}))
          $fatal(1,"IF buffer identity changed while held");
        if (previous_debug.id_stall &&
            (!debug_data.stage_valid[1] || {debug_data.id_seq,debug_data.id_pc,debug_data.id_insn} !==
             {previous_debug.id_seq,previous_debug.id_pc,previous_debug.id_insn}))
          $fatal(1,"ID identity changed while stalled");
        if (previous_debug.ex_stall &&
            (!debug_data.stage_valid[2] || {debug_data.ex_seq,debug_data.ex_pc,debug_data.ex_insn} !==
             {previous_debug.ex_seq,previous_debug.ex_pc,previous_debug.ex_insn}))
          $fatal(1,"EX identity changed while stalled");
        if (previous_debug.mem_stall && !previous_debug.mem_fire &&
            (!debug_data.stage_valid[3] || {debug_data.mem_seq,debug_data.mem_pc,debug_data.mem_insn} !==
             {previous_debug.mem_seq,previous_debug.mem_pc,previous_debug.mem_insn}))
          $fatal(1,"MEM identity changed while stalled");
        if (previous_debug.id_stall || previous_debug.ex_stall || previous_debug.mem_stall)
          checked_stall_holds <= checked_stall_holds+1;
      end
      previous_debug <= debug_data;
      previous_debug_valid <= 1;
      occupied_stages <= occupied_stages | debug_data.stage_valid;
      if ($countones(debug_data.stage_valid)>=3) pipeline_overlap <= pipeline_overlap+1;
      if (debug_data.load_use_stall) load_interlocks <= load_interlocks+1;
      if (debug_data.mem_stall) memory_stalls <= memory_stalls+1;
      if (debug_data.redirect) redirects <= redirects+1;
      if (debug_data.fetch_discard) stale_fetches <= stale_fetches+1;
      if (debug_data.forward_rs1==2 || debug_data.forward_rs2==2) forward_mem <= forward_mem+1;
      if (debug_data.forward_rs1==1 || debug_data.forward_rs2==1) forward_wb <= forward_wb+1;
      if (debug_data.ex_stall && (debug_data.forward_rs1==1 || debug_data.forward_rs2==1))
        wb_operand_captures <= wb_operand_captures+1;
      if (dependency_active && debug_data.ex_fire && debug_data.ex_pc==dependency_pc) begin
        dependency_executions <= dependency_executions+1;
        dependency_forward <= dependency_source==0 ? int'(debug_data.forward_rs1) : int'(debug_data.forward_rs2);
      end
      if (i_req_valid && i_req_ready && i_rsp_valid && i_rsp_ready) fetch_turnovers <= fetch_turnovers+1;
      if (debug_data.redirect && i_req_valid && !i_req_ready) redirect_held_fetch <= redirect_held_fetch+1;
      if (d_req_valid && d_req_write && !debug_data.store_authorized)
        $fatal(1,"Store request lacks older-instruction authorization");
      if (debug_data.stage_valid[2] && debug_data.stage_valid[3] && debug_data.stage_valid[4] &&
          writes_register(debug_data.mem_insn) && writes_register(debug_data.wb_insn) &&
          debug_data.mem_insn[11:7] == debug_data.wb_insn[11:7]) begin
        if (debug_data.ex_insn[19:15] == debug_data.mem_insn[11:7]) double_match_rs1 <= double_match_rs1+1;
        if (debug_data.ex_insn[24:20] == debug_data.mem_insn[11:7]) double_match_rs2 <= double_match_rs2+1;
      end
    end
  end

  function automatic bit [31:0] random_next(input bit [31:0] old_value);
    bit [31:0] x;
    x = old_value ^ (old_value << 13);
    x ^= x >> 17;
    x ^= x << 5;
    return x;
  endfunction

  function automatic bit [31:0] endpoint_word(input bit [31:0] address);
    bit [31:0] result;
    result = 0;
    if (address <= REF_MEM_BYTES-4)
      for (int b=0; b<4; b++) result[8*b +: 8] = memory[address+b];
    return result;
  endfunction

  // This independent instruction inspection is used only to choose an injected
  // error for the oracle's current memory access. Semantics remain in step().
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic bit reference_data_error(input cpu01_reference model);
    bit [31:0] insn, address, immediate;
    insn = model.get_word(model.pc);
    address = 0;
    immediate = 0;
    case (insn[6:0])
      7'h03: begin
        immediate = {{20{insn[31]}},insn[31:20]};
        address = model.regs[insn[19:15]] + immediate;
      end
      7'h23: begin
        immediate = {{20{insn[31]}},insn[31:25],insn[11:7]};
        address = model.regs[insn[19:15]] + immediate;
      end
      default: return 0;
    endcase
    return fail_data && ((address & 32'hfffffffc) == fail_data_addr);
  endfunction
  /* verilator lint_on UNUSEDSIGNAL */

  assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0;
  assign i_rsp_error = i_saved_error;
  assign i_rsp_rdata = i_saved_data;
  // The old I response may complete on the same edge as the next request.
  assign i_req_ready = rst_n && (!i_pending || (i_rsp_valid && i_rsp_ready)) &&
                       !(hold_i_request && i_req_addr == i_hold_addr && i_hold_left != 0) &&
                       (force_fast_i || !random_stalls || i_rng[1:0] != 0);
  assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0;
  assign d_rsp_error = d_saved_error;
  assign d_rsp_rdata = d_saved_data;
  assign d_req_ready = rst_n && !d_pending &&
                       !(hold_d_request && d_req_addr == d_hold_addr && d_hold_left != 0) &&
                       (force_fast_d || !random_stalls || d_rng[1:0] != 0);

  // Procedural queue operations and byte-memory updates are testbench actions.
  /* verilator lint_off BLKSEQ */
  always @(posedge clk or negedge rst_n) begin : endpoints
    data_access_t accepted;
    if (!rst_n) begin
      i_pending <= 0; d_pending <= 0;
      i_saved_addr <= 0; i_saved_data <= 0; i_saved_error <= 0;
      d_saved_addr <= 0; d_saved_data <= 0; d_saved_error <= 0;
      d_saved_write <= 0; d_saved_wdata <= 0; d_saved_wstrb <= 0;
      d_expected <= '0;
      i_delay_left <= 0; d_delay_left <= 0;
      i_requests <= 0; i_responses <= 0; d_requests <= 0; d_responses <= 0;
      writes <= 0; i_request_stalls <= 0; d_request_stalls <= 0;
      simultaneous_ports <= 0;
      held_i <= 0; held_d <= 0; held_i_addr <= 0; held_d_payload <= 0;
    end else begin
      i_rng <= random_next(i_rng);
      d_rng <= random_next(d_rng);
      if (held_i && (!i_req_valid || i_req_addr !== held_i_addr))
        $fatal(1,"Held instruction request changed across stall/redirect in %s",test_name);
      if (held_d && (!d_req_valid || {d_req_write,d_req_wstrb,d_req_addr,d_req_wdata} !== held_d_payload))
        $fatal(1,"Held data request changed in %s",test_name);
      held_i <= i_req_valid && !i_req_ready;
      held_d <= d_req_valid && !d_req_ready;
      held_i_addr <= i_req_addr;
      held_d_payload <= {d_req_write,d_req_wstrb,d_req_addr,d_req_wdata};
      if (i_req_valid && !i_req_ready) begin
        i_request_stalls <= i_request_stalls+1;
        total_i_stalls <= total_i_stalls+1;
        if (hold_i_request && i_req_addr == i_hold_addr && i_hold_left != 0)
          i_hold_left <= i_hold_left-1;
      end
      if (d_req_valid && !d_req_ready) begin
        d_request_stalls <= d_request_stalls+1;
        total_d_stalls <= total_d_stalls+1;
        if (hold_d_request && d_req_addr == d_hold_addr && d_hold_left != 0)
          d_hold_left <= d_hold_left-1;
      end
      if (i_pending && d_pending) begin
        simultaneous_ports <= simultaneous_ports+1;
        total_port_overlap <= total_port_overlap+1;
      end
      if (i_pending && i_delay_left != 0) i_delay_left <= i_delay_left-1;
      if (d_pending && d_delay_left != 0) d_delay_left <= d_delay_left-1;
      // Always discharge an older response before creating the next ownership.
      if (i_rsp_valid && i_rsp_ready) begin
        if (!i_pending) $fatal(1,"Unowned instruction response");
        if (i_saved_addr[1:0] != 0) $fatal(1,"Unaligned owned fetch %08h",i_saved_addr);
        i_pending <= 0;
        i_responses <= i_responses+1;
      end
      if (d_rsp_valid && d_rsp_ready) begin
        if (!d_pending) $fatal(1,"Unowned data response");
        if (d_saved_write !== d_expected.write || d_saved_addr !== d_expected.addr ||
            d_saved_wstrb !== d_expected.wstrb || (d_saved_write && d_saved_wdata !== d_expected.wdata))
          $fatal(1,"Data ownership payload changed before completion");
        if (d_rsp_error !== d_expected.error || (!d_saved_write && !d_rsp_error && d_rsp_rdata !== d_expected.rdata))
          $fatal(1,"Independent bus response differs from architectural plan in %s",test_name);
        if (!d_saved_error && d_saved_write)
          for (int b=0;b<4;b++)
            if (d_saved_wstrb[b]) memory[d_saved_addr+b] <= d_saved_wdata[8*b +: 8];
        d_pending <= 0;
        d_responses <= d_responses+1;
      end
      if (i_req_valid && i_req_ready) begin
        if (i_pending && !(i_rsp_valid && i_rsp_ready)) $fatal(1,"Multiple I requests outstanding");
        if (i_req_addr[1:0] != 0) $fatal(1,"Unaligned instruction bus beat");
        i_pending <= 1;
        i_saved_addr <= i_req_addr;
        i_saved_error <= i_req_addr > REF_MEM_BYTES-4 || (fail_fetch && i_req_addr == fail_fetch_addr);
        i_saved_data <= (i_req_addr > REF_MEM_BYTES-4 || (fail_fetch && i_req_addr == fail_fetch_addr)) ? 0 : endpoint_word(i_req_addr);
        i_delay_left <= (delay_i_at_addr && i_req_addr == i_slow_addr) ? i_slow_cycles :
                        ((force_fast_i || !random_stalls) ? 0 : ((i_rng>>8)%(max_delay+1)));
        i_requests <= i_requests+1;
      end
      if (d_req_valid && d_req_ready) begin
        if (d_pending) $fatal(1,"Multiple D requests outstanding");
        if (d_req_addr[1:0] != 0 || (!d_req_write && d_req_wstrb != 0))
          $fatal(1,"Malformed data bus beat");
        // Reject an unauthorized/wrong-path store BEFORE it can modify memory.
        if (expected_accesses.size() == 0) $fatal(1,"Unexpected data request (possibly wrong path) in %s addr=%08h",test_name,d_req_addr);
        accepted = expected_accesses.pop_front();
        if (d_req_addr !== accepted.addr || d_req_write !== accepted.write ||
            d_req_wstrb !== accepted.wstrb || (d_req_write && d_req_wdata !== accepted.wdata))
          $fatal(1,"Data request violates independently planned program order in %s addr=%08h expected=%08h",test_name,d_req_addr,accepted.addr);
        d_expected <= accepted;
        d_pending <= 1;
        d_saved_addr <= d_req_addr;
        d_saved_write <= d_req_write;
        d_saved_wdata <= d_req_wdata;
        d_saved_wstrb <= d_req_wstrb;
        d_saved_error <= d_req_addr > REF_MEM_BYTES-4 || (fail_data && d_req_addr == fail_data_addr);
        d_saved_data <= endpoint_word(d_req_addr);
        d_delay_left <= (delay_d_at_addr && d_req_addr == d_slow_addr) ? d_slow_cycles :
                        ((force_fast_d || !random_stalls) ? 0 : ((d_rng>>8)%(max_delay+1)));
        d_requests <= d_requests+1;
        if (d_req_write) writes <= writes+1;
      end
    end
  end
  /* verilator lint_on BLKSEQ */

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

  task automatic begin_test(input string name, input int unsigned scenario = 0);
    @(negedge clk);
    rst_n = 0;
    repeat (2) @(negedge clk);
    test_name = name;
    current_scenario = scenario;
    reference.reset_state();
    terminal_trace = '0;
    foreach (memory[i]) begin memory[i]=0; reference.memory[i]=0; end
    expected_accesses.delete();
    expected_data_count = 0;
    program_end = 0;
    fail_fetch = 0; fail_data = 0;
    fail_fetch_addr = 0; fail_data_addr = 0;
    force_fast_i = 0; force_fast_d = 0;
    hold_i_request = 0; hold_d_request = 0;
    i_hold_addr = 0; d_hold_addr = 0; i_hold_left = 0; d_hold_left = 0;
    delay_i_at_addr = 0; delay_d_at_addr = 0;
    i_slow_addr = 0; d_slow_addr = 0; i_slow_cycles = 0; d_slow_cycles = 0;
    metamorphic_mode = 0; metamorphic_index = 0;
    dependency_active=0;dependency_pc=0;dependency_source=0;
    dependency_executions=0;dependency_retirements=0;dependency_forward=0;
    reset_prelude_active=0;reset_zero_mask=0;reset_dirty_mask=0;
  endtask

  // Precompute an architectural data-transaction permission list. This catches
  // wrong-path stores at request acceptance, not just after final memory differs.
  task automatic prepare_access_plan();
    cpu01_reference planner;
    /* verilator lint_off UNUSEDSIGNAL */
    cpu01_retire_t expected;
    data_access_t access_record;
    bit [31:0] instruction, store_value;
    /* verilator lint_on UNUSEDSIGNAL */
    int unsigned lane, size;
    bit finished;
    planner = new();
    foreach (memory[i]) planner.memory[i] = reference.memory[i];
    expected_accesses.delete();
    finished = 0;
    for (int n=0;n<100000;n++) begin
      instruction = planner.get_word(planner.pc);
      store_value = planner.regs[instruction[24:20]];
      expected = planner.step(fail_fetch && planner.pc == fail_fetch_addr,
                              reference_data_error(planner));
      if (expected.mem_rmask != 0 || expected.mem_wmask != 0 ||
          (expected.trap && (expected.cause == 5 || expected.cause == 7))) begin
        access_record = '0;
        access_record.write = instruction[6:0] == 7'h23;
        access_record.error = expected.trap;
        if (!expected.trap) begin
          access_record.addr = expected.mem_addr & 32'hfffffffc;
          access_record.wdata = expected.mem_wdata;
          access_record.wstrb = expected.mem_wmask;
          access_record.rdata = expected.mem_rdata;
        end else begin
          access_record.addr = expected.tval & 32'hfffffffc;
          if (access_record.write) begin
            lane = int'(expected.tval[1:0]);
            size = 1 << instruction[13:12];
            access_record.wstrb = 4'(((1<<size)-1)<<lane);
            access_record.wdata = store_value << (8*lane);
          end
        end
        expected_accesses.push_back(access_record);
      end
      if (planner.halted) begin finished=1; break; end
    end
    if (!finished) $fatal(1,"Test image does not terminate in independent planner: %s",test_name);
    expected_data_count = unsigned'(expected_accesses.size());
  endtask

  task automatic compare_event();
    cpu01_retire_t expected, observed;
    expected = reference.step(fail_fetch && reference.pc == fail_fetch_addr,
                              reference_data_error(reference));
    observed = trace_data;
    if (mutate_trace && !mutation_done && observed.rd_we) begin
      observed.rd_wdata ^= 32'h1;
      mutation_done = 1;
      $display("MUTATION_TRIGGERED CPU02 retirement-data checker");
    end
    comparisons++;
    if (observed !== expected) begin
      $display("Mismatch test=%s order=%0d pc=%08h insn=%08h",test_name,
               expected.order,expected.pc,expected.insn);
      $display("DUT pc=%08h next=%08h rd_we=%0b rd=%0d value=%08h trap=%0b cause=%0d tval=%08h",
               observed.pc,observed.next_pc,observed.rd_we,observed.rd_addr,
               observed.rd_wdata,observed.trap,observed.cause,observed.tval);
      $display("REF pc=%08h next=%08h rd_we=%0b rd=%0d value=%08h trap=%0b cause=%0d tval=%08h",
               expected.pc,expected.next_pc,expected.rd_we,expected.rd_addr,
               expected.rd_wdata,expected.trap,expected.cause,expected.tval);
      $display("DUT memory addr=%08h rmask=%x wmask=%x rdata=%08h wdata=%08h",
               observed.mem_addr,observed.mem_rmask,observed.mem_wmask,observed.mem_rdata,observed.mem_wdata);
      $display("REF memory addr=%08h rmask=%x wmask=%x rdata=%08h wdata=%08h",
               expected.mem_addr,expected.mem_rmask,expected.mem_wmask,expected.mem_rdata,expected.mem_wdata);
      $fatal(1,"Architectural retirement mismatch");
    end
    if (observed.rd_we && observed.rd_addr == 0) $fatal(1,"x0 write");
    if(dependency_active && observed.pc==dependency_pc) begin
      if(observed.trap || !observed.rd_we)
        $fatal(1,"Dependency consumer did not retire a valid architectural result");
      dependency_retirements++;
    end
    if(reset_prelude_active && observed.pc<248) begin
      if(observed.pc<124) begin
        if(!observed.rd_we || observed.rd_addr!=5'(observed.pc/4+1) || observed.rd_wdata!=0)
          $fatal(1,"CPU02_RESET_GPR: reset did not clear every architectural register");
        reset_zero_mask[observed.rd_addr]=1;
      end else begin
        if(!observed.rd_we || observed.rd_addr!=5'((observed.pc-124)/4+1) ||
           observed.rd_wdata!=32'(observed.rd_addr))
          $fatal(1,"CPU02_RESET_GPR: dirty-register prelude was not observed");
        reset_dirty_mask[observed.rd_addr]=1;
      end
    end
    if (observed.trap) terminal_trace = observed;
    if (metamorphic_mode == 1) baseline_trace.push_back(observed);
    if (metamorphic_mode == 2) begin
      if (metamorphic_index >= unsigned'(baseline_trace.size()) || observed !== baseline_trace[metamorphic_index])
        $fatal(1,"Metamorphic trace differs at event %0d",metamorphic_index);
      metamorphic_index++;
      metamorphic_events++;
    end
  endtask

  task automatic run_test(input int unsigned timeout_cycles = 200000);
    int unsigned start_comparisons;
    bit finished;
    bit [63:0] stopped_cycles;
    start_comparisons = comparisons;
    finished = 0;
    prepare_access_plan();
    @(negedge clk); rst_n=1;
    for (int unsigned tick=0;tick<timeout_cycles;tick++) begin
      @(negedge clk);
      if (trace_data.valid) compare_event();
      if (halted) begin
        if (!reference.halted) $fatal(1,"Halt without a terminal architectural trace");
        if (!terminal_trace.valid || trap_pc !== terminal_trace.pc || trap_cause !== terminal_trace.cause ||
            trap_value !== terminal_trace.tval || instret !== reference.order)
          $fatal(1,"Trap PC or successful-retirement count differs");
        // The terminal trace may precede halted while wrong-path I traffic drains.
        if (i_pending || d_pending || i_requests != i_responses || d_requests != d_responses)
          $fatal(1,"Halt with uncompleted memory ownership");
        if (d_requests != expected_data_count || expected_accesses.size()!=0)
          $fatal(1,"Data permission list not consumed exactly once");
        foreach (memory[i])
          if (memory[i] !== reference.memory[i]) $fatal(1,"Final byte-memory mismatch at %08h",i);
        if (metamorphic_mode == 2 && metamorphic_index != unsigned'(baseline_trace.size()))
          $fatal(1,"Metamorphic trace length differs");
        stopped_cycles = cycles;
        repeat (3) begin
          @(negedge clk);
          if (i_req_valid || d_req_valid || trace_data.valid || cycles !== stopped_cycles)
            $fatal(1,"Terminal halt is not quiescent");
        end
        tests++;
        if (current_scenario != 0) scenario_hits[current_scenario]++;
        $display("PASS %-44s CPU02-V%03d retired=%0d cycles=%0d ifetch=%0d data=%0d writes=%0d istall=%0d dstall=%0d overlap=%0d compared=%0d",
                 test_name,current_scenario,instret,cycles,i_requests,d_requests,writes,
                 i_request_stalls,d_request_stalls,simultaneous_ports,comparisons-start_comparisons);
        finished=1;
        break;
      end
    end
    if (!finished) $fatal(1,"Watchdog expired in %s stages=%b",test_name,debug_data.stage_valid);
    if (comparisons == start_comparisons) $fatal(1,"Vacuous test without retirement or trap");
  endtask

  task automatic illegal_test(input string name,input bit [31:0] instruction);
    begin_test(name);
    emit(instruction);
    run_test();
    if (trap_cause != 2 || instret != 0 || d_requests != 0)
      $fatal(1,"Illegal instruction caused architectural/data side effects");
  endtask

  // Fast instruction return is essential for nonvacuous pipeline hazards. Data
  // delay remains independently controlled even in +NO_STALLS runs.
  task automatic hazard_timing();
    force_fast_i=1;
    force_fast_d=1;
  endtask

  task automatic make_mixed_program(input int unsigned count);
    int selector, rd, rs1, rs2, f3, f7, offset;
    for (int r=1;r<29;r++) begin program_rng=random_next(program_rng);li(r,program_rng);end
    li(30,32'h8000);
    for(int i=0;i<256;i++) begin program_rng=random_next(program_rng);put_word(32'h8000+4*i,program_rng);end
    for(int i=0;i<int'(count);i++) begin
      program_rng=random_next(program_rng);
      selector=int'(program_rng%16);
      rd=int'((program_rng>>6)%29);rs1=int'((program_rng>>12)%29);rs2=int'((program_rng>>18)%29);
      case(selector)
        0,1,2,3,4,5,6,7: begin
          f3=selector;f7=((f3==0 || f3==5) && program_rng[30])?32:0;
          emit(enc_r(f7,rs2,rs1,f3,rd));
        end
        8,9,10:begin
          f3=int'((program_rng>>25)%8);offset=int'(program_rng[11:0]);
          if(f3==1)offset&=31;
          if(f3==5)offset=(offset&31)+(program_rng[31]?1024:0);
          emit(enc_i(offset,rs1,f3,rd));
        end
        11:begin offset=int'((program_rng>>10)%256)*4;emit(enc_s(offset,rs2,30,2));end
        12:begin offset=int'((program_rng>>10)%1024);emit(enc_s(offset,rs2,30,0));end
        13:begin offset=int'((program_rng>>10)%256)*4;emit(enc_i(offset,30,2,rd,7'h03));end
        14:begin offset=int'((program_rng>>10)%1024);emit(enc_i(offset,30,0,rd,7'h03));end
        default:emit(enc_b(8,rs2,rs1,0));
      endcase
    end
    emit(32'h00000013);emit(32'h00100073);
  endtask

  initial begin : suite
    bit [31:0] corners [8];
    int immediates [5];
    int f3,f7,rs1,rs2,rd,selector,offset;
    int unsigned saved_program_end, cancel_ticks;
    int unsigned before_load_stalls, before_discards, before_held_redirects;
    int unsigned before_double1, before_double2;
    int unsigned before_wb_capture;
    bit reset_condition;
    clk=0;rst_n=0;
    reference=new();
    tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;
    load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;
    occupied_stages=0;double_match_rs1=0;double_match_rs2=0;
    checked_stall_holds=0;
    wb_operand_captures=0;fetch_turnovers=0;
    metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");
    foreach(scenario_hits[i])scenario_hits[i]=0;
    foreach(dependency_hits[i,j])dependency_hits[i][j]=0;
    foreach(dependency_cells[i,j,k,l,m])dependency_cells[i][j][k][l][m]=0;
    foreach(reset_hits[i])reset_hits[i]=0;
    test_name="startup";
    if($value$plusargs("SEED=%d",seed))begin end
    if($value$plusargs("MAX_DELAY=%d",max_delay))begin end
    if(max_delay>1024)$fatal(1,"MAX_DELAY must be at most 1024 for bounded watchdogs");
    if($test$plusargs("NO_STALLS"))random_stalls=0;
    i_rng=(32'h31415926^seed)|1;
    d_rng=(32'h27182818^seed)|1;
    program_rng=seed|32'h100;
    if($test$plusargs("VCD"))begin
      $dumpfile("build/cpu02/cpu02.vcd");
      $dumpvars(0,cpu02_tb);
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
      if (d_requests!=0) $fatal(1,"Misaligned data access reached bus");
    end
    begin_test("taken_branch_misaligned"); emit(enc_b(2,0,0,0)); run_test();
    begin_test("jal_misaligned_no_link"); emit(enc_j(2,1)); run_test();
    begin_test("jalr_misaligned_after_bit0"); emit(enc_i(3,0,0,1,7'h67)); run_test();
    for (int fault=0; fault<3; fault++) begin
      begin_test($sformatf("bus_error_%0d",fault));
      if (fault==0) begin fail_fetch=1; fail_data_addr=0; emit(32'h00100073); end
      else begin
        fail_data=1; fail_data_addr=32'h8000; li(1,32'h8000); li(2,32'h1234);
        if (fault==1) emit(enc_i(0,1,2,0,7'h03)); // Fault even with rd=x0.
        else emit(enc_s(0,2,1,2));
      end
      run_test();
    end

    // V001: existing hand-calculated distance witnesses remain as independent
    // controls alongside the larger executed ALU/source/alias/timing product.
    for(int distance=1;distance<=4;distance++)begin
      for(int source=0;source<2;source++)begin
        begin_test($sformatf("dependency_distance_%0d_source_%0d",distance,source),1);
        hazard_timing();
        emit(enc_i(3,0,0,2));
        emit(enc_i(41,0,0,1));
        for(int gap=1;gap<distance;gap++)emit(enc_i(gap,0,0,20+gap));
        if(source==0)emit(enc_r(32,2,1,0,3));
        else emit(enc_r(32,1,2,0,3));
        emit(enc_r(0,3,3,0,4));
        emit(enc_i(99,0,0,0));
        emit(enc_r(0,0,4,0,5));
        emit(32'h00100073);
        run_test();
        if(reference.regs[3] !== (source==0?32'd38:32'hffffffda))
          $fatal(1,"Hand-calculated dependency result differs");
        dependency_hits[distance-1][source]++;
      end
    end

    // Each cell executes one identified consumer and checks its retirement
    // against the independent ISA model. The selected forwarding source is an
    // observation, never the arithmetic oracle. Delayed-MEM cells require a
    // real memory stall, so a generated program label cannot claim pressure.
    for(int distance=1;distance<=4;distance++) begin
      for(int source=0;source<2;source++) begin
        for(int operation=0;operation<10;operation++) begin
          for(int alias_kind=0;alias_kind<3;alias_kind++) begin
            for(int pressure=0;pressure<2;pressure++) begin
              int unsigned before_memory_stalls;
              begin_test($sformatf("dependency_alu_%0d_distance_%0d_source_%0d_alias_%0d_pressure_%0d",
                operation,distance,source,alias_kind,pressure),1);
              hazard_timing();
              li(30,32'h8000);put_word(32'h8000,32'h76543210);
              emit(enc_i(3,0,0,2));
              if(pressure!=0) begin
                delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=23;
                emit(enc_i(0,30,2,9,7'h03));
              end
              emit(enc_i(41,0,0,1));
              for(int gap=1;gap<distance;gap++) emit(enc_i(gap,0,0,20+gap));
              case(operation)
                0:begin f3=0;f7=0;end
                1:begin f3=0;f7=32;end
                2:begin f3=1;f7=0;end
                3:begin f3=2;f7=0;end
                4:begin f3=3;f7=0;end
                5:begin f3=4;f7=0;end
                6:begin f3=5;f7=0;end
                7:begin f3=5;f7=32;end
                8:begin f3=6;f7=0;end
                default:begin f3=7;f7=0;end
              endcase
              rd=alias_kind==0?3:(alias_kind==1?1:2);
              dependency_pc=program_end;dependency_source=unsigned'(source);
              dependency_active=1;
              emit(enc_r(f7,source==0?2:1,source==0?1:2,f3,rd));
              emit(enc_i(0,rd,0,10));emit(32'h00100073);
              before_memory_stalls=memory_stalls;
              run_test();
              if(dependency_executions!=1 || dependency_retirements!=1 || dependency_forward>2)
                $fatal(1,"Dependency cell lacks one executed and independently checked consumer");
              if(pressure!=0 && memory_stalls==before_memory_stalls)
                $fatal(1,"Dependency pressure cell did not observe a memory stall");
              dependency_cells[distance-1][source][operation][alias_kind][pressure]++;
              $display("COVER CPU02_DEPENDENCY distance=%0d source=%0d operation=%0d alias=%0d pressure=%0d forwarding=%0d execute=%0d retirement=%0d",
                distance,source,operation,alias_kind,pressure,dependency_forward,dependency_executions,dependency_retirements);
            end
          end
        end
      end
    end

    // A WB value must be retained by EX while unrelated MEM traffic stalls it.
    before_wb_capture=wb_operand_captures;
    begin_test("wb_operand_survives_unrelated_mem_wait",1);hazard_timing();
    li(30,32'h8000);put_word(32'h8000,32'd99);
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=29;
    emit(enc_i(41,0,0,5));
    emit(enc_i(0,30,2,9,7'h03));
    emit(enc_r(0,5,5,0,6));
    emit(enc_s(4,6,30,2));emit(32'h00100073);run_test();
    if(reference.regs[6]!=82 || wb_operand_captures==before_wb_capture)
      $fatal(1,"WB operand was not captured and preserved across unrelated MEM wait");

    // V002: newest result wins when both older pipeline stages name x1.
    before_double1=double_match_rs1;before_double2=double_match_rs2;
    begin_test("youngest_of_two_writers_both_sources",2);hazard_timing();
    for(int chain=0;chain<16;chain++)begin
      emit(enc_i(chain+1,0,0,1));
      emit(enc_i(chain+101,0,0,1));
      emit(enc_r(0,1,1,0,3));
      emit(enc_i(1,3,0,4));
    end
    emit(32'h00100073);run_test();
    if(reference.regs[3]!=232 || reference.regs[4]!=233)$fatal(1,"Youngest writer result differs");
    if(double_match_rs1==before_double1 || double_match_rs2==before_double2)
      $fatal(1,"V002 never exercised two matching older writers");

    // V003: arithmetic, branch, address, and store-data consumers of a load.
    before_load_stalls=load_interlocks;
    for(int consumer=0;consumer<5;consumer++)begin
      begin_test($sformatf("load_use_consumer_%0d",consumer),3);hazard_timing();
      li(30,32'h8000);put_word(32'h8000,consumer==3?32'h8100:32'd77);
      put_word(32'h8100,32'hfeedbeef);
      delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=11;
      emit(enc_i(0,30,2,1,7'h03));
      case(consumer)
        0:emit(enc_r(0,0,1,0,2));
        1:emit(enc_r(32,1,0,0,2));
        2:begin emit(enc_b(8,1,1,0));emit(32'hffffffff);end
        3:emit(enc_i(0,1,2,2,7'h03));
        default:emit(enc_s(4,1,30,2));
      endcase
      emit(32'h00100073);run_test();
    end
    if(load_interlocks==before_load_stalls)$fatal(1,"V003 load interlock never observed");

    // V004: independent address and data producers, followed by byte masks.
    begin_test("store_address_and_data_forwarding",4);hazard_timing();
    li(30,32'h8000);
    emit(enc_i(16,30,0,1));emit(enc_i(123,0,0,2));emit(enc_s(0,2,1,2));
    emit(enc_i(20,30,0,1));emit(enc_s(0,2,1,2));
    emit(enc_i(45,0,0,2));emit(enc_s(1,2,1,0));
    emit(enc_i(0,1,2,3,7'h03));
    emit(32'h00100073);run_test();
    if(reference.regs[3]!=32'h00002d7b)$fatal(1,"Store address/data/lane result differs");

    // V005: a taken branch kills each type of younger side effect/fault.
    for(int wrong=0;wrong<4;wrong++)begin
      begin_test($sformatf("taken_branch_kills_younger_%0d",wrong),5);hazard_timing();
      li(30,32'h9000);emit(enc_i(55,0,0,1));
      offset=int'(program_end);
      emit(enc_b(16,0,0,0));
      case(wrong)
        0:emit(enc_i(88,0,0,2));
        1:emit(enc_s(0,1,30,2));
        2:emit(32'hffffffff);
        default:begin fail_fetch=1;fail_fetch_addr=program_end;emit(32'h00100073);end
      endcase
      emit(enc_s(0,1,30,2));emit(32'hffffffff);
      emit(enc_i(9,0,0,3));emit(32'h00100073);
      run_test();
      if(d_requests!=0 || reference.regs[2]!=0 || reference.regs[3]!=9)
        $fatal(1,"Wrong-path side effect survived redirect at %08h",offset);
    end

    // V006: older load error dominates younger branch, stores, and illegal word.
    for(int younger=0;younger<3;younger++)begin
      begin_test($sformatf("older_load_fault_younger_%0d",younger),6);hazard_timing();
      li(30,32'h8000);emit(enc_i(17,0,0,7));
      fail_data=1;fail_data_addr=32'h8000;
      delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=19;
      emit(enc_i(0,30,2,1,7'h03));
      case(younger)
        0:emit(enc_b(12,0,0,0));
        1:emit(enc_s(4,7,30,2));
        default:emit(32'hffffffff);
      endcase
      emit(enc_s(8,7,30,2));emit(enc_i(99,0,0,7));emit(32'h00100073);
      run_test();
      if(trap_cause!=5 || writes!=0 || reference.regs[7]!=17 || d_requests!=1)
        $fatal(1,"Older fault did not preserve precise state");
    end

    // V007: held D request and I request while a younger branch waits behind load.
    begin_test("dual_backpressure_then_branch_redirect",7);hazard_timing();
    li(30,32'h8000);put_word(32'h8000,32'd19);
    hold_d_request=1;d_hold_addr=32'h8000;d_hold_left=13;
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=17;
    emit(enc_i(0,30,2,1,7'h03));
    emit(enc_b(12,1,1,0));
    hold_i_request=1;i_hold_addr=program_end;i_hold_left=19;
    emit(enc_s(4,1,30,2));emit(32'hffffffff);
    emit(enc_i(23,1,0,2));emit(32'h00100073);run_test();
    if(d_request_stalls==0 || i_request_stalls==0 || reference.regs[2]!=42)
      $fatal(1,"V007 did not exercise both bus backpressure paths");

    // V008: a request already presented cannot be retracted on redirect.
    before_discards=stale_fetches;before_held_redirects=redirect_held_fetch;
    begin_test("redirect_with_immutable_held_fetch",8);hazard_timing();
    emit(enc_b(16,0,0,0));
    hold_i_request=1;i_hold_addr=4;i_hold_left=21;
    delay_i_at_addr=1;i_slow_addr=4;i_slow_cycles=9;
    fail_fetch=1;fail_fetch_addr=4;
    emit(32'hffffffff);emit(32'hffffffff);emit(32'hffffffff);
    emit(enc_i(42,0,0,1));emit(32'h00100073);run_test();
    if(reference.regs[1]!=42 || stale_fetches==before_discards || redirect_held_fetch==before_held_redirects)
      $fatal(1,"V008 held/late killed fetch was not observed");

    begin_test("accepted_late_wrong_path_fetch",8);hazard_timing();
    emit(enc_b(16,0,0,0));
    delay_i_at_addr=1;i_slow_addr=4;i_slow_cycles=17;
    emit(enc_s(0,1,0,2));emit(32'hffffffff);emit(32'hffffffff);
    emit(enc_i(73,0,0,1));emit(32'h00100073);run_test();
    if(d_requests!=0 || reference.regs[1]!=73)$fatal(1,"Late fetch response attached to redirected PC");

    // V009: independent ports, memory ordering, FENCE, and persistent requests.
    begin_test("mixed_memory_fence_resource_pressure",9);hazard_timing();
    li(30,32'h8000);
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=7;
    for(int k=0;k<32;k++)begin
      emit(enc_i(k+1,0,0,1));emit(enc_s(0,1,30,2));
      emit(32'h0ff0000f);emit(enc_i(0,30,2,2,7'h03));
      emit(enc_r(0,1,2,0,3));emit(enc_s(4,3,30,2));
      emit(enc_j(8,4));emit(32'hffffffff);
    end
    emit(32'h00100073);run_test();
    if(reference.regs[3]!=64 || simultaneous_ports==0)$fatal(1,"V009 no real split-port overlap");

    // V010: ALU/load control operands, JALR alias and odd-target low-bit clearing.
    for(int target_source=0;target_source<2;target_source++)begin
      begin_test($sformatf("jalr_new_target_source_%0d",target_source),10);hazard_timing();
      if(target_source==0)begin
        emit(enc_i(17,0,0,1));emit(enc_i(0,1,0,1,7'h67));
      end else begin
        li(30,32'h8000);put_word(32'h8000,32'd25);
        emit(enc_i(0,30,2,1,7'h03));emit(enc_i(0,1,0,1,7'h67));
      end
      emit(32'hffffffff);emit(enc_s(0,1,0,2));
      emit(enc_i(31,0,0,2));emit(32'h00100073);run_test();
      if(reference.regs[2]!=31 || d_requests!=unsigned'(target_source))
        $fatal(1,"JALR new target/source alias failed");
    end
    begin_test("branch_new_alu_value_signed_and_unsigned",10);hazard_timing();
    emit(enc_i(-1,0,0,1));emit(enc_i(1,0,0,2));
    emit(enc_b(8,2,1,4));emit(32'hffffffff);
    emit(enc_b(8,2,1,6));emit(enc_i(37,0,0,3));
    emit(enc_b(2,2,1,0));emit(32'h00100073);run_test();
    if(reference.regs[3]!=37)$fatal(1,"Dependent branch comparison wrong");

    // V011: compare complete DUT retirement traces, same image, two timings.
    begin_test("metamorphic_fast_image",11);hazard_timing();
    make_mixed_program(800);
    foreach(memory[i])saved_image[i]=memory[i];saved_program_end=program_end;
    baseline_trace.delete();metamorphic_mode=1;run_test();
    begin_test("metamorphic_delayed_identical_image",11);
    foreach(memory[i])begin memory[i]=saved_image[i];reference.memory[i]=saved_image[i];end
    program_end=saved_program_end;
    // Deterministic latency remains different even when +NO_STALLS is selected.
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=23;
    delay_i_at_addr=1;i_slow_addr=0;i_slow_cycles=13;
    metamorphic_mode=2;run_test();
    if(metamorphic_events==0)$fatal(1,"No metamorphic events compared");

    // V012: reset both endpoint domains. Outstanding traffic is cancelled by
    // contract; injecting a stale response after reset would violate that contract.
    for(int phase=0;phase<10;phase++)begin
      begin_test($sformatf("reset_setup_phase_%0d",phase),12);hazard_timing();
      // Expose every reset value before writing it, then give every register a
      // distinct nonzero value. The same sequence is checked after restart.
      for(int r=1;r<32;r++) emit(enc_i(0,r,0,r));
      for(int r=1;r<32;r++) emit(enc_i(r,0,0,r));
      reset_prelude_active=1;
      li(30,32'h8000);put_word(32'h8000,32'd40);
      emit(enc_i(0,30,2,1,7'h03));
      emit(enc_i(2,1,0,2));emit(enc_s(4,2,30,2));
      emit(enc_b(12,0,0,0));emit(32'hffffffff);emit(32'hffffffff);
      emit(enc_i(42,0,0,3));emit(32'h00100073);
      if(phase==0)begin hold_i_request=1;i_hold_addr=248;i_hold_left=40;end
      if(phase==1)begin delay_i_at_addr=1;i_slow_addr=248;i_slow_cycles=40;end
      if(phase==6)begin hold_d_request=1;d_hold_addr=32'h8000;d_hold_left=40;end
      if(phase==7)begin delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=40;end
      prepare_access_plan();
      @(negedge clk);rst_n=1;
      cancel_ticks=0;reset_condition=0;
      while(cancel_ticks<1000 && !reset_condition)begin
        @(negedge clk);cancel_ticks++;
        if(trace_data.valid) compare_event();
        case(phase)
          0:reset_condition=i_req_valid && !i_req_ready;
          1:reset_condition=i_pending && !i_rsp_valid;
          2:reset_condition=debug_data.stage_valid[1];
          3:reset_condition=debug_data.stage_valid[2];
          4:reset_condition=debug_data.stage_valid[3];
          5:reset_condition=debug_data.stage_valid[4];
          6:reset_condition=d_req_valid && !d_req_ready;
          7:reset_condition=d_pending && !d_rsp_valid;
          8:reset_condition=debug_data.stage_valid[0];
          default:reset_condition=debug_data.redirect;
        endcase
        reset_condition=reset_condition && reset_zero_mask==32'hfffffffe &&
          reset_dirty_mask==32'hfffffffe;
      end
      if(!reset_condition)$fatal(1,"Reset phase %0d was never reached",phase);
      $display("COVER CPU02_RESET phase=%0d epoch=before zero_mask=%08x dirty_mask=%08x occupied=%b redirect=%0b ipending=%0b dpending=%0b",
        phase,reset_zero_mask,reset_dirty_mask,debug_data.stage_valid,debug_data.redirect,i_pending,d_pending);
      reset_hits[phase]++;
      rst_n=0; // Reset at the observed phase, before another active clock edge.
      // begin_test resets both agents and the independent architectural state.
      begin_test($sformatf("restart_after_reset_phase_%0d",phase),12);hazard_timing();
      for(int r=1;r<32;r++) emit(enc_i(0,r,0,r));
      for(int r=1;r<32;r++) emit(enc_i(r,0,0,r));
      reset_prelude_active=1;
      emit(enc_i(42,0,0,1));emit(enc_i(1,1,0,2));emit(32'h00100073);run_test();
      if(reference.regs[1]!=42 || reference.regs[2]!=43 || instret!=64 ||
         reset_zero_mask!=32'hfffffffe || reset_dirty_mask!=32'hfffffffe)
        $fatal(1,"Reset did not establish a clean architectural restart");
      $display("COVER CPU02_RESET phase=%0d epoch=after zero_mask=%08x dirty_mask=%08x retired=%0d",
        phase,reset_zero_mask,reset_dirty_mask,instret);
    end

    for(int op=0;op<40;op++)begin
      if(reference.op_hits[op]==0)$fatal(1,"Missing operation %s",reference.op_name(op));
      $display("COVER %-7s %0d",reference.op_name(op),reference.op_hits[op]);
    end
    for(int id=1;id<=12;id++)begin
      if(scenario_hits[id]==0)$fatal(1,"Missing CPU02-V%03d",id);
      $display("COVER CPU02-V%03d %0d",id,scenario_hits[id]);
    end
    foreach(dependency_hits[i,j])
      if(dependency_hits[i][j]==0)$fatal(1,"Missing dependency distance/source bin");
    foreach(dependency_cells[i,j,k,l,m])
      if(dependency_cells[i][j][k][l][m]!=1)$fatal(1,"Missing or repeated dependency ALU/source/alias/pressure cell");
    foreach(reset_hits[i])
      if(reset_hits[i]==0)$fatal(1,"Missing reset phase %0d",i);
    if(occupied_stages!=5'b11111 || pipeline_overlap==0 || forward_mem==0 || forward_wb==0 ||
       load_interlocks==0 || memory_stalls==0 || redirects==0 || stale_fetches==0 ||
       redirect_held_fetch==0 || total_port_overlap==0 || total_i_stalls==0 || total_d_stalls==0 ||
       wb_operand_captures==0 || fetch_turnovers==0)
      $fatal(1,"Pipeline mechanism coverage is vacuous");
    $display("COVER CPU02 mechanisms mem_forward=%0d wb_forward=%0d load_interlocks=%0d memory_stalls=%0d redirects=%0d stale_fetches=%0d redirect_held_fetch=%0d pipeline_overlap=%0d port_overlap=%0d double_match_rs1=%0d double_match_rs2=%0d occupied=%b metamorphic_events=%0d reset_phases=10/10 stall_holds=%0d wb_operand_captures=%0d fetch_turnovers=%0d",
             forward_mem,forward_wb,load_interlocks,memory_stalls,redirects,stale_fetches,
             redirect_held_fetch,pipeline_overlap,total_port_overlap,double_match_rs1,double_match_rs2,
             occupied_stages,metamorphic_events,checked_stall_holds,wb_operand_captures,fetch_turnovers);
    $display("PASS CPU02 tests=%0d compared_events=%0d base_operations=40/40 illegal_encodings=%0d seed=%0d stalls=%0d max_delay=%0d",
             tests,comparisons,reference.illegal_hits,seed,random_stalls,max_delay);
    $finish;
  end
endmodule
