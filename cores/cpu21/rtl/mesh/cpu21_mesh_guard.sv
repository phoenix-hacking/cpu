`timescale 1ns/1ps
module cpu21_mesh_guard(
  input logic [63:0] address_i,input logic signed [64:0] delta_i,
  input logic readable_i,normal_i,current_i,
  output logic [63:0] address_o,output logic safe_o
);
  // Both unsigned endpoints require a bit beyond the address width.
  logic signed [65:0] sum;
  always_comb begin
    sum=$signed({2'b0,address_i})+66'(delta_i);
    address_o=sum[63:0];
    safe_o=current_i && readable_i && normal_i && delta_i!=0 &&
           sum[65:64]==0 && sum[63:12]==address_i[63:12] && sum[7:0]==address_i[7:0];
  end
endmodule
