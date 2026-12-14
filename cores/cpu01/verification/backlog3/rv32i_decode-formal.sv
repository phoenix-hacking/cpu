`timescale 1ns/1ps
// Decode the unprivileged RV32I base integer encodings. Reserved encodings
// trap in this teaching EEI. Extension instructions are deliberately rejected.
module rv32i_decode (
  input logic [31:0] insn_i,
  output cpu01_pkg::decode_t dec_o
);

  always_comb begin
    dec_o = '0;
    dec_o.illegal = 1'b0;
    dec_o.kind = cpu01_pkg::OP_ALU;
    dec_o.alu_op = cpu01_pkg::ALU_ADD;
    dec_o.rs1 = insn_i[19:15];
    dec_o.rs2 = insn_i[24:20];
    dec_o.rd = insn_i[11:7];
    dec_o.funct3 = insn_i[14:12];
    dec_o.imm = {{20{insn_i[31]}}, insn_i[31:20]};
    case (insn_i[6:0])
      7'b0110111: begin // LUI
        dec_o.kind = cpu01_pkg::OP_LUI;
        dec_o.imm = {insn_i[31:12], 12'b0};
      end
      7'b0010111: begin // AUIPC
        dec_o.kind = cpu01_pkg::OP_AUIPC;
        dec_o.imm = {insn_i[31:12], 12'b0};
      end
      7'b1101111: begin // JAL
        dec_o.kind = cpu01_pkg::OP_JAL;
        dec_o.imm = {{11{insn_i[31]}}, insn_i[31], insn_i[19:12],
                     insn_i[20], insn_i[30:21], 1'b0};
      end
      7'b1100111: begin // JALR
        dec_o.kind = cpu01_pkg::OP_JALR;
        dec_o.illegal = insn_i[14:12] != 3'b000;
      end
      7'b1100011: begin // Six branch predicates, with a scattered B immediate.
        dec_o.kind = cpu01_pkg::OP_BRANCH;
        dec_o.imm = {{19{insn_i[31]}}, insn_i[31], insn_i[7],
                     insn_i[30:25], insn_i[11:8], 1'b0};
        case (insn_i[14:12])
          3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111: ;
          default: dec_o.illegal = 1'b1;
        endcase
      end
      7'b0000011: begin
        dec_o.kind = cpu01_pkg::OP_LOAD;
        case (insn_i[14:12])
          3'b000, 3'b001, 3'b010, 3'b100, 3'b101: ;
          default: dec_o.illegal = 1'b1;
        endcase
      end
      7'b0100011: begin
        dec_o.kind = cpu01_pkg::OP_STORE;
        dec_o.imm = {{20{insn_i[31]}}, insn_i[31:25], insn_i[11:7]};
        case (insn_i[14:12])
          3'b000, 3'b001, 3'b010: ;
          default: dec_o.illegal = 1'b1;
        endcase
      end
      7'b0010011: begin // OP-IMM
        dec_o.use_imm = 1'b1;
        case (insn_i[14:12])
          3'b000: dec_o.alu_op = cpu01_pkg::ALU_ADD;
          3'b010: dec_o.alu_op = cpu01_pkg::ALU_SLT;
          3'b011: dec_o.alu_op = cpu01_pkg::ALU_SLTU;
          3'b100: dec_o.alu_op = cpu01_pkg::ALU_XOR;
          3'b110: dec_o.alu_op = cpu01_pkg::ALU_OR;
          3'b111: dec_o.alu_op = cpu01_pkg::ALU_AND;
          3'b001: begin
            dec_o.alu_op = cpu01_pkg::ALU_SLL;
            dec_o.illegal = insn_i[31:25] != 7'b0000000;
          end
          3'b101: begin
            dec_o.alu_op = insn_i[30] ? cpu01_pkg::ALU_SRA : cpu01_pkg::ALU_SRL;
            dec_o.illegal = (insn_i[31:25] != 7'b0000000) &&
                            (insn_i[31:25] != 7'b0100000);
          end
          default: dec_o.illegal = 1'b1;
        endcase
      end
      7'b0110011: begin // OP; only ADD/SUB and SRL/SRA use funct7=0100000.
        case (insn_i[14:12])
          3'b000: dec_o.alu_op = insn_i[30] ? cpu01_pkg::ALU_SUB : cpu01_pkg::ALU_ADD;
          3'b001: dec_o.alu_op = cpu01_pkg::ALU_SLL;
          3'b010: dec_o.alu_op = cpu01_pkg::ALU_SLT;
          3'b011: dec_o.alu_op = cpu01_pkg::ALU_SLTU;
          3'b100: dec_o.alu_op = cpu01_pkg::ALU_XOR;
          3'b101: dec_o.alu_op = insn_i[30] ? cpu01_pkg::ALU_SRA : cpu01_pkg::ALU_SRL;
          3'b110: dec_o.alu_op = cpu01_pkg::ALU_OR;
          3'b111: dec_o.alu_op = cpu01_pkg::ALU_AND;
          default: dec_o.illegal = 1'b1;
        endcase
        dec_o.illegal = (insn_i[31:25] != 7'b0000000) &&
                        !((insn_i[31:25] == 7'b0100000) &&
                          ((insn_i[14:12] == 3'b000) ||
                           (insn_i[14:12] == 3'b101)));
      end
      7'b0001111: begin // FENCE: all earlier accesses have completed here.
        dec_o.kind = cpu01_pkg::OP_FENCE;
        dec_o.illegal = insn_i[14:12] != 3'b000; // Zifencei is a later stage.
      end
      7'b1110011: begin
        if (insn_i == 32'h00000073) dec_o.kind = cpu01_pkg::OP_ECALL;
        else if (insn_i == 32'h00100073) dec_o.kind = cpu01_pkg::OP_EBREAK;
        else dec_o.illegal = 1'b1;
      end
      default: dec_o.illegal = 1'b1;
    endcase
  end
endmodule
