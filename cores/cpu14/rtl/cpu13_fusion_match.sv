`timescale 1ns/1ps
// Match canonical decoded instructions. cpu08_decode retains the original
// compressed encodings/lengths and rejects illegal compressed encodings.
module cpu13_fusion_match(
  input cpu08_pkg::uop_t first_i,second_i,
  input logic enable_i,single_step_i,
  output logic eligible_o
);
  assign eligible_o=enable_i&&!single_step_i&&cpu13_fusion_pkg::lui_addi_pair(first_i,second_i);
endmodule
