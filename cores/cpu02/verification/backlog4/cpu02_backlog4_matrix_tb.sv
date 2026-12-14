`timescale 1ns/1ps
// Standalone SV regression. The architectural oracle is unchanged CPU1 code;
// none of the checking below calls the DUT decoder, ALU, or forwarding logic.
module cpu02_backlog4_matrix_tb;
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

  assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0 && !matrix_block_ir;
  assign i_rsp_error = i_saved_error;
  assign i_rsp_rdata = i_saved_data;
  // The old I response may complete on the same edge as the next request.
  assign i_req_ready = rst_n && (!i_pending || (i_rsp_valid && i_rsp_ready)) &&
                       !(hold_i_request && i_req_addr == i_hold_addr && i_hold_left != 0) &&
                       (force_fast_i || !random_stalls || i_rng[1:0] != 0) && !matrix_block_iq;
  assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0 && !matrix_block_dr;
  assign d_rsp_error = d_saved_error;
  assign d_rsp_rdata = d_saved_data;
  assign d_req_ready = rst_n && !d_pending &&
                       !(hold_d_request && d_req_addr == d_hold_addr && d_hold_left != 0) &&
                       (force_fast_d || !random_stalls || d_rng[1:0] != 0) && !matrix_block_dq;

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

  // Finite observation of production pre-edge state. Endpoints are independently
  // gated; every eighth cycle releases all gates to retain bounded fairness.
  int matrix_tick,matrix_seed,matrix_profile,matrix_mode;
  bit matrix_active;
  bit matrix_block_iq,matrix_block_ir,matrix_block_dq,matrix_block_dr;
  int matrix_counts[2][32][16];
  int matrix_first[2][32][3][3];
  int reset_mask,reset_redirect,reset_i,reset_d,reset_seed,reset_profile,reset_tick;
  int reset_cases;
  bit matrix_mutate_reset;
  function automatic int matrix_i_state();
    if(i_req_valid&&i_req_ready)return 1;
    if(i_pending)return 2;
    return 0;
  endfunction
  function automatic int matrix_d_state();
    if(d_req_valid&&d_req_ready)return 1;
    if(d_pending)return 2;
    return 0;
  endfunction
  always_comb begin
    matrix_block_iq=0;matrix_block_ir=0;matrix_block_dq=0;matrix_block_dr=0;
    if(matrix_active && matrix_profile!=0 && matrix_tick%8!=7)begin
      matrix_block_iq=matrix_profile!=2 && (i_rng[3:0]<4'(matrix_profile+1));
      matrix_block_ir=matrix_profile!=1 && (i_rng[7:4]<4'(matrix_profile+1));
      matrix_block_dq=matrix_profile!=4 && (d_rng[3:0]<4'(matrix_profile+2));
      matrix_block_dr=matrix_profile!=3 && (d_rng[7:4]<4'(matrix_profile+2));
    end
  end
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&matrix_active)begin
    int stallv,mask,red,iq,dq;
    stallv=int'({debug_data.load_use_stall,debug_data.mem_stall,debug_data.ex_stall,debug_data.id_stall});
    mask=int'(debug_data.stage_valid);red=int'(debug_data.redirect);
    iq=matrix_i_state();dq=matrix_d_state();
    matrix_counts[red][mask][stallv]++;
    if(matrix_mode==0 && matrix_first[red][mask][iq][dq]==0)begin
      matrix_first[red][mask][iq][dq]=1;
      $display("CPU02_RESET_WITNESS redirect=%0d mask=%0d i=%0d d=%0d seed=%0d profile=%0d tick=%0d",red,mask,iq,dq,matrix_seed,matrix_profile,matrix_tick);
    end
    if(debug_data.redirect&&stallv!=0)$fatal(1,"CPU02_MATRIX_REDIRECT_STALL");
    if(dq!=0&&!debug_data.stage_valid[3])$fatal(1,"CPU02_MATRIX_DATA_OWNER");
    if(dq==2&&debug_data.stage_valid[4])$fatal(1,"CPU02_MATRIX_PENDING_WB");
    if(red!=0&&dq!=0)$fatal(1,"CPU02_MATRIX_REDIRECT_DATA");
    matrix_tick++;
  end
  /* verilator lint_on BLKSEQ */
  task automatic matrix_program(input int identity);
    program_rng=32'(identity+1)*32'h13579b;
    for(int r=1;r<29;r++)emit(enc_i(r,0,0,r));
    li(30,32'h8000);put_word(32'h8000,17);
    // Dense, independently meaningful hazard/control templates precede random
    // programs so full occupancy, taken redirects and load-use are nonvacuous.
    for(int n=0;n<64;n++)begin
      case((n+identity)%8)
        0:begin emit(enc_i(0,30,2,5,3));emit(enc_r(0,5,5,0,6));end
        1:begin emit(enc_s(0,6,30,2));emit(enc_b(8,1,1,0));emit(enc_s(4,6,30,2));end
        2:begin repeat(6)emit(enc_i(1,2,0,2));end
        3:begin emit(enc_b(8,1,1,0));emit(enc_i(1,3,0,3));end
        4:begin emit(enc_i(0,30,2,5,3));repeat(3)emit(enc_i(1,2,0,2));end
        5:begin emit(enc_i(0,30,2,5,3));emit(enc_b(8,1,1,0));emit(enc_i(1,3,0,3));end
        6:begin emit(enc_s(0,6,30,2));repeat(3)emit(enc_i(1,2,0,2));end
        default:begin emit(enc_i(0,30,2,5,3));emit(enc_s(0,5,30,2));end
      endcase
    end
    make_mixed_program(192);
  endtask
  task automatic matrix_start(input int identity,input int profile);
    matrix_active=0;begin_test("recovery_cross",7);
    matrix_seed=identity;matrix_profile=profile;matrix_tick=0;
    i_rng=32'h12345+32'(identity)*71;d_rng=32'hb3a91+32'(identity)*137;
    random_stalls=0;matrix_program(identity);
    if(identity>=96)begin fail_data=1;fail_data_addr=32'h8000;end
    matrix_active=1;
  endtask
  task automatic matrix_reset_case();
    bit found;
    int sampled_mask,sampled_red,sampled_i,sampled_d;
    matrix_start(reset_seed,reset_profile);prepare_access_plan();found=0;
    @(negedge clk);rst_n=1;
    // Replay the actual executable witness. Comparison runs before reset so
    // all already retired work is checked; the reset cancels both endpoints.
    for(int n=0;n<40000;n++)begin
      if(n!=0||reset_tick!=0)@(negedge clk);else #1;
      if(trace_data.valid)compare_event();
      if(matrix_tick==reset_tick)begin
        sampled_mask=int'(debug_data.stage_valid);sampled_red=int'(debug_data.redirect);
        sampled_i=matrix_i_state();sampled_d=matrix_d_state();
        // The witness names the upcoming pre-edge state, not the preceding
        // retirement. Stop before that edge so reset wins every contested effect.
        if(sampled_mask!=reset_mask||sampled_red!=reset_redirect||sampled_i!=reset_i||sampled_d!=reset_d)
          $fatal(1,"CPU02_RESET_REPLAY mask=%0d/%0d red=%0d/%0d i=%0d/%0d d=%0d/%0d tick=%0d",sampled_mask,reset_mask,sampled_red,reset_redirect,sampled_i,reset_i,sampled_d,reset_d,matrix_tick);
        foreach(memory[b])saved_image[b]=memory[b];
        found=1;matrix_active=0;#1;rst_n=0;#1;
        if(i_req_valid||d_req_valid||trace_data.valid||debug_data.stage_valid!=0||i_pending||d_pending||instret!=0)
          $fatal(1,"CPU02_RESET_CANCEL");
        repeat(2)@(negedge clk);
        foreach(memory[b])if(memory[b]!==saved_image[b])$fatal(1,"CPU02_RESET_MEMORY_EFFECT");
        break;
      end
    end
    if(!found)$fatal(1,"CPU02_RESET_MISSING_WITNESS");
    begin_test("post_reset_register_and_memory_oracle",12);
    random_stalls=0;
    // Read every architectural register before dirtying it again; the original
    // independent ISA oracle catches any survivor and any stale retirement.
    for(int r=1;r<32;r++)emit(enc_i(0,r,0,r));
    li(30,32'h8000);li(7,32'hc05ef00d);emit(enc_s(0,7,30,2));emit(enc_i(0,30,2,8,3));
    emit(32'h00100073);
    if(matrix_mutate_reset)begin
      // Corrupt only oracle memory in an intentional checker control.
      reference.put_word(0,enc_i(1,1,0,1));
    end
    run_test(5000);
    $display("CPU02_RESET_CELL redirect=%0d mask=%0d i=%0d d=%0d zero_gprs=31 replay_tick=%0d",reset_redirect,reset_mask,reset_i,reset_d,reset_tick);
    reset_cases++;
  endtask
  initial begin
    string witness_file;
    int fd,items,seeds;
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;occupied_stages=0;double_match_rs1=0;double_match_rs2=0;
    checked_stall_holds=0;wb_operand_captures=0;fetch_turnovers=0;metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");matrix_active=0;reset_cases=0;
    matrix_mutate_reset=$test$plusargs("MUTATE_RESET");matrix_mode=0;seeds=112;
    if($value$plusargs("SEEDS=%d",seeds))begin end
    if($value$plusargs("RESET_FILE=%s",witness_file))begin
      matrix_mode=1;fd=$fopen(witness_file,"r");if(fd==0)$fatal(1,"CPU02_RESET_FILE");
      while(!$feof(fd))begin
        items=$fscanf(fd,"%d %d %d %d %d %d %d\n",reset_redirect,reset_mask,reset_i,reset_d,reset_seed,reset_profile,reset_tick);
        if(items==7)matrix_reset_case();
        else if(items!=-1)$fatal(1,"CPU02_RESET_FORMAT");
      end
      $fclose(fd);$display("CPU02_RESET_PASS cases=%0d compared=%0d",reset_cases,comparisons);
    end else begin
      for(int s=0;s<seeds;s++)for(int p=0;p<7;p++)begin
        matrix_start(s,p);run_test(40000);matrix_active=0;
        $display("CPU02_MATRIX_RUN seed=%0d profile=%0d compared=%0d",s,p,comparisons);
      end
      foreach(matrix_counts[r,m,s])if(matrix_counts[r][m][s]>0)
        $display("CPU02_MATRIX_CELL redirect=%0d mask=%0d stall=%0d hits=%0d",r,m,s,matrix_counts[r][m][s]);
      $display("CPU02_MATRIX_PASS runs=%0d compared=%0d",tests,comparisons);
    end
    $finish;
  end
  initial begin #1000000000;$fatal(1,"CPU02_MATRIX_TIMEOUT");end
endmodule
