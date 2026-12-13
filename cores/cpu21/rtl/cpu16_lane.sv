`timescale 1ns/1ps
module cpu16_lane (
  input cpu16_pkg::op_t op_i,
  input logic [63:0] left_i, right_i,
  output logic [63:0] result_o
);
  import cpu16_pkg::*;
  always_comb begin
    case (op_i)
      ADD:    result_o = left_i + right_i;
      SUB:    result_o = left_i - right_i;
      AND_OP: result_o = left_i & right_i;
      OR_OP:  result_o = left_i | right_i;
      XOR_OP: result_o = left_i ^ right_i;
      MINU:   result_o = left_i < right_i ? left_i : right_i;
      MAXU:   result_o = left_i > right_i ? left_i : right_i;
      default: result_o = left_i;
    endcase
  end
endmodule
