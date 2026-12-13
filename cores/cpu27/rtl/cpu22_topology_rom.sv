`timescale 1ns/1ps
module cpu22_topology_rom #(parameter int T=64)(
  input logic [6:0] hart_i,input logic [1:0] memory_i,
  output logic present_o,output logic [5:0] core_o,
  output logic [1:0] node_o,output logic [7:0] distance_o,
  output logic [31:0] base_o,bytes_o
);
  assign present_o=int'(hart_i)<2*T;
  assign core_o=hart_i[6:1];
  assign node_o=2'(int'(core_o)/(T/4));
  assign distance_o=node_o==memory_i ? 8'd10 : 8'd20;
  assign base_o={8'h80,memory_i,22'b0};
  assign bytes_o=32'h400000;
endmodule
