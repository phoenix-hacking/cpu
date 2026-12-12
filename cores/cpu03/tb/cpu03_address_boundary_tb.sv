`timescale 1ns/1ps
// Additive CPU1--CPU3 full-address tests. The ordinary ISA reference memories
// are deliberately only 64 KiB, so they cannot exercise the top of RV32 space.
// This finite oracle lists the exact expected architectural records instead.
/* verilator lint_off SYNCASYNCNET */
module cpu03_address_boundary_tb #(
  localparam int CORE = 3,
  parameter bit SPLIT = 0
);
  import cpu01_pkg::*;
  localparam logic [31:0] RESET_PC = SPLIT ? 32'hfffffffe : 32'hfffffff0;
  logic clk;
  initial begin clk = 0; forever #5 clk = !clk; end
  logic rst_n = 0;
  logic [1:0] req_valid, req_ready, req_write, rsp_valid, rsp_ready, rsp_error;
  logic [31:0] req_addr[2], req_data[2], rsp_data[2];
  logic [3:0] req_mask[2];
  logic unified_instruction, halted;
  logic [31:0] trap_pc, trap_cause, trap_value;
  logic [63:0] cycles, instret;
  cpu01_retire_t retired;
  bit [31:0] memory[bit [31:0]];
  cpu01_retire_t expected[$];
  bit pending[2];
  bit [31:0] owner_addr[2], owner_data[2];
  bit [3:0] owner_mask[2];
  bit owner_write[2];
  int remaining[2], ticks, seed = 1, max_delay = 0;
  int compared, accepted[2], completed[2];
  bit jump_wrap, split_fault;
  bit seen_top_pc, seen_low_pc, seen_high_data, seen_wrapped_data;

  cpu03_pkg::cpu03_debug_t unused_debug;
  cpu03_core #(.RESET_PC(RESET_PC), .ICACHE_LINES(2), .DCACHE_LINES(2)) dut (
    .clk_i(clk), .rst_ni(rst_n),
    .imem_req_valid_o(req_valid[0]), .imem_req_ready_i(req_ready[0]), .imem_req_addr_o(req_addr[0]),
    .imem_rsp_valid_i(rsp_valid[0]), .imem_rsp_ready_o(rsp_ready[0]),
    .imem_rsp_rdata_i(rsp_data[0]), .imem_rsp_error_i(rsp_error[0]),
    .dmem_req_valid_o(req_valid[1]), .dmem_req_ready_i(req_ready[1]), .dmem_req_addr_o(req_addr[1]),
    .dmem_req_write_o(req_write[1]), .dmem_req_wdata_o(req_data[1]), .dmem_req_wstrb_o(req_mask[1]),
    .dmem_rsp_valid_i(rsp_valid[1]), .dmem_rsp_ready_o(rsp_ready[1]),
    .dmem_rsp_rdata_i(rsp_data[1]), .dmem_rsp_error_i(rsp_error[1]),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(trap_cause),
    .trap_value_o(trap_value), .cycle_o(cycles), .instret_o(instret), .retire_o(retired),
    .debug_o(unused_debug)
  );
  assign req_write[0] = 0;
  assign req_data[0] = 0;
  assign req_mask[0] = 0;
  assign unified_instruction = 1;

  function automatic bit [31:0] word_at(input bit [31:0] address);
    // The full 32-bit associative key is essential: high and low RAM do not alias.
    return memory.exists(address) != 0 ? memory[address] : 32'h00000013;
  endfunction

  function automatic bit [31:0] addi(input int rd, rs, imm);
    return {12'(imm), 5'(rs), 3'b000, 5'(rd), 7'h13};
  endfunction
  function automatic bit [31:0] load_insn(input int rd, rs, imm, funct3);
    return {12'(imm), 5'(rs), 3'(funct3), 5'(rd), 7'h03};
  endfunction
  function automatic bit [31:0] store_insn(input int rs2, rs1, imm, funct3);
    return {7'(imm >> 5), 5'(rs2), 5'(rs1), 3'(funct3), 5'(imm), 7'h23};
  endfunction

  task automatic instruction(input bit [31:0] pc, insn, next_pc,
                             input int rd = 0, input bit [31:0] value = 0);
    cpu01_retire_t e;
    e = '0;
    e.valid = 1;
    e.order = 64'(expected.size());
    e.pc = pc; e.insn = insn; e.next_pc = next_pc;
    e.rd_we = rd != 0; e.rd_addr = 5'(rd); e.rd_wdata = value;
    expected.push_back(e);
    if (pc[1:0] == 0) memory[pc] = insn;
  endtask

  task automatic memory_effect(input bit wr, input bit [31:0] address,
                               input bit [3:0] mask, input bit [31:0] data);
    int n;
    n = expected.size() - 1;
    expected[n].mem_addr = address;
    if (wr) begin expected[n].mem_wmask = mask; expected[n].mem_wdata = data; end
    else begin expected[n].mem_rmask = mask; expected[n].mem_rdata = data; end
  endtask

  task automatic breakpoint(input bit [31:0] pc);
    int n;
    instruction(pc, 32'h00100073, pc);
    n = expected.size() - 1;
    expected[n].trap = 1; expected[n].cause = 3; expected[n].tval = pc;
  endtask

  task automatic regular_program;
    bit [31:0] last_instruction, byte_word;
    last_instruction = jump_wrap ? 32'h0040026f : addi(4, 0, 1);
    byte_word = {last_instruction[31:8], 8'h80};
    instruction('hfffffff0, 32'h00001097, 'hfffffff4, 1, 'h00000ff0); // AUIPC carry
    instruction('hfffffff4, addi(2, 0, -16), 'hfffffff8, 2, 'hfffffff0);
    instruction('hfffffff8, addi(3, 0, 85), 'hfffffffc, 3, 85);
    instruction('hfffffffc, last_instruction, 0, 4, jump_wrap ? 0 : 1);
    instruction(0, 32'hfffff297, 4, 5, 'hfffff000);
    instruction(4, addi(6, 0, -4), 8, 6, 'hfffffffc);
    instruction(8, addi(7, 0, -128), 12, 7, 'hffffff80);
    instruction(12, store_insn(7, 6, 0, 0), 16);
    memory_effect(1, 'hfffffffc, 1, 'hffffff80);
    instruction(16, load_insn(8, 6, 0, 4), 20, 8, 'h80);
    memory_effect(0, 'hfffffffc, 1, byte_word);
    instruction(20, load_insn(9, 6, 0, 0), 24, 9, 'hffffff80);
    memory_effect(0, 'hfffffffc, 1, byte_word);
    instruction(24, addi(10, 0, 1), 28, 10, 1);
    instruction(28, addi(11, 0, -1), 32, 11, 'hffffffff);
    instruction(32, 32'h00a58633, 36, 12, 0); // ADD x12,x11,x10
    instruction(36, load_insn(13, 6, 4, 2), 40, 13, 'hfffff297);
    memory_effect(0, 0, 15, 'hfffff297);
    instruction(40, store_insn(7, 6, 2, 1), 44);
    memory_effect(1, 'hfffffffe, 12, 'hff800000);
    instruction(44, load_insn(14, 6, 2, 1), 48, 14, 'hffffff80);
    memory_effect(0, 'hfffffffe, 12, {16'hff80, byte_word[15:0]});
    instruction(48, load_insn(15, 6, 2, 5), 52, 15, 'hff80);
    memory_effect(0, 'hfffffffe, 12, {16'hff80, byte_word[15:0]});
    instruction(52, store_insn(1, 6, 0, 2), 56);
    memory_effect(1, 'hfffffffc, 15, 'hff0);
    instruction(56, load_insn(16, 6, 0, 2), 60, 16, 'hff0);
    memory_effect(0, 'hfffffffc, 15, 'hff0);
    instruction(60, 32'h0ff0000f, 64);
    instruction(64, addi(17, 0, -1), 68, 17, 'hffffffff);
    instruction(68, {12'd102, 5'd17, 3'b000, 5'd17, 7'h67}, 100, 17, 72);
    memory[72] = 'hffffffff; // A stale target/alias result must not execute these.
    instruction(100, addi(19, 0, 42), 104, 19, 42);
    instruction(104, 32'h00800a6f, 112, 20, 108);
    memory[108] = 'hffffffff;
    breakpoint(112);
  endtask

  task automatic split_program;
    if (split_fault) begin
      cpu01_retire_t e;
      e = '0; e.valid = 1; e.pc = 'hfffffffe; e.next_pc = 'hfffffffe;
      e.trap = 1; e.cause = 1; e.tval = 0;
      expected.push_back(e);
    end else begin
      instruction('hfffffffe, 32'h02a00293, 2, 5, 42); // ADDI across the address wrap
      instruction(2, 32'h00000001, 4); // original compressed C.NOP record
      instruction(4, 32'hfffff317, 8, 6, 'hfffff004);
      instruction(8, addi(7, 0, -2), 12, 7, 'hfffffffe);
      instruction(12, load_insn(8, 7, 0, 5), 16, 8, 'h293);
      memory_effect(0, 'hfffffffe, 12, 'h02930001);
      instruction(16, load_insn(9, 7, 0, 1), 20, 9, 'h293);
      memory_effect(0, 'hfffffffe, 12, 'h02930001);
      instruction(20, addi(10, 0, -128), 24, 10, 'hffffff80);
      instruction(24, store_insn(10, 7, 0, 1), 28);
      memory_effect(1, 'hfffffffe, 12, 'hff800000);
      instruction(28, load_insn(11, 7, 0, 5), 32, 11, 'hff80);
      memory_effect(0, 'hfffffffe, 12, 'hff800001);
      instruction(32, load_insn(12, 7, 2, 2), 36, 12, 'h000102a0);
      memory_effect(0, 0, 15, 'h000102a0);
      instruction(36, 32'h0ff0000f, 40);
      breakpoint(40);
    end
    memory['hfffffffc] = 'h02930001;
    memory[0] = 'h000102a0;
  endtask

  // Two independently backpressured, single-owner word transports. Requests
  // and responses are distinct handshakes, including zero added service delay.
  always_comb begin
    for (int p = 0; p < 2; p++)
      req_ready[p] = rst_n && !pending[p] && !rsp_valid[p] &&
        ((ticks + p + seed) % (max_delay + 1) == 0);
  end
  always @(posedge clk) begin
    if (!rst_n) begin
      ticks <= 0; rsp_valid <= 0; rsp_error <= 0;
      for (int p = 0; p < 2; p++) begin
        pending[p] <= 0; remaining[p] <= 0; rsp_data[p] <= 0;
        accepted[p] <= 0; completed[p] <= 0;
      end
    end else begin
      ticks <= ticks + 1;
      for (int p = 0; p < 2; p++) begin
        if (rsp_valid[p] && rsp_ready[p]) begin rsp_valid[p] <= 0; completed[p] <= completed[p] + 1; end
        if (pending[p]) begin
          if (remaining[p] != 0) remaining[p] <= remaining[p] - 1;
          else begin
            pending[p] <= 0; rsp_valid[p] <= 1;
            rsp_data[p] <= word_at(owner_addr[p]);
            rsp_error[p] <= split_fault && p == 0 && owner_addr[p] == 0;
            if (owner_write[p]) begin
              bit [31:0] updated;
              if (owner_addr[p] < 'hfffffff0)
                $fatal(1, "CPU123_BOUNDARY_STORE unexpected physical write %h", owner_addr[p]);
              updated = word_at(owner_addr[p]);
              for (int b = 0; b < 4; b++) if (owner_mask[p][b]) updated[b*8+:8] = owner_data[p][b*8+:8];
              // The sparse behavioral RAM is an associative array, not RTL.
              /* verilator lint_off BLKSEQ */
              memory[owner_addr[p]] = updated;
              /* verilator lint_on BLKSEQ */
            end
          end
        end
        if (req_valid[p] && req_ready[p]) begin
          if (pending[p] || rsp_valid[p] || req_addr[p][1:0] != 0)
            $fatal(1, "CPU123_BOUNDARY_OWNER invalid accepted word owner");
          pending[p] <= 1; owner_addr[p] <= req_addr[p]; owner_write[p] <= req_write[p];
          owner_data[p] <= req_data[p]; owner_mask[p] <= req_mask[p];
          remaining[p] <= (ticks + p*3 + seed) % (max_delay + 1);
          accepted[p] <= accepted[p] + 1;
          if (!req_write[p] && (req_data[p] != 0 || req_mask[p] != 0))
            $fatal(1, "CPU123_BOUNDARY_OWNER read carries write payload");
        end
      end
    end
    #1;
    if (rst_n && retired.valid) begin
      if (compared >= expected.size() || retired !== expected[compared])
        $fatal(1, "CPU123_BOUNDARY_DIFF cpu=%0d index=%0d expected=%p observed=%p", CORE, compared, expected[compared], retired);
      compared <= compared + 1;
      if (retired.pc == RESET_PC) seen_top_pc <= 1;
      if (!retired.trap && retired.pc < 128) seen_low_pc <= 1;
      if ((retired.mem_rmask != 0 || retired.mem_wmask != 0) && retired.mem_addr >= 'hfffffffc) seen_high_data <= 1;
      if (retired.mem_rmask != 0 && retired.mem_addr == 0) seen_wrapped_data <= 1;
    end
  end
  initial begin
    if (!(CORE >= 1 && CORE <= 3) || (SPLIT && CORE != 3)) $fatal(1, "Invalid boundary elaboration");
    void'($value$plusargs("SEED=%d", seed));
    void'($value$plusargs("MAX_DELAY=%d", max_delay));
    jump_wrap = $test$plusargs("JUMP_WRAP");
    split_fault = $test$plusargs("SPLIT_FAULT");
    if (max_delay < 0 || max_delay > 31 || (split_fault && !SPLIT)) $fatal(1, "Invalid boundary arguments");
    compared = 0;
    seen_top_pc = 0; seen_low_pc = 0; seen_high_data = 0; seen_wrapped_data = 0;
    if (SPLIT) split_program(); else regular_program();
    repeat (3) @(negedge clk);
    rst_n = 1;
    wait (halted);
    repeat (4) @(negedge clk);
    if (compared != expected.size() || instret != 64'(expected.size()-1) || !seen_top_pc)
      $fatal(1, "CPU123_BOUNDARY_COUNT incomplete architectural sequence");
    if (trap_pc != expected[$].pc || trap_cause != expected[$].cause || trap_value != expected[$].tval)
      $fatal(1, "CPU123_BOUNDARY_TRAP terminal outputs disagree with finite oracle");
    for (int p = 0; p < 2; p++)
      if (pending[p] || rsp_valid[p] || accepted[p] != completed[p])
        $fatal(1, "CPU123_BOUNDARY_OWNER outstanding transport after terminal halt");
    if (!split_fault) begin
      if (!seen_low_pc || !seen_high_data || !seen_wrapped_data)
        $fatal(1, "CPU123_BOUNDARY_REACH missing real high/low architectural access");
      if (word_at('hfffffffc) != (SPLIT ? 32'hff800001 : 32'h00000ff0))
        $fatal(1, "CPU123_BOUNDARY_MEMORY final coherent high word is wrong");
    end
    $display("CPU123_ADDRESS_BOUNDARY_PASS cpu=%0d split=%0d fault=%0d jump=%0d seed=%0d delay=%0d retirements=%0d i_owners=%0d d_owners=%0d cycles=%0d",
      CORE, SPLIT, split_fault, jump_wrap, seed, max_delay, compared, accepted[0], accepted[1], cycles);
    $finish;
  end
  initial begin #2000000; $fatal(1, "CPU123_BOUNDARY_TIMEOUT"); end
endmodule
/* verilator lint_on SYNCASYNCNET */
