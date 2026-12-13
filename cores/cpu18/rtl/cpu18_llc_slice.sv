`timescale 1ns/1ps
// Clean LLC data is dispensable. Directory state is maintained separately.
// The 32 backing lines are unique for each home under either mapping.
module cpu18_llc_slice(
  input logic clk_i,rst_ni,input logic [7:0] lookup_i,review_i,write_line_i,
  input logic write_i,fill_i,drop_i,input cpu18_pkg::line_t write_data_i,fill_data_i,
  output cpu18_pkg::line_t backing_o,hit_data_o,review_data_o,review_backing_o,
  output logic hit_o,review_hit_o
);
  import cpu18_pkg::*;
  line_t ram[32],data[4];
  logic [7:0] tags[4];
  logic [3:0] present;
  wire [1:0] s=lookup_i[4:3],r=review_i[4:3];
  assign backing_o=ram[lookup_i[7:3]];
  assign hit_o=present[s] && tags[s]==lookup_i;
  assign hit_data_o=data[s];
  assign review_hit_o=present[r] && tags[r]==review_i;
  assign review_data_o=data[r];
  assign review_backing_o=ram[review_i[7:3]];
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      present<=0;
      for(int i=0;i<32;i++) ram[i]<=0;
      for(int i=0;i<4;i++) begin tags[i]<=0; data[i]<=0; end
    end else begin
      if(write_i) ram[write_line_i[7:3]]<=write_data_i;
      if(drop_i) present[s]<=0;
      if(fill_i) begin present[s]<=1; data[s]<=fill_data_i; tags[s]<=lookup_i; end
    end
  end
endmodule
