`timescale 1ns/1ps
module cpu26_parity_wrap #(parameter int W=32)(
  input logic clk,rst_n,valid_i,write_i,
  input logic [W-1:0] data_i,xor_i,
  output logic [W-1:0] data_o,output logic bad_o
);
  logic [W-1:0] payload;
  logic parity;
  always_ff @(posedge clk) begin
    if(!rst_n) begin parity<=0;payload<=0;end
    else if(write_i) begin payload<=data_i;parity<=^data_i;end
  end
  assign bad_o=valid_i && (parity!=^(payload ^ xor_i));
  assign data_o=(valid_i && !bad_o) ? payload ^ xor_i : 0;
endmodule
