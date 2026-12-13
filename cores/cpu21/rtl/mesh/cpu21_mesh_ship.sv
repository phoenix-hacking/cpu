`timescale 1ns/1ps
module cpu21_mesh_ship(
  input logic clk_i,rst_ni,
  input logic domain_i,input logic [3:0] signature_i,
  input logic train_i,input cpu21_mesh_pkg::meta_t origin_i,
  output logic [1:0] insertion_o,output logic [15:0][1:0] table_o
);
  // Two independent eight-counter tables. A collision is intentional
  // within a domain. The outgoing line earns one update at replacement.
  wire [3:0] lookup={domain_i,signature_i[2:0]};
  wire [3:0] retire={origin_i.domain,origin_i.signature[2:0]};
  assign insertion_o=table_o[lookup]==0 ? 3 : 2;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) table_o<={16{2'd1}};
    else if(train_i) begin
      if(origin_i.reused && table_o[retire]!=3) table_o[retire]<=table_o[retire]+1'b1;
      if(!origin_i.reused && table_o[retire]!=0) table_o[retire]<=table_o[retire]-1'b1;
    end
  end
endmodule
