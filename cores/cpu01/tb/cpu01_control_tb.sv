`timescale 1ns/1ps
// RV32I has no halfword-aligned instruction fetch. A rejected target traps
// at the transfer itself. An untaken conditional branch ignores that target.
module cpu01_control_tb #(parameter logic [31:0] RESET_PC = 0);
  import cpu01_pkg::*;
  logic clk, rst_n = 0, valid, ready, instr, write, halted;
  logic [31:0] addr, payload, instruction = 0, trap_pc, cause, tval;
  logic [3:0] mask;
  logic [63:0] cycles, instret;
  cpu01_retire_t retired;
  int jumps = 0, branches = 0, exceptions = 0;
  initial begin
    clk = 0;
    forever #5 clk = !clk;
  end

  cpu01_core #(.RESET_PC(RESET_PC)) dut (
    .clk_i(clk), .rst_ni(rst_n), .mem_req_valid_o(valid), .mem_req_ready_i(1'b1),
    .mem_req_addr_o(addr), .mem_req_write_o(write), .mem_req_wdata_o(payload),
    .mem_req_wstrb_o(mask), .mem_req_instr_o(instr), .mem_rsp_valid_i(ready),
    .mem_rsp_ready_o(ready), .mem_rsp_rdata_i(instruction), .mem_rsp_error_i(1'b0),
    .halted_o(halted), .trap_pc_o(trap_pc), .trap_cause_o(cause), .trap_value_o(tval),
    .cycle_o(cycles), .instret_o(instret), .retire_o(retired)
  );

  task automatic restart();
    rst_n = 0;
    repeat (2) @(negedge clk);
    rst_n = 1;
    #1;
  endtask

  task automatic step(input logic [31:0] pc, word, next_pc, input logic [4:0] rd,
                      input logic [31:0] value, input bit trap, input logic [31:0] code, bad);
    cpu01_retire_t expected;
    expected = '0;
    expected.valid = 1;
    expected.pc = pc;
    expected.order = 64'(pc >> 2);
    expected.next_pc = next_pc;
    expected.insn = word;
    expected.rd_we = rd != 0;
    expected.rd_addr = rd;
    expected.rd_wdata = value;
    expected.trap = trap;
    expected.cause = code;
    expected.tval = bad;
    if (!valid || !instr || write || addr !== pc || ready || mask != 0 || payload != 0)
      $fatal(1,"CONTROL_FETCH pc=%h",pc);
    instruction = word;
    @(negedge clk);
    if (!ready || valid || retired.valid) $fatal(1,"CONTROL_RESPONSE");
    @(negedge clk);
    if (ready || valid || retired.valid) $fatal(1,"CONTROL_EXECUTE");
    @(negedge clk);
    if (retired !== expected || instret !== expected.order + 64'(!trap))
      $fatal(1,"CONTROL_RETIRE word=%h expected=%h actual=%h",word,expected,retired);
    if (trap) begin
      if (!halted || valid || trap_pc !== pc || cause !== code || tval !== bad)
        $fatal(1,"CONTROL_TRAP");
      @(negedge clk);
      if (valid || retired.valid || !halted) $fatal(1,"CONTROL_REPEAT");
    end else if (!valid || !instr || write || addr !== next_pc || halted)
      $fatal(1,"CONTROL_TARGET");
  endtask

  task automatic jump(input bit indirect, negative, input int low, input logic [4:0] rd);
    logic [31:0] offset, target, word;
    bit trap;
    restart();
    step(0,32'h4000_0293,4,5,1024,0,0,0); // addi x5,x0,1024
    offset = (negative ? -8 : 8) + low;
    if (indirect) begin
      word = {offset[11:0],5'd5,3'd0,rd,7'h67};
      target = (1024 + offset) & 32'hffff_fffe;
    end else begin
      word = {offset[20],offset[10:1],offset[11],offset[19:12],rd,7'h6f};
      target = 4 + offset;
    end
    trap = low >= 2;
    step(4,word,trap ? 4 : target,trap ? 0 : rd,
         (trap || rd == 0) ? 0 : 8,trap,0,trap ? target : 0);
    if (dut.gpr_q[5] !== ((!trap && rd == 5) ? 32'd8 : 32'd1024))
      $fatal(1,"CONTROL_ALIAS");
    $display("JUMP kind=%0d negative=%0d rd=%0d low=%0d trap=%0d",indirect,negative,rd,low,trap);
    jumps++;
  endtask

  task automatic branch(input logic [2:0] predicate, input bit reverse_order, taken);
    logic [31:0] word;
    restart();
    step(0,32'hfff0_0293,4,5,32'hffff_ffff,0,0,0); // x5 = -1, x0 = 0
    // B immediate +2 always points to an unsupported halfword boundary.
    // For equality tests the alternate pair is x5,x5. For ordered
    // comparisons swap x5 and x0 to reverse the signed/unsigned result.
    word = {7'd0, reverse_order ? 5'd5 : 5'd0, (reverse_order && predicate >= 4) ? 5'd0 : 5'd5,
            predicate,5'b00010,7'h63};
    step(4,word,taken ? 4 : 8,0,0,taken,0,taken ? 6 : 0);
    branches++;
  endtask

  task automatic exception(input logic [31:0] word, code, bad);
    restart();
    step(0,word,0,0,0,1,code,bad);
    exceptions++;
  endtask

  initial begin
    if (RESET_PC != 0) begin
      restart();
      if (valid) $fatal(1,"CONTROL_BAD_BOOT_REQUEST");
      @(negedge clk);
      if (!retired.valid || !retired.trap || retired.insn != 0 || retired.pc != 2 ||
          retired.next_pc != 2 || retired.cause != 0 || retired.tval != 2 || valid ||
          !halted || instret != 0 || retired.rd_we || retired.mem_wmask != 0)
        $fatal(1,"CONTROL_BAD_BOOT_TRAP");
      $display("CPU01_BAD_RESET_PASS");
    end else begin
      for (int sign_index = 0; sign_index < 2; sign_index++) begin
        for (int low = 0; low < 4; low++) begin
          if ((low & 1) == 0) begin
            jump(0,sign_index != 0,low,0);
            jump(0,sign_index != 0,low,6);
          end
          jump(1,sign_index != 0,low,0);
          jump(1,sign_index != 0,low,5);
          jump(1,sign_index != 0,low,6);
        end
      end
      branch(0,0,0);
      branch(0,1,1);
      branch(1,0,1);
      branch(1,1,0);
      branch(4,0,1);
      branch(4,1,0);
      branch(5,0,0);
      branch(5,1,1);
      branch(6,0,0);
      branch(6,1,1);
      branch(7,0,1);
      branch(7,1,0);
      exception(32'h0000_2063,2,32'h0000_2063); // reserved branch
      exception(32'h0000_3003,2,32'h0000_3003); // RV64 LD
      exception(32'h0000_3023,2,32'h0000_3023); // RV64 SD
      exception(32'h0020_0073,2,32'h0020_0073); // unsupported SYSTEM
      exception(32'h0010_0073,3,0);             // EBREAK
      exception(32'h0000_0073,11,0);            // ECALL
      if (jumps != 32 || branches != 12 || exceptions != 6) $fatal(1,"CONTROL_COUNT");
      $display("CPU01_CONTROL_PASS jumps=32 branches=12 exceptions=6");
    end
    $finish;
  end
endmodule
