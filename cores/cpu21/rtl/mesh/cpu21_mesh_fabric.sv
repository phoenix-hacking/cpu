`timescale 1ns/1ps
// Four physical compass ports plus local ejection. Each directed edge
// terminates on the opposite compass input at the adjacent coordinate.
module cpu21_mesh_fabric(
  input logic clk_i,rst_ni,input cpu21_mesh_net_pkg::enable_t enable_i[32],
  input cpu21_mesh_net_pkg::mask_t valid_i[32],output cpu21_mesh_net_pkg::mask_t ready_o[32],
  input cpu21_mesh_net_pkg::msg_t [3:0] message_i[32],
  output cpu21_mesh_net_pkg::mask_t reject_o[32],input cpu21_mesh_net_pkg::mask_t reject_ready_i[32],
  output cpu21_mesh_net_pkg::header_t [3:0] rejected_o[32],
  output cpu21_mesh_net_pkg::mask_t valid_o[32],input cpu21_mesh_net_pkg::mask_t ready_i[32],
  output cpu21_mesh_net_pkg::msg_t [3:0] message_o[32],
  output cpu21_mesh_net_pkg::tap_t [4:0] taps_o[32],output cpu21_mesh_net_pkg::counts_t [4:0] level_o[32],
  output logic [31:0] fault_o,output logic idle_o
);
  import cpu21_mesh_net_pkg::*;
  lane_t [3:0] outgoing[N];
  mask_t [3:0] freed[N];
  logic [31:0] quiet;
  assign idle_o=&quiet;
  for(genvar t=0;t<N;t++) begin: nodes
    lane_t [3:0] incoming;
    mask_t [3:0] returned;
    for(genvar d=0;d<4;d++) begin: directions
      localparam int J=t+(d==WEST ? -1 : d==EAST ? 1 : d==NORTH ? -4 : 4);
      if((d==WEST && t%4==0)||(d==EAST && t%4==3)||J<0||J>=N) begin: boundary
        assign incoming[d]='0;
        assign returned[d]='0;
      end else begin: connected
        assign incoming[d]=outgoing[J][d^1];
        assign returned[d]=freed[J][d^1];
      end
    end
    cpu21_mesh_node node(.clk_i,.rst_ni,.node_i(5'(t)),.enable_i(enable_i[t]),
      .valid_i(valid_i[t]),.ready_o(ready_o[t]),.message_i(message_i[t]),
      .reject_o(reject_o[t]),.reject_ready_i(reject_ready_i[t]),.rejected_o(rejected_o[t]),
      .valid_o(valid_o[t]),.ready_i(ready_i[t]),.message_o(message_o[t]),
      .incoming_i(incoming),.outgoing_o(outgoing[t]),.release_i(returned),.release_o(freed[t]),
      .taps_o(taps_o[t]),.level_o(level_o[t]),.fault_o(fault_o[t]),.idle_o(quiet[t]));
  end
endmodule
