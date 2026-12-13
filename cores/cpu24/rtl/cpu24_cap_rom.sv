`timescale 1ns/1ps
module cpu24_cap_rom import cpu24_pkg::*; #(parameter int T=64,BIG=T/2)(
  input logic [6:0] hart_i,output capability_t cap_o,output logic present_o
);
  always_comb begin
    present_o=int'(hart_i)<2*T;
    cap_o='0;
    if(present_o) begin
      cap_o.hart=hart_i;
      cap_o.tile=hart_i[6:1];
      cap_o.node=2'(int'(hart_i)/(T/2));
      cap_o.compact_core=int'(hart_i)>=2*BIG;
      cap_o.lanes=cap_o.compact_core ? 1 : 2;
      // Vector profile 1 denotes the inherited CPU16 educational subset.
      cap_o.profile='{64'h800000000014112d,256,64,64,4'b1011,4'b0011,1};
    end
  end
endmodule
