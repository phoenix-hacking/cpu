`timescale 1ns/1ps
// Credits are consumed at launch into an elastic register. Credit returns
// have an independent pipeline with enough storage for the whole VC.
module cpu21_mesh_link #(parameter int D=cpu21_mesh_net_pkg::DEPTH)(
  input logic clk_i,rst_ni,advance_i,input cpu21_mesh_net_pkg::mask_t release_i,refund_i,
  input cpu21_mesh_net_pkg::lane_t launch_i,output cpu21_mesh_net_pkg::lane_t incoming_o,
  output cpu21_mesh_net_pkg::mask_t space_o,output cpu21_mesh_net_pkg::counts_t credits_o,returning_o,
  output cpu21_mesh_net_pkg::mask_t refund_o,output logic occupied_o
);
  import cpu21_mesh_net_pkg::*;
  lane_t pipe_q;
  assign incoming_o='{pipe_q.valid && advance_i,pipe_q.item};
  assign occupied_o=pipe_q.valid || (|returning_o);
  always_ff @(posedge clk_i) begin
    if(!rst_ni) pipe_q<='0;
    else if(!pipe_q.valid || advance_i) pipe_q<=launch_i;
  end
  for(genvar c=0;c<V;c++) begin: balances
    wire send=launch_i.valid && launch_i.item.vc==2'(c);
    assign space_o[c]=(!pipe_q.valid || advance_i) && credits_o[c]!=0;
    assign refund_o[c]=refund_i[c] && returning_o[c]!=0;
    always_ff @(posedge clk_i) begin
      if(!rst_ni) begin credits_o[c]<=3'(D);returning_o[c]<=0;end
      else begin
        credits_o[c]<=credits_o[c]+3'(refund_o[c])-3'(send);
        returning_o[c]<=returning_o[c]+3'(release_i[c])-3'(refund_o[c]);
      end
    end
  end
endmodule
