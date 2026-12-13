`timescale 1ns/1ps
// Four physical compass ports plus local ejection. Each directed edge
// terminates on the opposite compass input at the adjacent coordinate.
module cpu21_smp_fabric #(parameter bit GUARDED=0)(
  // A delayed transfer can be presented again at the receiving edge.
  // Its direction names the original forward link for both resources.
  input logic [15:0] epoch_i,late_epoch_i,input logic [3:0] late_src_i,
  input logic [1:0] late_dir_i,input cpu21_smp_net_pkg::lane_t late_i,
  input cpu21_smp_net_pkg::mask_t late_release_i,output logic [1:0] discarded_o,
  input logic clk_i,rst_ni,input cpu21_smp_net_pkg::enable_t enable_i[16],
  input cpu21_smp_net_pkg::mask_t valid_i[16],output cpu21_smp_net_pkg::mask_t ready_o[16],
  input cpu21_smp_net_pkg::msg_t [3:0] message_i[16],
  output cpu21_smp_net_pkg::mask_t reject_o[16],input cpu21_smp_net_pkg::mask_t reject_ready_i[16],
  output cpu21_smp_net_pkg::header_t [3:0] rejected_o[16],
  output cpu21_smp_net_pkg::mask_t valid_o[16],input cpu21_smp_net_pkg::mask_t ready_i[16],
  output cpu21_smp_net_pkg::msg_t [3:0] message_o[16],
  output cpu21_smp_net_pkg::tap_t [4:0] taps_o[16],output cpu21_smp_net_pkg::counts_t [4:0] level_o[16],
  output logic [15:0] fault_o,output logic idle_o
);
  import cpu21_smp_net_pkg::*;
  lane_t [3:0] outgoing[N];
  mask_t [3:0] freed[N];
  logic [15:0] quiet;
  logic [15:0][3:0] dropped;
  assign idle_o=&quiet;
  assign discarded_o={GUARDED && (|late_release_i) && late_epoch_i!=epoch_i,|dropped};
  for(genvar t=0;t<N;t++) begin: nodes
    lane_t [3:0] incoming;
    mask_t [3:0] returned;
    for(genvar d=0;d<4;d++) begin: directions
      localparam int J=t+(d==WEST ? -1 : d==EAST ? 1 : d==NORTH ? -4 : 4);
      if((d==WEST && t%4==0)||(d==EAST && t%4==3)||J<0||J>=N) begin: boundary
        assign dropped[t][d]=0;
        assign incoming[d]='0;
        assign returned[d]='0;
      end else if(GUARDED) begin: guarded
        // Live pop pulses are synchronous and cannot survive drain.
        // Stored refunds carry their saved epoch across the boundary.
        wire on_rx=late_src_i==4'(J) && late_dir_i==2'(d^1);
        wire on_tx=late_src_i==4'(t) && late_dir_i==2'(d);
        wire old=late_i.item.hdr.epoch!=epoch_i;
        wire stale=outgoing[J][d^1].valid && outgoing[J][d^1].item.hdr.epoch!=epoch_i;
        assign dropped[t][d]=stale || (on_rx && late_i.valid && old);
        assign incoming[d]=on_rx && late_i.valid && !old ? late_i :
                           (stale ? '0 : outgoing[J][d^1]);
        assign returned[d]=freed[J][d^1] |
          ((on_tx && late_epoch_i==epoch_i) ? late_release_i : 4'b0);
      end else begin: connected
        assign dropped[t][d]=0;
        assign incoming[d]=outgoing[J][d^1];
        assign returned[d]=freed[J][d^1];
      end
    end
    cpu21_smp_node node(.clk_i,.rst_ni,.node_i(4'(t)),.enable_i(enable_i[t]),
      .valid_i(valid_i[t]),.ready_o(ready_o[t]),.message_i(message_i[t]),
      .reject_o(reject_o[t]),.reject_ready_i(reject_ready_i[t]),.rejected_o(rejected_o[t]),
      .valid_o(valid_o[t]),.ready_i(ready_i[t]),.message_o(message_o[t]),
      .incoming_i(incoming),.outgoing_o(outgoing[t]),.release_i(returned),.release_o(freed[t]),
      .taps_o(taps_o[t]),.level_o(level_o[t]),.fault_o(fault_o[t]),.idle_o(quiet[t]));
  end
endmodule
