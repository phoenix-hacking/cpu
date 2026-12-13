`timescale 1ns/1ps
// An inclusive slot owns the local permission vector and the one modified
// version, if any. Clean readers share the home copy. A probe has its own
// return latch and owes one snoop per private agent before acknowledging.
module cpu25_local_dir #(parameter int W=16)(
  input logic clk,rst_n,input logic [3:0] slot_i,
  input logic request_i,invalidate_i,step_i,return_i,
  input logic install_i,exclusive_i,input logic [W-1:0] bit_i,
  input cpu22_pkg::line_t line_i,
  output logic [W-1:0] holders_o,snoop_o,
  output logic available_o,ack_o,dirty_o,output cpu22_pkg::line_t data_o
);
  logic [W-1:0] sharers[16],debt,one;
  logic [15:0] modified;
  cpu22_pkg::line_t owner[16];
  logic active,drop;
  assign holders_o=sharers[slot_i];
  assign one=debt & (~debt+1'b1);
  assign snoop_o=active && step_i && drop ? one : '0;
  assign available_o=active && debt=='0;
  assign ack_o=active && debt=='0 && return_i;
  assign dirty_o=modified[slot_i];
  assign data_o=owner[slot_i];
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      for(int i=0;i<16;i++) sharers[i]<='0;
      modified<=0;active<=0;debt<=0;drop<=0;
    end else begin
      if(request_i) begin
        active<=1;debt<=holders_o;drop<=invalidate_i;
      end
      if(active && step_i) debt<=debt & ~one;
      if(ack_o) begin
        active<=0;
        if(drop) sharers[slot_i]<=0;
        modified[slot_i]<=0;
      end
      if(install_i) begin
        sharers[slot_i]<=exclusive_i ? bit_i : holders_o | bit_i;
        modified[slot_i]<=exclusive_i;
        if(exclusive_i) owner[slot_i]<=line_i;
      end
    end
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk) if(rst_n) begin
    assert(!(request_i && active) && !(install_i && active)) else $fatal(1,"LOCAL_OVERLAP");
    assert(!dirty_o || $onehot(holders_o)) else $fatal(1,"LOCAL_OWNER");
  end
`endif
endmodule
