`timescale 1ns/1ps
// Thirty-two shift/add or restoring-division steps. Result is retained until
// acknowledged; abort and reset discard both partial and completed operations.
module rv32m_iterative (
  input logic clk_i, rst_ni, abort_i,
  input logic req_valid_i,
  output logic req_ready_o,
  input logic [2:0] op_i,
  input logic [31:0] lhs_i, rhs_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output logic [31:0] result_o,
  output logic busy_o
);
  logic active_q, valid_q;
  logic [2:0] op_q;
  logic [5:0] count_q;
  logic [63:0] product_q, multiplicand_q;
  logic [31:0] multiplier_q, quotient_q, divisor_q;
  logic [31:0] remainder_q;
  logic negate_product_q, negate_quotient_q, negate_remainder_q;
  logic [31:0] result_q;
  logic signed_lhs, signed_rhs;
  logic [31:0] lhs_magnitude, rhs_magnitude;
  logic [63:0] product_next, product_signed;
  logic [32:0] trial_remainder;
  logic [31:0] remainder_next;
  logic [31:0] quotient_next;
  assign signed_lhs = op_i == 3'b001 || op_i == 3'b010 || op_i == 3'b100 || op_i == 3'b110;
  assign signed_rhs = op_i == 3'b001 || op_i == 3'b100 || op_i == 3'b110;
  assign lhs_magnitude = signed_lhs && lhs_i[31] ? -lhs_i : lhs_i;
  assign rhs_magnitude = signed_rhs && rhs_i[31] ? -rhs_i : rhs_i;
  assign product_next = product_q + (multiplier_q[0] ? multiplicand_q : 64'b0);
  assign product_signed = negate_product_q ? -product_next : product_next;
  assign trial_remainder = {remainder_q[31:0],quotient_q[31]};
  assign remainder_next = 32'(trial_remainder >= {1'b0,divisor_q} ?
                          trial_remainder - {1'b0,divisor_q} : trial_remainder);
  assign quotient_next = {quotient_q[30:0],trial_remainder >= {1'b0,divisor_q}};
  assign req_ready_o = !active_q && !valid_q && !abort_i;
  assign rsp_valid_o = valid_q;
  assign result_o = result_q;
  assign busy_o = active_q;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      active_q <= 0; valid_q <= 0; count_q <= 0; op_q <= 0;
      product_q <= 0; multiplicand_q <= 0; multiplier_q <= 0;
      quotient_q <= 0; divisor_q <= 0; remainder_q <= 0;
      negate_product_q <= 0; negate_quotient_q <= 0; negate_remainder_q <= 0;
      result_q <= 0;
    end else if (abort_i) begin
      active_q <= 0; valid_q <= 0;
    end else begin
      if (valid_q && rsp_ready_i) valid_q <= 0;
      if (req_valid_i && req_ready_o) begin
        op_q <= op_i; count_q <= 0; active_q <= 1;
        product_q <= 0; multiplicand_q <= {32'b0,lhs_magnitude};
        multiplier_q <= rhs_magnitude;
        quotient_q <= lhs_magnitude; divisor_q <= rhs_magnitude; remainder_q <= 0;
        negate_product_q <= (signed_lhs && lhs_i[31]) ^ (signed_rhs && rhs_i[31]);
        negate_quotient_q <= op_i[2] && !op_i[0] && (lhs_i[31] ^ rhs_i[31]) && rhs_i != 0;
        negate_remainder_q <= op_i[2] && !op_i[0] && lhs_i[31];
      end else if (active_q) begin
        count_q <= count_q + 6'd1;
        if (!op_q[2]) begin
          product_q <= product_next;
          multiplicand_q <= multiplicand_q << 1;
          multiplier_q <= multiplier_q >> 1;
          if (count_q == 6'd31) result_q <= op_q == 0 ? product_signed[31:0] : product_signed[63:32];
        end else begin
          remainder_q <= remainder_next[31:0]; quotient_q <= quotient_next;
          if (count_q == 6'd31) begin
            if (op_q[1]) result_q <= negate_remainder_q ? -remainder_next[31:0] : remainder_next[31:0];
            else result_q <= negate_quotient_q ? -quotient_next : quotient_next;
          end
        end
        if (count_q == 6'd31) begin active_q <= 0; valid_q <= 1; end
      end
    end
  end
endmodule
