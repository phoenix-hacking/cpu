`timescale 1ns/1ps
module cpu21_mesh_predict(
  input logic clk_i,rst_ni,observe_i,flush_i,
  input cpu21_mesh_pkg::req_t req_i,
  output logic stride_o,temporal_o,output logic signed [4:0] delta_o,
  output cpu21_mesh_pkg::tag_t successor_o
);
  import cpu21_mesh_pkg::*;
  // Strides are indexed by domain and signature, temporal transitions
  // by domain and source line. Only demand reads enter either table.
  logic [31:0] seen,twice,known;
  tag_t previous[32],next_tag[32],last[2];
  logic [1:0] have_last;
  logic signed [4:0] delta[32];
  wire [4:0] key={req_i.domain,req_i.signature};
  wire [4:0] src={req_i.domain,req_i.tag};
  assign delta_o=$signed({1'b0,req_i.tag})-$signed({1'b0,previous[key]});
  assign stride_o=twice[key] && delta_o!=0 && delta_o==delta[key];
  assign temporal_o=known[src] && next_tag[src]!=req_i.tag;
  assign successor_o=next_tag[src];
  always_ff @(posedge clk_i) begin
    if(!rst_ni || flush_i) begin
      seen<=0;twice<=0;known<=0;have_last<=0;
    end else if(observe_i) begin
      seen[key]<=1;twice[key]<=seen[key];
      previous[key]<=req_i.tag;delta[key]<=delta_o;
      if(have_last[req_i.domain]) begin
        known[{req_i.domain,last[req_i.domain]}]<=1;
        next_tag[{req_i.domain,last[req_i.domain]}]<=req_i.tag;
      end
      last[req_i.domain]<=req_i.tag;have_last[req_i.domain]<=1;
    end
  end
endmodule
