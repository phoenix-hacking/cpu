`timescale 1ns/1ps
// One home bank of one physical tile. Probe acceptance revokes permission
// immediately and saves the displaced data until both channels have drained.
module cpu18_l2_private(
  input logic clk_i,rst_ni,input logic [1:0] set_i,review_set_i,
  input logic probe_i,downgrade_i,input cpu18_pkg::key_t key_i,
  input logic install_i,dirty_i,input cpu18_pkg::line_t line_i,
  input logic direct_i,input cpu18_pkg::line_t transfer_i,
  output cpu18_pkg::key_t echo_o,output cpu18_pkg::line_t snapshot_o,forward_o,
  output cpu18_pkg::copy_t current_o,review_o
);
  import cpu18_pkg::*;
  copy_t ways[4];
  assign current_o=ways[set_i];
  assign review_o=ways[review_set_i];
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      for(int i=0;i<4;i++) ways[i]<='0;
      echo_o<='0; snapshot_o<=0; forward_o<=0;
    end else begin
      if(probe_i) begin
        echo_o<=key_i;
        snapshot_o<=ways[set_i].data;
        ways[set_i].dirty<=0;
        ways[set_i].valid<=downgrade_i;
      end
      if(direct_i) forward_o<=transfer_i;
      if(install_i) ways[set_i]<='{1'b1,key_i.line,dirty_i,line_i};
    end
  end
endmodule
