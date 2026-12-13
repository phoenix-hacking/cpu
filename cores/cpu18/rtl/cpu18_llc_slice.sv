`timescale 1ns/1ps
// Clean LLC data is dispensable. Directory state is maintained separately.
// The backing lines are unique for each home under either mapping.
module cpu18_llc_slice #(parameter bit LARGE=0,
  localparam int HIGH=LARGE ? 19 : 7)(
  input logic clk_i,rst_ni,reduced_i,input logic [19:0] lookup_i,review_i,write_line_i,
  input logic write_i,fill_i,drop_i,input cpu18_pkg::line_t write_data_i,fill_data_i,
  output cpu18_pkg::line_t backing_o,hit_data_o,review_data_o,review_backing_o,
  output logic hit_o,review_hit_o
);
  import cpu18_pkg::*;
  line_t ram[1<<(HIGH-2)],data[4];
  logic [19:0] tags[4];
  logic [3:0] present;
  wire [1:0] s=cache_slot(lookup_i,reduced_i),r=cache_slot(review_i,reduced_i);
  assign backing_o=ram[lookup_i[HIGH:3]];
  assign hit_o=present[s] && tags[s]==lookup_i;
  assign hit_data_o=data[s];
  assign review_hit_o=present[r] && tags[r]==review_i;
  assign review_data_o=data[r];
  assign review_backing_o=ram[review_i[HIGH:3]];
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      present<=0;
      // The large backing store is loaded by the platform before release.
      if(!LARGE) for(int i=0;i<32;i++) ram[i]<=0;
      for(int i=0;i<4;i++) begin tags[i]<=0; data[i]<=0; end
    end else begin
      if(write_i) ram[write_line_i[HIGH:3]]<=write_data_i;
      if(drop_i) present[s]<=0;
      if(fill_i) begin present[s]<=1; data[s]<=fill_data_i; tags[s]<=lookup_i; end
    end
  end
endmodule
