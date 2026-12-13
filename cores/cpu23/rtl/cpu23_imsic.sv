`timescale 1ns/1ps
// One RV64 interrupt file. Zero is reserved. xTOPEI is independent of
// delivery, and a concurrent MSI wins over clearing the same identity.
module cpu23_imsic(
  input logic clk,rst_n,clear,
  input logic [7:0] select_i,input logic write_i,input logic [63:0] value_i,
  input logic claim_i,input logic [63:0] posts,
  output logic [63:0] value_o,output logic [31:0] topei,output logic irq
);
  logic [63:0] pending,enabled,next_pending;
  logic [5:0] threshold,top_id;
  logic delivery;
  always_comb begin
    top_id=0;
    for(int i=63;i>=1;i--) if(pending[i] && enabled[i] &&
        (threshold==0 || 6'(i)<threshold)) top_id=6'(i);
    topei={10'd0,top_id,10'd0,top_id};irq=delivery && top_id!=0;
    case(select_i)
      'h70:value_o=64'(delivery);
      'h72:value_o=64'(threshold);
      'h80:value_o=pending;
      'hc0:value_o=enabled;
      default:value_o=0;
    endcase
  end
  always_comb begin
    next_pending=(write_i && select_i=='h80) ? value_i : pending;
    if(claim_i) next_pending[top_id]=0;
    next_pending=(next_pending | posts) & ~64'd1;
  end
  always_ff @(posedge clk) begin
    if(!rst_n || clear) begin pending<=0;enabled<=0;threshold<=0;delivery<=0;end
    else begin
      pending<=next_pending;
      if(write_i) case(select_i)
        'h70:delivery<=value_i[0];
        'h72:threshold<=value_i[5:0];
        'hc0:enabled<=value_i&~64'd1;
        default:;
      endcase
    end
  end
endmodule
