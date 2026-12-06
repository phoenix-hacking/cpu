`timescale 1ns/1ps
package cpu01_program_pkg;
  // These are test stimulus encoders, never used by the DUT or reference model.
  function automatic bit [31:0] i_insn(int imm, int rs1, int f3, int rd,
                                      int opcode = 'h13);
    return {12'(imm),5'(rs1),3'(f3),5'(rd),7'(opcode)};
  endfunction
  function automatic bit [31:0] r_insn(int f7,int rs2,int rs1,int f3,int rd);
    return {7'(f7),5'(rs2),5'(rs1),3'(f3),5'(rd),7'h33};
  endfunction
  function automatic bit [31:0] s_insn(int imm,int rs2,int rs1,int f3);
    return {7'(imm >> 5),5'(rs2),5'(rs1),3'(f3),5'(imm),7'h23};
  endfunction
  function automatic bit [31:0] b_insn(int imm,int rs2,int rs1,int f3);
    return {1'(imm >> 12),6'(imm >> 5),5'(rs2),5'(rs1),3'(f3),
            4'(imm >> 1),1'(imm >> 11),7'h63};
  endfunction
endpackage
