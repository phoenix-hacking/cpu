`timescale 1ns/1ps
// CPU-side memory-order observation. A home can evict a line while a
// matching read is still queued. A recall removes a coherence token, but
// only a committed write changes the observed version. Watch all four
// linearization ports, including later writes to an already evicted PA.
module cpu22_core(
  input logic [63:0] pa_i,
  input logic [3:0][20:0] writes_i,
  input logic snoop_i,input logic [63:0] snoop_addr_i,
  output logic conflict_o
);
  always_comb begin
    conflict_o=snoop_i && pa_i[63:4]==snoop_addr_i[63:4];
    for(int d=0;d<4;d++) if(writes_i[d][20] && pa_i[63:4]=={40'h80,writes_i[d][19:0]})
      conflict_o=1;
  end
endmodule
