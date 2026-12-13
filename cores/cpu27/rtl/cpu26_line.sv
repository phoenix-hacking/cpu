`timescale 1ns/1ps
module cpu26_line(
  input logic [143:0] encoded_i,
  output logic [127:0] data_o,
  output logic ce_o,ue_o
);
  import cpu26_ecc_pkg::*;
  result_t lo,hi;
  always_comb begin
    lo=decode(encoded_i[71:0]);
    hi=decode(encoded_i[143:72]);
    ue_o=lo.ue || hi.ue;
    ce_o=!ue_o && (lo.ce || hi.ce);
    data_o=ue_o ? '0 : {hi.data,lo.data};
  end
endmodule
