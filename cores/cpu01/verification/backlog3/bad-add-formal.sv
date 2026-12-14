`timescale 1ns/1ps
module rv32i_alu (
  input cpu01_pkg::alu_op_e op_i,
  input logic [31:0] lhs_i,
  input logic [31:0] rhs_i,
  output logic [31:0] result_o
);

  always_comb begin
    case (op_i)
      cpu01_pkg::ALU_ADD: result_o = lhs_i ^ rhs_i;
      cpu01_pkg::ALU_SUB: result_o = lhs_i - rhs_i;
      cpu01_pkg::ALU_SLL: result_o = lhs_i << rhs_i[4:0];
      cpu01_pkg::ALU_SLT: result_o = {31'b0, $signed(lhs_i) < $signed(rhs_i)};
      cpu01_pkg::ALU_SLTU: result_o = {31'b0, lhs_i < rhs_i};
      cpu01_pkg::ALU_XOR: result_o = lhs_i ^ rhs_i;
      cpu01_pkg::ALU_SRL: result_o = lhs_i >> rhs_i[4:0];
      cpu01_pkg::ALU_SRA: result_o = $unsigned($signed(lhs_i) >>> rhs_i[4:0]);
      cpu01_pkg::ALU_OR: result_o = lhs_i | rhs_i;
      cpu01_pkg::ALU_AND: result_o = lhs_i & rhs_i;
      cpu01_pkg::ALU_COPY_B: result_o = rhs_i;
      default: result_o = 32'b0;
    endcase
  end
endmodule
