`timescale 1ns/1ps
// Independent instruction-at-a-time teaching oracle. This package never uses
// the DUT decoder, ALU, immediate generator or internal state. It is a useful
// regression oracle, not a replacement for Spike/Sail or architectural tests.
package cpu01_ref_pkg;
  import cpu01_pkg::cpu01_retire_t;
  localparam int unsigned REF_MEM_BYTES = 65536;

  // A package intentionally contains its reusable reference class.
  /* verilator lint_off DECLFILENAME */
  class cpu01_reference;
    bit [31:0] regs [32];
    bit [7:0] memory [REF_MEM_BYTES];
    bit [31:0] pc;
    longint unsigned order;
    bit halted;
    int unsigned op_hits [40];
    int unsigned illegal_hits;

    function new();
      foreach (memory[i]) memory[i] = 0;
      foreach (op_hits[i]) op_hits[i] = 0;
      illegal_hits = 0;
      reset_state();
    endfunction

    function void reset_state(input bit [31:0] reset_pc = 0);
      foreach (regs[i]) regs[i] = 0;
      pc = reset_pc;
      order = 0;
      halted = 0;
    endfunction

    function void put_word(input int unsigned address, input bit [31:0] value);
      if (address > REF_MEM_BYTES - 4) $fatal(1, "Reference image exceeds memory");
      for (int b = 0; b < 4; b++) memory[address + b] = value[8*b +: 8];
    endfunction

    function bit [31:0] get_word(input bit [31:0] address);
      bit [31:0] value;
      value = 0;
      if (address <= REF_MEM_BYTES - 4)
        for (int b = 0; b < 4; b++) value[8*b +: 8] = memory[address + b];
      return value;
    endfunction

    function string op_name(input int n);
      case (n)
        0: return "LUI"; 1: return "AUIPC"; 2: return "JAL"; 3: return "JALR";
        4: return "BEQ"; 5: return "BNE"; 6: return "BLT"; 7: return "BGE";
        8: return "BLTU"; 9: return "BGEU"; 10: return "LB"; 11: return "LH";
        12: return "LW"; 13: return "LBU"; 14: return "LHU"; 15: return "SB";
        16: return "SH"; 17: return "SW"; 18: return "ADDI"; 19: return "SLTI";
        20: return "SLTIU"; 21: return "XORI"; 22: return "ORI"; 23: return "ANDI";
        24: return "SLLI"; 25: return "SRLI"; 26: return "SRAI"; 27: return "ADD";
        28: return "SUB"; 29: return "SLL"; 30: return "SLT"; 31: return "SLTU";
        32: return "XOR"; 33: return "SRL"; 34: return "SRA"; 35: return "OR";
        36: return "AND"; 37: return "FENCE"; 38: return "ECALL"; 39: return "EBREAK";
        default: return "illegal";
      endcase
    endfunction

    // Inputs are independently selected memory-agent fault injections. Loads
    // obtain their expected data from this class's own byte memory, never from
    // a DUT result. Bus errors must be supplied only for the current access.
    function cpu01_retire_t step(input bit fetch_error = 0, input bit data_error = 0);
      cpu01_retire_t e;
      bit [31:0] instruction, a, b, value, next_pc, address, word_value;
      bit [31:0] immediate;
      int signed offset;
      bit [4:0] rs1, rs2;
      int unsigned rd, f3, f7, size, lane, op;
      bit writes_rd, legal, take_branch, is_load, is_store;
      e = '0;
      e.valid = 1;
      e.order = order;
      e.pc = pc;
      e.next_pc = pc;
      if (halted) $fatal(1, "Reference stepped after terminal trap");
      if (pc[1:0] != 0 || fetch_error || pc > REF_MEM_BYTES - 4) begin
        e.trap = 1;
        e.cause = pc[1:0] != 0 ? 0 : 1;
        e.tval = pc;
        halted = 1;
        return e;
      end
      instruction = get_word(pc);
      e.insn = instruction;
      rs1 = instruction[19:15];
      rs2 = instruction[24:20];
      rd = int'(instruction[11:7]);
      f3 = int'(instruction[14:12]);
      f7 = int'(instruction[31:25]);
      a = regs[rs1];
      b = regs[rs2];
      immediate = $unsigned($signed(instruction) >>> 20);
      next_pc = pc + 4;
      value = 0;
      writes_rd = 0;
      legal = 1;
      take_branch = 0;
      is_load = 0;
      is_store = 0;
      address = 0;
      offset = 0;
      size = 0;
      lane = 0;
      word_value = 0;
      op = 40;
      case (instruction & 32'h0000007f)
        32'h37: begin // LUI
          value = instruction & 32'hfffff000; writes_rd = 1; op = 0;
        end
        32'h17: begin
          value = pc + (instruction & 32'hfffff000); writes_rd = 1; op = 1;
        end
        32'h6f: begin
          offset = -int'(instruction[31]) * 1048576 +
                    int'(instruction[19:12]) * 4096 +
                    int'(instruction[20]) * 2048 + int'(instruction[30:21]) * 2;
          next_pc = pc + $unsigned(offset); value = pc + 4; writes_rd = 1; op = 2;
        end
        32'h67: begin
          legal = f3 == 0;
          next_pc = (a + immediate) & 32'hfffffffe;
          value = pc + 4; writes_rd = 1; op = 3;
        end
        32'h63: begin
          offset = -int'(instruction[31]) * 4096 + int'(instruction[7]) * 2048 +
                    int'(instruction[30:25]) * 32 + int'(instruction[11:8]) * 2;
          case (f3)
            0: begin take_branch = a == b; op = 4; end
            1: begin take_branch = a != b; op = 5; end
            4: begin take_branch = $signed(a) < $signed(b); op = 6; end
            5: begin take_branch = $signed(a) >= $signed(b); op = 7; end
            6: begin take_branch = a < b; op = 8; end
            7: begin take_branch = a >= b; op = 9; end
            default: legal = 0;
          endcase
          if (take_branch) next_pc = pc + $unsigned(offset);
        end
        32'h03: begin
          is_load = 1; writes_rd = 1; address = a + immediate;
          case (f3)
            0: begin size = 1; op = 10; end
            1: begin size = 2; op = 11; end
            2: begin size = 4; op = 12; end
            4: begin size = 1; op = 13; end
            5: begin size = 2; op = 14; end
            default: legal = 0;
          endcase
        end
        32'h23: begin
          offset = ($signed(instruction) >>> 25) * 32 + int'(instruction[11:7]);
          is_store = 1; address = a + $unsigned(offset);
          case (f3)
            0: begin size = 1; op = 15; end
            1: begin size = 2; op = 16; end
            2: begin size = 4; op = 17; end
            default: legal = 0;
          endcase
        end
        32'h13: begin
          writes_rd = 1;
          case (f3)
            0: begin value = a + immediate; op = 18; end
            2: begin value = {31'b0, $signed(a) < $signed(immediate)}; op = 19; end
            3: begin value = {31'b0, a < immediate}; op = 20; end
            4: begin value = a ^ immediate; op = 21; end
            6: begin value = a | immediate; op = 22; end
            7: begin value = a & immediate; op = 23; end
            1: begin value = a << instruction[24:20]; legal = f7 == 0; op = 24; end
            5: begin
              if (f7 == 0) begin value = a >> instruction[24:20]; op = 25; end
              else if (f7 == 32) begin
                value = $unsigned($signed(a) >>> instruction[24:20]); op = 26;
              end else legal = 0;
            end
            default: legal = 0;
          endcase
        end
        32'h33: begin
          writes_rd = 1;
          case ({instruction[31:25], instruction[14:12]})
            10'h000: begin value = a + b; op = 27; end
            10'h100: begin value = a - b; op = 28; end
            10'h001: begin value = a << b[4:0]; op = 29; end
            10'h002: begin value = {31'b0, $signed(a) < $signed(b)}; op = 30; end
            10'h003: begin value = {31'b0, a < b}; op = 31; end
            10'h004: begin value = a ^ b; op = 32; end
            10'h005: begin value = a >> b[4:0]; op = 33; end
            10'h105: begin value = $unsigned($signed(a) >>> b[4:0]); op = 34; end
            10'h006: begin value = a | b; op = 35; end
            10'h007: begin value = a & b; op = 36; end
            default: legal = 0;
          endcase
        end
        32'h0f: begin legal = f3 == 0; op = 37; end
        32'h73: begin
          if (instruction == 32'h00000073) begin
            e.trap = 1; e.cause = 11; op = 38;
          end else if (instruction == 32'h00100073) begin
            e.trap = 1; e.cause = 3; e.tval = pc; op = 39;
          end else legal = 0;
        end
        default: legal = 0;
      endcase
      if (!legal) begin
        e.trap = 1; e.cause = 2; e.tval = instruction; illegal_hits++;
      end else begin
        if (op < 40) op_hits[op]++;
        if (next_pc[1:0] != 0) begin
          e.trap = 1; e.cause = 0; e.tval = next_pc;
        end else if (is_load || is_store) begin
          if ((address % size) != 0) begin
            e.trap = 1; e.cause = is_store ? 6 : 4; e.tval = address;
          end else if (data_error || address > REF_MEM_BYTES - size) begin
            e.trap = 1; e.cause = is_store ? 7 : 5; e.tval = address;
          end else begin
            lane = address % 4;
            e.mem_addr = address;
            word_value = get_word(address & 32'hfffffffc);
            if (is_load) begin
              value = 0;
              for (int unsigned i = 0; i < size; i++) value[8*i +: 8] = memory[address+i];
              if (f3 == 0 && value[7]) value = value | 32'hffffff00;
              if (f3 == 1 && value[15]) value = value | 32'hffff0000;
              e.mem_rmask = 4'(((1 << size) - 1) << lane);
              e.mem_rdata = word_value;
            end else begin
              e.mem_wmask = 4'(((1 << size) - 1) << lane);
              e.mem_wdata = b << (8 * lane);
              for (int unsigned i = 0; i < size; i++) memory[address+i] = b[8*i +: 8];
            end
          end
        end
      end
      if (e.trap) begin
        halted = 1;
        return e;
      end
      e.next_pc = next_pc;
      if (writes_rd && rd != 0) begin
        e.rd_we = 1; e.rd_addr = 5'(rd); e.rd_wdata = value; regs[rd] = value;
      end
      regs[0] = 0;
      pc = next_pc;
      order++;
      return e;
    endfunction
  endclass
  /* verilator lint_on DECLFILENAME */
endpackage
