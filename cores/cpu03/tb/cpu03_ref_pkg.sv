`timescale 1ns/1ps
// Independent RV32IMC/Zifencei instruction-at-a-time oracle. Its arithmetic
// and compressed decoding never call DUT RTL. CPU1's manually authored base
// ISA semantics are preserved with byte fetch, C-sized links, and M semantics.
// Normative pin: RISC-V ISA 20250508, I2.1/M2.0/C2.0/Zifencei2.0.
// This teaching oracle is not a claim of external architectural certification.
package cpu03_ref_pkg;
  import cpu01_pkg::cpu01_retire_t;
  localparam int unsigned REF_MEM_BYTES = 65536;
  localparam int unsigned COMPRESSED_FAMILIES = 26;

  // Encoding helpers are private to this oracle. The arithmetic mapping below
  // is transcribed from the C2.0 immediate tables, not copied from the DUT.
  function automatic bit [31:0] ref_i(input int imm, r1, f, d);
    return ((32'(imm)&4095)<<20) | (32'(r1)<<15) | (32'(f)<<12) |
           (32'(d)<<7) | 32'h13;
  endfunction
  function automatic bit [31:0] ref_r(input int f7, r2, r1, f, d);
    return (32'(f7)<<25) | (32'(r2)<<20) | (32'(r1)<<15) |
           (32'(f)<<12) | (32'(d)<<7) | 32'h33;
  endfunction
  function automatic bit [31:0] ref_load(input int imm, r1, d);
    return (ref_i(imm,r1,2,d)&32'hffffff80) | 32'h03;
  endfunction
  function automatic bit [31:0] ref_store(input int imm, r2, r1);
    return ((32'(imm)&32'hfe0)<<20) | (32'(r2)<<20) | (32'(r1)<<15) |
           (2<<12) | ((32'(imm)&31)<<7) | 32'h23;
  endfunction
  function automatic bit [31:0] ref_jump(input int imm, d);
    bit [31:0] k;
    k=32'(imm);
    return ((k&32'h100000)<<11) | ((k&32'h7fe)<<20) |
           ((k&32'h800)<<9) | (k&32'hff000) | (32'(d)<<7) | 32'h6f;
  endfunction
  function automatic bit [31:0] ref_branch(input int imm, r1, f);
    bit [31:0] k;
    k=32'(imm);
    return ((k&32'h1000)<<19) | ((k&32'h7e0)<<20) |
           (32'(r1)<<15) | (32'(f)<<12) | ((k&30)<<7) |
           ((k&32'h800)>>4) | 32'h63;
  endfunction

  function automatic bit [31:0] ref_expand16(input bit [15:0] c,
      output bit legal, output int family);
    int rd, r1p, r2, r2p, immediate, displacement;
    bit [31:0] result;
    rd=int'(c[11:7]); r1p=8+int'(c[9:7]);
    r2=int'(c[6:2]); r2p=8+int'(c[4:2]);
    immediate=-int'(c[12])*32+int'(c[6:2]);
    displacement=-int'(c[12])*2048+int'(c[8])*1024+
                 int'(c[10:9])*256+int'(c[6])*128+int'(c[7])*64+
                 int'(c[2])*32+int'(c[11])*16+int'(c[5:3])*2;
    legal=1; family=-1; result=32'h00000013;
    case (c[1:0])
      0: case(c[15:13])
        0: begin // C.ADDI4SPN, zero offset is reserved.
          immediate=int'(c[10:7])*64+int'(c[12:11])*16+
                    int'(c[5])*8+int'(c[6])*4;
          family=0; legal=immediate!=0; result=ref_i(immediate,2,0,r2p);
        end
        2: begin
          immediate=int'(c[5])*64+int'(c[12:10])*8+int'(c[6])*4;
          family=1; result=ref_load(immediate,r1p,r2p);
        end
        6: begin
          immediate=int'(c[5])*64+int'(c[12:10])*8+int'(c[6])*4;
          family=2; result=ref_store(immediate,r2p,r1p);
        end
        default: legal=0; // Floating-point and reserved quadrants.
      endcase
      1: case(c[15:13])
        0: begin family=3; result=ref_i(immediate,rd,0,rd); end
        1: begin family=4; result=ref_jump(displacement,1); end
        2: begin family=5; result=ref_i(immediate,0,0,rd); end
        3: begin
          if(rd==2) begin
            family=6;
            immediate=-int'(c[12])*512+int'(c[4:3])*128+
                      int'(c[5])*64+int'(c[2])*32+int'(c[6])*16;
            legal=immediate!=0; result=ref_i(immediate,2,0,2);
          end else begin
            family=7; legal=immediate!=0;
            result=(32'(immediate)<<12)|(32'(rd)<<7)|32'h37;
          end
        end
        4: case(c[11:10])
          0: begin
            family=8; legal=!c[12]; result=ref_i(int'(c[6:2]),r1p,5,r1p);
          end
          1: begin
            family=9; legal=!c[12]; result=ref_i(1024+int'(c[6:2]),r1p,5,r1p);
          end
          2: begin family=10; result=ref_i(immediate,r1p,7,r1p); end
          3: begin
            legal=!c[12];
            case(c[6:5])
              0: begin family=11; result=ref_r(32,r2p,r1p,0,r1p); end
              1: begin family=12; result=ref_r(0,r2p,r1p,4,r1p); end
              2: begin family=13; result=ref_r(0,r2p,r1p,6,r1p); end
              3: begin family=14; result=ref_r(0,r2p,r1p,7,r1p); end
            endcase
          end
        endcase
        5: begin family=15; result=ref_jump(displacement,0); end
        6,7: begin
          immediate=-int'(c[12])*256+int'(c[6:5])*64+
                    int'(c[2])*32+int'(c[11:10])*8+int'(c[4:3])*2;
          family=c[13] ? 17 : 16;
          result=ref_branch(immediate,r1p,int'(c[13]));
        end
      endcase
      2: case(c[15:13])
        0: begin family=18; legal=!c[12]; result=ref_i(int'(c[6:2]),rd,1,rd); end
        2: begin
          immediate=int'(c[3:2])*64+int'(c[12])*32+int'(c[6:4])*4;
          family=19; legal=rd!=0; result=ref_load(immediate,2,rd);
        end
        4: begin
          if(!c[12] && r2==0) begin
            family=20; legal=rd!=0; result=(32'(rd)<<15)|32'h67;
          end else if(!c[12]) begin
            family=21; result=ref_r(0,r2,0,0,rd);
          end else if(r2==0 && rd==0) begin
            family=22; result=32'h00100073;
          end else if(r2==0) begin
            family=23; result=(32'(rd)<<15)|32'h000000e7;
          end else begin
            family=24; result=ref_r(0,r2,rd,0,rd);
          end
        end
        6: begin
          immediate=int'(c[8:7])*64+int'(c[12:9])*4;
          family=25; result=ref_store(immediate,r2,2);
        end
        default: legal=0;
      endcase
      default: legal=0;
    endcase
    return result;
  endfunction

  // A package intentionally contains its reusable reference class.
  /* verilator lint_off DECLFILENAME */
  class cpu03_reference;
    bit [31:0] regs [32];
    bit [7:0] memory [REF_MEM_BYTES];
    bit [31:0] pc;
    longint unsigned order;
    bit halted;
    int unsigned op_hits [40];
    int unsigned illegal_hits;
    int unsigned m_hits [8];
    int unsigned compressed_hits [COMPRESSED_FAMILIES];
    int unsigned compressed_illegal_hits;
    int unsigned fence_i_hits;
    bit [7:0] device_memory [4096];
    bit external_read_valid;
    bit [31:0] external_read_data;

    function new();
      foreach (memory[i]) memory[i] = 0;
      foreach (op_hits[i]) op_hits[i] = 0;
      illegal_hits = 0;
      foreach (m_hits[i]) m_hits[i] = 0;
      foreach (compressed_hits[i]) compressed_hits[i] = 0;
      foreach (device_memory[i]) device_memory[i] = 0;
      compressed_illegal_hits = 0; fence_i_hits = 0;
      external_read_valid = 0; external_read_data = 0;
      reset_state();
    endfunction

    virtual function void reset_state(input bit [31:0] reset_pc = 0);
      foreach (regs[i]) regs[i] = 0;
      pc = reset_pc;
      order = 0;
      halted = 0;
      external_read_valid = 0;
    endfunction

    // Byte addressing is the architectural model. There is no cache model here.
    // The small device aperture is ordinary deterministic backing for CPU3's
    // uncached tests; CPU4 overrides these accessors for its platform map.
    virtual function bit address_valid(input bit [31:0] address, input int unsigned size);
      return (address < REF_MEM_BYTES && size <= REF_MEM_BYTES-address) ||
             (address >= 32'h10000000 && address < 32'h10001000 &&
              size <= 32'h10001000-address);
    endfunction

    virtual function bit [7:0] get_byte(input bit [31:0] address);
      if (address < REF_MEM_BYTES) return memory[address];
      if (address >= 32'h10000000 && address < 32'h10001000)
        return device_memory[address-32'h10000000];
      return 0;
    endfunction

    virtual function void put_byte(input bit [31:0] address, input bit [7:0] value);
      if (address < REF_MEM_BYTES) memory[address] = value;
      else if (address >= 32'h10000000 && address < 32'h10001000)
        device_memory[address-32'h10000000] = value;
      else $fatal(1,"Reference byte address outside mapped memory %08h",address);
    endfunction

    function void put_half(input bit [31:0] address, input bit [15:0] value);
      for (int b=0;b<2;b++) put_byte(address+32'(b),value[8*b +: 8]);
    endfunction

    function void put_word(input bit [31:0] address, input bit [31:0] value);
      for (int b=0;b<4;b++) put_byte(address+32'(b),value[8*b +: 8]);
    endfunction

    function bit [15:0] get_half(input bit [31:0] address);
      return {get_byte(address+1),get_byte(address)};
    endfunction

    virtual function bit [31:0] get_word(input bit [31:0] address);
      bit [31:0] value;
      for (int b=0;b<4;b++) value[8*b +: 8]=get_byte(address+32'(b));
      return value;
    endfunction

    function bit [31:0] expanded_at_pc(output bit legal, output int family);
      bit [31:0] raw;
      raw=get_word(pc); legal=1; family=-1;
      if (raw[1:0]!=2'b11) return ref_expand16(raw[15:0],legal,family);
      return raw;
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
    virtual function cpu01_retire_t step(input bit fetch_error = 0, input bit data_error = 0,
                                        input bit [31:0] fetch_tval = 32'hffffffff);
      cpu01_retire_t e;
      bit [31:0] instruction, a, b, value, next_pc, address, word_value;
      bit [31:0] immediate;
      int signed offset;
      bit [4:0] rs1, rs2;
      int unsigned rd, f3, f7, size, lane, op;
      bit writes_rd, legal, take_branch, is_load, is_store, compressed_legal;
      bit [31:0] raw_instruction;
      // Signed products expose only the high half by ISA definition.
      /* verilator lint_off UNUSEDSIGNAL */
      bit [63:0] signed_product, mixed_product;
      /* verilator lint_on UNUSEDSIGNAL */
      bit [63:0] unsigned_product;
      int unsigned instruction_bytes;
      int compressed_family;
      e = '0;
      e.valid = 1;
      e.order = order;
      e.pc = pc;
      e.next_pc = pc;
      if (halted) $fatal(1, "Reference stepped after terminal trap");
      if (pc[0] || fetch_error || pc > REF_MEM_BYTES - 2) begin
        e.trap = 1;
        e.cause = pc[0] ? 0 : 1;
        e.tval = fetch_tval == 32'hffffffff ? pc : fetch_tval;
        halted = 1;
        return e;
      end
      raw_instruction = get_word(pc);
      instruction_bytes = raw_instruction[1:0]==2'b11 ? 4 : 2;
      compressed_legal = 1; compressed_family = -1;
      instruction = raw_instruction;
      if (instruction_bytes==2) begin
        raw_instruction = {16'b0,raw_instruction[15:0]};
        instruction = ref_expand16(raw_instruction[15:0],compressed_legal,compressed_family);
        if (compressed_legal) begin
          if (compressed_family<0 || compressed_family>=int'(COMPRESSED_FAMILIES))
            $fatal(1,"Independent compressed family is invalid");
          compressed_hits[compressed_family]++;
        end
        else compressed_illegal_hits++;
      end else if (pc > REF_MEM_BYTES-4) begin
        e.trap=1; e.cause=1; e.tval=pc+2; halted=1; return e;
      end
      e.insn = raw_instruction;
      if (!compressed_legal) begin
        e.trap=1; e.cause=2; e.tval=raw_instruction;
        illegal_hits++; halted=1; return e;
      end
      rs1 = instruction[19:15];
      rs2 = instruction[24:20];
      rd = int'(instruction[11:7]);
      f3 = int'(instruction[14:12]);
      f7 = int'(instruction[31:25]);
      a = regs[rs1];
      b = regs[rs2];
      immediate = $unsigned($signed(instruction) >>> 20);
      next_pc = pc + instruction_bytes;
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
          next_pc = pc + $unsigned(offset); value = pc + instruction_bytes; writes_rd = 1; op = 2;
        end
        32'h67: begin
          legal = f3 == 0;
          next_pc = (a + immediate) & 32'hfffffffe;
          value = pc + instruction_bytes; writes_rd = 1; op = 3;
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
          if (f7==1) begin
            // Host arithmetic, independently authored from the iterative RTL.
            signed_product = 64'($signed(a)) * 64'($signed(b));
            mixed_product = 64'($signed(a)) * {32'b0,b};
            unsigned_product = {32'b0,a} * {32'b0,b};
            case (f3)
              0: value=unsigned_product[31:0];
              1: value=signed_product[63:32];
              2: value=mixed_product[63:32];
              3: value=unsigned_product[63:32];
              4: begin
                if (b==0) value=32'hffffffff;
                else if (a==32'h80000000 && b==32'hffffffff) value=a;
                else value=$unsigned($signed(a)/$signed(b));
              end
              5: value=b==0 ? 32'hffffffff : a/b;
              6: begin
                if (b==0) value=a;
                else if (a==32'h80000000 && b==32'hffffffff) value=0;
                else value=$unsigned($signed(a)%$signed(b));
              end
              7: value=b==0 ? a : a%b;
              default: legal=0;
            endcase
            m_hits[f3]++;
          end else case ({instruction[31:25], instruction[14:12]})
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
        32'h0f: begin
          legal = f3==0 || f3==1;
          if (f3==0) op=37;
          else if (f3==1) fence_i_hits++;
        end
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
        e.trap = 1; e.cause = 2; e.tval = raw_instruction; illegal_hits++;
      end else begin
        if (op < 40) op_hits[op]++;
        if (next_pc[0]) begin
          e.trap = 1; e.cause = 0; e.tval = next_pc;
        end else if (is_load || is_store) begin
          if ((address % size) != 0) begin
            e.trap = 1; e.cause = is_store ? 6 : 4; e.tval = address;
          end else if (data_error || !address_valid(address,size)) begin
            e.trap = 1; e.cause = is_store ? 7 : 5; e.tval = address;
          end else begin
            lane = address % 4;
            e.mem_addr = address;
            word_value = get_word(address & 32'hfffffffc);
            if (is_load) begin
              value = 0;
              for (int unsigned i = 0; i < size; i++) value[8*i +: 8] = get_byte(address+i);
              if (external_read_valid) value=external_read_data >> (8*lane);
              if (f3 == 0) value=value & 32'hff;
              if (f3 == 1) value=value & 32'hffff;
              if (f3 == 4) value=value & 32'hff;
              if (f3 == 5) value=value & 32'hffff;
              if (f3 == 0 && value[7]) value = value | 32'hffffff00;
              if (f3 == 1 && value[15]) value = value | 32'hffff0000;
              e.mem_rmask = 4'(((1 << size) - 1) << lane);
              e.mem_rdata = external_read_valid ? external_read_data : word_value;
            end else begin
              e.mem_wmask = 4'(((1 << size) - 1) << lane);
              e.mem_wdata = b << (8 * lane);
              for (int unsigned i = 0; i < size; i++) put_byte(address+i,b[8*i +: 8]);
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
      external_read_valid = 0;
      pc = next_pc;
      order++;
      return e;
    endfunction
  endclass
  /* verilator lint_on DECLFILENAME */
endpackage
