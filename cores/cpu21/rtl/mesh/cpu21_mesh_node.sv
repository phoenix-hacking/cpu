`timescale 1ns/1ps
module cpu21_mesh_node(
  input logic clk_i,rst_ni,input logic [4:0] node_i,input cpu21_mesh_net_pkg::enable_t enable_i,
  input cpu21_mesh_net_pkg::mask_t valid_i,output cpu21_mesh_net_pkg::mask_t ready_o,input cpu21_mesh_net_pkg::msg_t [3:0] message_i,
  output cpu21_mesh_net_pkg::mask_t reject_o,input cpu21_mesh_net_pkg::mask_t reject_ready_i,
  output cpu21_mesh_net_pkg::header_t [3:0] rejected_o,
  output cpu21_mesh_net_pkg::mask_t valid_o,input cpu21_mesh_net_pkg::mask_t ready_i,output cpu21_mesh_net_pkg::msg_t [3:0] message_o,
  input cpu21_mesh_net_pkg::lane_t [3:0] incoming_i,output cpu21_mesh_net_pkg::lane_t [3:0] outgoing_o,
  input cpu21_mesh_net_pkg::mask_t [3:0] release_i,output cpu21_mesh_net_pkg::mask_t [3:0] release_o,
  output cpu21_mesh_net_pkg::tap_t [4:0] taps_o,output cpu21_mesh_net_pkg::counts_t [4:0] level_o,
  output logic fault_o,idle_o
);
  import cpu21_mesh_net_pkg::*;
  mask_t [4:0] spaces,popped,locked,replacing;
  lane_t [4:0] forward_bus;
  logic [4:0][2:0] port_id;
  mask_t take,errors,busy,pipes;
  lane_t [3:0] local_tx;
  assign fault_o=|errors;
  assign idle_o=!(|level_o || |busy || |pipes || |locked);
  assign release_o=popped[3:0];
  for(genvar c=0;c<V;c++) begin: interfaces
    lane_t rx;
    assign rx='{forward_bus[LOCAL].valid && forward_bus[LOCAL].item.vc==2'(c),forward_bus[LOCAL].item};
    cpu21_mesh_adapter adapter(.clk_i,.rst_ni,.node_i,.vc_i(2'(c)),
      .valid_i(valid_i[c]),.ready_o(ready_o[c]),.message_i(message_i[c]),.reject_o(reject_o[c]),
      .reject_ready_i(reject_ready_i[c]),.rejected_o(rejected_o[c]),
      .tx_o(local_tx[c]),.tx_ready_i(take[c]),.rx_i(rx),.rx_ready_o(spaces[LOCAL][c]),
      .valid_o(valid_o[c]),.ready_i(ready_i[c]),.message_o(message_o[c]),
      .fault_o(errors[c]),.occupied_o(busy[c]));
  end
  cpu21_mesh_router router(.clk_i,.rst_ni,.node_i,.incoming_i,.local_i(local_tx),
    .local_ready_o(take),.space_i(spaces),.forward_o(forward_bus),.port_o(port_id),
    .release_o(popped),.lock_o(locked),.replace_o(replacing),.level_o);
  for(genvar d=0;d<P;d++) begin: outputs
    counts_t tokens,returning;
    mask_t refund;
    if(d!=LOCAL) begin: neighbor
      cpu21_mesh_link link(.clk_i,.rst_ni,.advance_i(enable_i.advance[d]),.refund_i(enable_i.refund[d]),
        .release_i(release_i[d]),.launch_i(forward_bus[d]),.incoming_o(outgoing_o[d]),
        .space_o(spaces[d]),.credits_o(tokens),.returning_o(returning),.refund_o(refund),.occupied_o(pipes[d]));
    end else begin: terminal
      assign tokens=0;assign returning=0;assign refund=0;
    end
    assign taps_o[d]='{forward_bus[d],port_id[d],locked[d],replacing[d],tokens,returning,refund};
  end
endmodule
