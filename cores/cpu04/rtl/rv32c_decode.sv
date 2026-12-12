`timescale 1ns/1ps
// RV32 integer C v2.0. Hints expand to their architectural no-op equivalent.
// Floating-point and RV64 encodings, reserved forms and RV32 shamt[5] trap.
module rv32c_decode (
  input logic [15:0] insn_i,
  output logic [31:0] insn_o,
  output logic illegal_o
);
  logic [4:0] rd, rs2, rdp, rs1p, rs2p;
  logic [31:0] imm;
  function automatic logic [31:0] itype(
    input logic [11:0] v, input logic [4:0] s,
    input logic [2:0] f, input logic [4:0] d, input logic [6:0] op
  );
    return {v[11:0],s,f,d,op};
  endfunction
  function automatic logic [31:0] rtype(
    input logic [6:0] f7, input logic [4:0] s2,s1,
    input logic [2:0] f3, input logic [4:0] d
  );
    return {f7,s2,s1,f3,d,7'b0110011};
  endfunction
  function automatic logic [31:0] stype(
    input logic [11:0] v, input logic [4:0] s2,s1
  );
    return {v[11:5],s2,s1,3'b010,v[4:0],7'b0100011};
  endfunction
  function automatic logic [31:0] jtype(input logic [20:1] v,input logic [4:0] d);
    return {v[20],v[10:1],v[11],v[19:12],d,7'b1101111};
  endfunction
  function automatic logic [31:0] btype(
    input logic [12:1] v,input logic [4:0] s,input logic neq
  );
    return {v[12],v[10:5],5'b0,s,2'b00,neq,v[4:1],v[11],7'b1100011};
  endfunction
  always_comb begin
    rd = insn_i[11:7]; rs2 = insn_i[6:2];
    rdp = {2'b01,insn_i[4:2]};
    rs1p = {2'b01,insn_i[9:7]}; rs2p = rdp;
    imm = '0; insn_o = 32'h00000013; illegal_o = 1'b0;
    case (insn_i[1:0])
      2'b00: case (insn_i[15:13])
        3'b000: begin // C.ADDI4SPN
          imm = {22'b0,insn_i[10:7],insn_i[12:11],insn_i[5],insn_i[6],2'b0};
          insn_o = itype(imm[11:0],5'd2,3'b000,rdp,7'b0010011);
          illegal_o = imm == 0;
        end
        3'b010: begin // C.LW
          imm = {25'b0,insn_i[5],insn_i[12:10],insn_i[6],2'b0};
          insn_o = itype(imm[11:0],rs1p,3'b010,rdp,7'b0000011);
        end
        3'b110: begin // C.SW
          imm = {25'b0,insn_i[5],insn_i[12:10],insn_i[6],2'b0};
          insn_o = stype(imm[11:0],rs2p,rs1p);
        end
        default: illegal_o = 1'b1;
      endcase
      2'b01: case (insn_i[15:13])
        3'b000: begin // C.ADDI / C.NOP / hints
          imm = {{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
          insn_o = itype(imm[11:0],rd,3'b000,rd,7'b0010011);
        end
        3'b001,3'b101: begin // C.JAL (RV32) / C.J
          imm = {{20{insn_i[12]}},insn_i[12],insn_i[8],insn_i[10:9],
                 insn_i[6],insn_i[7],insn_i[2],insn_i[11],insn_i[5:3],1'b0};
          insn_o = jtype(imm[20:1],insn_i[15:13] == 3'b001 ? 5'd1 : 5'd0);
        end
        3'b010: begin // C.LI
          imm = {{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
          insn_o = itype(imm[11:0],5'b0,3'b000,rd,7'b0010011);
        end
        3'b011: begin
          if (rd == 5'd2) begin // C.ADDI16SP
            imm = {{22{insn_i[12]}},insn_i[12],insn_i[4:3],insn_i[5],
                   insn_i[2],insn_i[6],4'b0};
            insn_o = itype(imm[11:0],5'd2,3'b000,5'd2,7'b0010011);
          end else begin // C.LUI; rd=x0 is a hint when nzimm != 0.
            imm = {{14{insn_i[12]}},insn_i[12],insn_i[6:2],12'b0};
            insn_o = {imm[31:12],rd,7'b0110111};
          end
          illegal_o = imm == 0;
        end
        3'b100: begin
          case (insn_i[11:10])
            2'b00,2'b01: begin // C.SRLI / C.SRAI
              imm = {21'b0,insn_i[10],5'b0,insn_i[6:2]};
              insn_o = itype(imm[11:0],rs1p,3'b101,rs1p,7'b0010011);
              illegal_o = insn_i[12];
            end
            2'b10: begin // C.ANDI
              imm = {{26{insn_i[12]}},insn_i[12],insn_i[6:2]};
              insn_o = itype(imm[11:0],rs1p,3'b111,rs1p,7'b0010011);
            end
            default: begin
              illegal_o = insn_i[12]; // RV64 SUBW/ADDW/reserved.
              case (insn_i[6:5])
                2'b00: insn_o = rtype(7'b0100000,rs2p,rs1p,3'b000,rs1p);
                2'b01: insn_o = rtype(7'b0000000,rs2p,rs1p,3'b100,rs1p);
                2'b10: insn_o = rtype(7'b0000000,rs2p,rs1p,3'b110,rs1p);
                default: insn_o = rtype(7'b0000000,rs2p,rs1p,3'b111,rs1p);
              endcase
            end
          endcase
        end
        3'b110,3'b111: begin // C.BEQZ / C.BNEZ
          imm = {{23{insn_i[12]}},insn_i[12],insn_i[6:5],insn_i[2],
                 insn_i[11:10],insn_i[4:3],1'b0};
          insn_o = btype(imm[12:1],rs1p,insn_i[13]);
        end
        default: illegal_o = 1'b1;
      endcase
      2'b10: case (insn_i[15:13])
        3'b000: begin // C.SLLI
          imm = {27'b0,insn_i[6:2]};
          insn_o = itype(imm[11:0],rd,3'b001,rd,7'b0010011);
          illegal_o = insn_i[12];
        end
        3'b010: begin // C.LWSP
          imm = {24'b0,insn_i[3:2],insn_i[12],insn_i[6:4],2'b0};
          insn_o = itype(imm[11:0],5'd2,3'b010,rd,7'b0000011);
          illegal_o = rd == 0;
        end
        3'b100: begin
          if (!insn_i[12]) begin
            if (rs2 == 0) begin // C.JR
              insn_o = itype(12'b0,rd,3'b000,5'b0,7'b1100111);
              illegal_o = rd == 0;
            end else insn_o = rtype(7'b0,rs2,5'b0,3'b000,rd); // C.MV
          end else begin
            if (rs2 == 0) begin
              if (rd == 0) insn_o = 32'h00100073; // C.EBREAK
              else insn_o = itype(12'b0,rd,3'b000,5'd1,7'b1100111); // C.JALR
            end else insn_o = rtype(7'b0,rs2,rd,3'b000,rd); // C.ADD
          end
        end
        3'b110: begin // C.SWSP
          imm = {24'b0,insn_i[8:7],insn_i[12:9],2'b0};
          insn_o = stype(imm[11:0],rs2,5'd2);
        end
        default: illegal_o = 1'b1;
      endcase
      default: illegal_o = 1'b1;
    endcase
  end
endmodule
