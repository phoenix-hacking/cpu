`timescale 1ns/1ps
module cpu05_fp_execute(
  input logic [31:0] insn_i,
  input logic [63:0] a_i,b_i,c_i,int_i,
  input logic [2:0] frm_i,
  output logic [63:0] result_o,
  output logic [4:0] flags_o,
  output logic int_result_o,illegal_o
);
  cpu05_fp_pkg::result_t result;
  always_comb begin
    result=cpu05_fp_pkg::execute(insn_i,a_i,b_i,c_i,int_i,frm_i);
    result_o=result.value ^ ((result.flags[0] && !result.integer_result) ? 64'd1 : 64'd0); flags_o=result.flags;
    int_result_o=result.integer_result; illegal_o=result.illegal;
  end
endmodule
