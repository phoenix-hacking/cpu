`timescale 1ns/1ps
module cpu21_mesh_rrip(
  input logic [3:0] valid_i,eligible_i,input cpu21_mesh_pkg::ages_t ages_i,
  output logic [1:0] victim_o,output cpu21_mesh_pkg::ages_t aged_o
);
  logic [1:0] oldest;
  logic [3:0] empty;
  always_comb begin
    empty=eligible_i & ~valid_i;
    oldest=0;
    victim_o=0;
    aged_o=ages_i;
    // Highest RRPV first, lowest way breaks ties. Jump directly to the
    // result of repeatedly aging the eligible set until one way hits 3.
    for(int w=3;w>=0;w--) begin
      if(eligible_i[w] && ages_i[w]>=oldest) begin
        victim_o=2'(w);
        oldest=ages_i[w];
      end
    end
    for(int w=3;w>=0;w--) begin
      if(empty[w]) victim_o=2'(w);
      if(empty==0 && eligible_i[w])
        aged_o[w]=ages_i[w]+(2'd3-oldest);
    end
  end
endmodule
