`timescale 1ns/1ps
package cpu07_integer_ref_pkg;
  import cpu05_pkg::retire_t;
  // This separate oracle covers CPU7's directed integer-width/pairing/control
  // workloads. It does not call DUT decode, ALU, decompression, or FP routines.
  // Full inherited ISA/privilege checking uses the CPU5 architectural suite.
  class integer_stream_model;
    logic [63:0] x[32], pc, order_number, mtvec, hart;
    byte unsigned memory[longint unsigned];
    int unsigned events, compressed, straddles, branches, loads, stores, multiplies, traps;

    virtual function void fail(input string message);
      $fatal(1, "%s", message);
    endfunction

    function void reset(input logic [63:0] start_pc, hart_id);
      foreach (x[k]) x[k] = 0;
      pc = start_pc; hart = hart_id; order_number = 0; mtvec = 0;
      memory.delete();
      events = 0; compressed = 0; straddles = 0; branches = 0; loads = 0; stores = 0; multiplies = 0; traps = 0;
    endfunction

    function automatic logic [63:0] read_bytes(input logic [63:0] address, input int count);
      logic [63:0] result;
      result = 0;
      for (int k = 0; k < count; k++)
        if (memory.exists(address + 64'(k))) result[k*8+:8] = memory[address + 64'(k)];
      return result;
    endfunction
    function automatic logic [63:0] sx32(input logic [31:0] value);
      return {{32{value[31]}}, value};
    endfunction
    function automatic logic [63:0] high_product(input logic [63:0] a, b, input bit sign_a, sign_b);
      logic signed [127:0] left_value, right_value;
      logic signed [255:0] product;
      logic unused_product_bits;
      left_value = $signed({{64{sign_a && a[63]}}, a});
      right_value = $signed({{64{sign_b && b[63]}}, b});
      product = left_value * right_value;
      unused_product_bits = ^product;
      return product[127:64];
    endfunction
    function automatic logic [63:0] divide_value(input logic [63:0] a, b,
        input bit signed_op, remainder, word_op);
      logic [63:0] aa, bb, result;
      aa = a; bb = b;
      if (word_op) begin
        aa = signed_op ? sx32(a[31:0]) : {32'b0, a[31:0]};
        bb = signed_op ? sx32(b[31:0]) : {32'b0, b[31:0]};
      end
      if (bb == 0) result = remainder ? aa : 64'hffffffffffffffff;
      else if (signed_op && aa == 64'h8000000000000000 && bb == 64'hffffffffffffffff)
        result = remainder ? 64'd0 : aa;
      else if (signed_op) result = remainder ? $signed(aa) % $signed(bb) : $signed(aa) / $signed(bb);
      else result = remainder ? aa % bb : aa / bb;
      return word_op ? sx32(result[31:0]) : result;
    endfunction

    function void step(input retire_t observed);
      logic [31:0] raw, instruction;
      logic [15:0] c;
      logic [63:0] next_pc, value, a, b, immediate, address, word_value, write_data;
      logic [63:0] cause, tval, csr_old, csr_new;
      logic [7:0] mask;
      logic write_rd, trap, memory_access, memory_write, illegal;
      logic [4:0] rd, rs1, rs2;
      logic [2:0] f3;
      logic [6:0] f7;
      int length, size;
      bit taken, word_op;
      logic unused_noninteger_trace;
      unused_noninteger_trace = ^observed;
      raw = 32'(read_bytes(pc, 4));
      length = raw[1:0] == 3 ? 4 : 2;
      if (length == 2) raw[31:16] = 0;
      if (length == 4 && pc[2:0] == 6) straddles++;
      instruction = raw;
      next_pc = pc + 64'(length);
      value = 0; immediate = 0; address = 0; word_value = 0; write_data = 0;
      cause = 0; tval = 0; mask = 0;
      write_rd = 0; trap = 0; memory_access = 0; memory_write = 0; illegal = 0;
      rd = raw[11:7]; rs1 = raw[19:15]; rs2 = raw[24:20];
      size = 0; taken = 0; word_op = 0; csr_old = 0; csr_new = 0;

      if (length == 2) begin
        c = raw[15:0];
        compressed++;
        rd = c[11:7];
        immediate = {{58{c[12]}}, c[12], c[6:2]};
        // Independent direct semantics for the compressed instructions emitted
        // by this suite: ADDI/NOP, ADDIW, LI, MV/ADD, JR/JALR/EBREAK.
        if (c[1:0] == 1 && c[15:13] == 0) begin value = x[rd] + immediate; write_rd = rd != 0; end
        else if (c[1:0] == 1 && c[15:13] == 1 && rd != 0) begin
          value = sx32(32'(x[rd] + immediate)); write_rd = 1;
        end else if (c[1:0] == 1 && c[15:13] == 2) begin value = immediate; write_rd = rd != 0; end
        else if (c[1:0] == 2 && c[15:13] == 4 && c[6:2] != 0) begin
          value = c[12] ? x[rd] + x[c[6:2]] : x[c[6:2]]; write_rd = rd != 0;
        end else if (c[1:0] == 2 && c[15:13] == 4 && c[6:2] == 0 && rd != 0) begin
          next_pc = x[rd] & ~64'd1;
          write_rd = c[12]; rd = 1; value = pc + 2;
          branches++;
        end else if (c == 16'h9002) begin trap = 1; cause = 3; tval = pc; end
        else illegal = 1;
      end else begin
        a = x[rs1]; b = x[rs2]; f3 = instruction[14:12]; f7 = instruction[31:25];
        immediate = {{52{instruction[31]}}, instruction[31:20]};
        case (instruction[6:0])
          7'h37: begin value = sx32({instruction[31:12], 12'b0}); write_rd = rd != 0; end
          7'h17: begin value = pc + sx32({instruction[31:12], 12'b0}); write_rd = rd != 0; end
          7'h13, 7'h1b: begin
            word_op = instruction[6:0] == 7'h1b;
            write_rd = rd != 0;
            case (f3)
              0: value = a + immediate;
              1: begin
                illegal = word_op ? f7 != 0 : instruction[31:26] != 0;
                value = a << (word_op ? {1'b0, instruction[24:20]} : instruction[25:20]);
              end
              2: begin value = 64'($signed(a) < $signed(immediate)); illegal = word_op; end
              3: begin value = 64'(a < immediate); illegal = word_op; end
              4: begin value = a ^ immediate; illegal = word_op; end
              5: begin
                illegal = word_op ? !(f7 inside {7'h00, 7'h20}) : !(instruction[31:26] inside {6'h00, 6'h10});
                if (word_op) value = instruction[30] ? 64'($signed(a[31:0]) >>> instruction[24:20]) :
                  64'(a[31:0] >> instruction[24:20]);
                else value = instruction[30] ? $unsigned($signed(a) >>> instruction[25:20]) : a >> instruction[25:20];
              end
              6: begin value = a | immediate; illegal = word_op; end
              7: begin value = a & immediate; illegal = word_op; end
            endcase
            if (word_op) value = sx32(value[31:0]);
          end
          7'h33, 7'h3b: begin
            word_op = instruction[6:0] == 7'h3b;
            write_rd = rd != 0;
            if (f7 == 1) begin
              multiplies++;
              case (f3)
                0: value = a * b;
                1: begin value = high_product(a, b, 1, 1); illegal = word_op; end
                2: begin value = high_product(a, b, 1, 0); illegal = word_op; end
                3: begin value = high_product(a, b, 0, 0); illegal = word_op; end
                4: value = divide_value(a, b, 1, 0, word_op);
                5: value = divide_value(a, b, 0, 0, word_op);
                6: value = divide_value(a, b, 1, 1, word_op);
                7: value = divide_value(a, b, 0, 1, word_op);
              endcase
            end else begin
              illegal = f7 != 0 && !(f7 == 32 && (f3 == 0 || f3 == 5));
              if (word_op && !(f3 inside {3'd0, 3'd1, 3'd5})) illegal = 1;
              case (f3)
                0: value = f7 == 32 ? a - b : a + b;
                1: value = a << (word_op ? {1'b0, b[4:0]} : b[5:0]);
                2: value = 64'($signed(a) < $signed(b));
                3: value = 64'(a < b);
                4: value = a ^ b;
                5: begin
                  if (word_op) value = f7 == 32 ? 64'($signed(a[31:0]) >>> b[4:0]) : 64'(a[31:0] >> b[4:0]);
                  else value = f7 == 32 ? $unsigned($signed(a) >>> b[5:0]) : a >> b[5:0];
                end
                6: value = a | b;
                7: value = a & b;
              endcase
            end
            if (word_op) value = sx32(value[31:0]);
          end
          7'h6f: begin
            immediate = {{43{instruction[31]}}, instruction[31], instruction[19:12],
              instruction[20], instruction[30:21], 1'b0};
            next_pc = pc + immediate; value = pc + 4; write_rd = rd != 0; branches++;
          end
          7'h67: begin
            illegal = f3 != 0;
            next_pc = (a + immediate) & ~64'd1; value = pc + 4; write_rd = rd != 0; branches++;
          end
          7'h63: begin
            immediate = {{51{instruction[31]}}, instruction[31], instruction[7], instruction[30:25], instruction[11:8], 1'b0};
            case (f3)
              0: taken = a == b;
              1: taken = a != b;
              4: taken = $signed(a) < $signed(b);
              5: taken = $signed(a) >= $signed(b);
              6: taken = a < b;
              7: taken = a >= b;
              default: illegal = 1;
            endcase
            if (taken) next_pc = pc + immediate;
            branches++;
          end
          7'h03, 7'h23: begin
            memory_write = instruction[6:0] == 7'h23;
            if (memory_write) immediate = {{52{instruction[31]}}, instruction[31:25], instruction[11:7]};
            address = a + immediate;
            size = 1 << f3[1:0];
            illegal = memory_write ? f3 > 3 : f3 > 6;
            if (!illegal && (address & 64'(size-1)) != 0) begin
              trap = 1; cause = memory_write ? 6 : 4; tval = address;
            end else begin
              memory_access = !illegal;
              mask = 8'(((1 << size)-1) << address[2:0]);
              word_value = read_bytes(address & ~64'd7, 8);
              write_data = b << (int'(address[2:0]) * 8);
              if (memory_write) stores++;
              else begin
                loads++;
                value = read_bytes(address, size);
                if (f3 == 0) value = {{56{value[7]}}, value[7:0]};
                else if (f3 == 1) value = {{48{value[15]}}, value[15:0]};
                else if (f3 == 2) value = sx32(value[31:0]);
                write_rd = rd != 0;
              end
            end
          end
          7'h0f: illegal = !(f3 inside {3'd0, 3'd1});
          7'h73: begin
            if (instruction == 32'h10500073) begin end
            else if (instruction == 32'h00100073) begin trap = 1; cause = 3; tval = pc; end
            else if (instruction == 32'h00000073) begin trap = 1; cause = 11; end
            else if (f3 inside {3'd1, 3'd2, 3'd3, 3'd5, 3'd6, 3'd7}) begin
              case (instruction[31:20])
                12'h305: csr_old = mtvec;
                12'hf14: begin csr_old = hart; if (f3[1:0] == 1 || rs1 != 0) illegal = 1; end
                default: illegal = 1;
              endcase
              immediate = f3[2] ? {59'b0, rs1} : a;
              case (f3[1:0])
                1: csr_new = immediate;
                2: csr_new = csr_old | immediate;
                default: csr_new = csr_old & ~immediate;
              endcase
              if (!illegal && instruction[31:20] == 12'h305 && (f3[1:0] == 1 || rs1 != 0)) mtvec = csr_new & ~64'd3;
              value = csr_old; write_rd = rd != 0;
            end else illegal = 1;
          end
          default: illegal = 1;
        endcase
      end
      if (illegal) begin trap = 1; cause = 2; tval = {32'b0, raw}; end
      if (trap) begin
        next_pc = mtvec; write_rd = 0; memory_access = 0; memory_write = 0; mask = 0; traps++;
      end
      assert (observed.valid && observed.pc == pc && observed.insn == raw && observed.length == 3'(length) &&
          observed.order == order_number && observed.next_pc == next_pc && observed.rd_write == write_rd &&
          observed.trap == trap && !observed.interrupt_taken && !observed.fp_write && observed.fflags == 0)
        else fail($sformatf("CPU07_ARCH_DIFF hart=%0d order=%0d pc=%h/%h insn=%h/%h next=%h/%h trap=%0b/%0b rdwen=%0b/%0b",
          hart, order_number, observed.pc, pc, observed.insn, raw, observed.next_pc, next_pc,
          observed.trap, trap, observed.rd_write, write_rd));
      if (write_rd) assert (observed.rd == rd && observed.rd_data == value)
        else fail($sformatf("CPU07_ARCH_VALUE hart=%0d order=%0d pc=%h rd=%0d/%0d data=%h/%h",
          hart, order_number, pc, observed.rd, rd, observed.rd_data, value));
      if (trap) assert (observed.cause == cause && observed.tval == tval)
        else fail($sformatf("CPU07_ARCH_TRAP hart=%0d pc=%h cause=%0d/%0d tval=%h/%h", hart, pc, observed.cause, cause, observed.tval, tval));
      assert (observed.mem_valid == memory_access) else fail($sformatf("CPU07_ARCH_MEM_VALID"));
      if (memory_access) begin
        assert (observed.mem_write == memory_write && observed.mem_addr == address && observed.mem_mask == mask)
          else fail($sformatf("CPU07_ARCH_MEMORY hart=%0d pc=%h address=%h/%h mask=%h/%h", hart, pc, observed.mem_addr, address, observed.mem_mask, mask));
        if (memory_write) begin
          assert ((observed.mem_wdata & byte_mask(mask)) == (write_data & byte_mask(mask)))
            else fail($sformatf("CPU07_ARCH_STORE"));
          for (int k = 0; k < size; k++) memory[address + 64'(k)] = 8'(b >> (k*8));
        end else assert (observed.mem_rdata == word_value) else fail($sformatf("CPU07_ARCH_LOAD"));
      end
      if (write_rd) x[rd] = value;
      x[0] = 0;
      pc = next_pc;
      order_number++;
      events++;
    endfunction

    function automatic logic [63:0] byte_mask(input logic [7:0] lanes);
      logic [63:0] result;
      for (int k = 0; k < 8; k++) result[k*8+:8] = lanes[k] ? 8'hff : 8'h00;
      return result;
    endfunction
  endclass
endpackage
