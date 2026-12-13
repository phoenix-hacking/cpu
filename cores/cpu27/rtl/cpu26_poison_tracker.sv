`timescale 1ns/1ps
module cpu26_poison_tracker(
  input logic clk,rst_n,set_i,clear_i,input logic [3:0] index_i,
  output logic poisoned_o
);
  logic [15:0] poison;
  assign poisoned_o=poison[index_i];
  always_ff @(posedge clk)
    if(!rst_n) poison<=0;
    else if(set_i) poison[index_i]<=1;
    else if(clear_i) poison[index_i]<=0;
endmodule
