`timescale 1ns/1ps
module cpu24_queue import cpu24_pkg::*; (
  input logic clk,rst_n,push_i,pop_i,input command_t command_i,
  output command_t head_o,output logic full_o,empty_o
);
  command_t slots[2];
  logic head,tail;
  logic [1:0] used;
  assign head_o=slots[head];
  assign full_o=used==2;
  assign empty_o=used==0;
  always_ff @(posedge clk) begin
    if(!rst_n) begin head<=0;tail<=0;used<=0;slots[0]<='0;slots[1]<='0;end
    else begin
      if(push_i) begin slots[tail]<=command_i;tail<=~tail;end
      if(pop_i) begin slots[head]<='0;head<=~head;end
      case({push_i,pop_i})
        2'b01: used<=used-1'b1;
        2'b10: used<=used+1'b1;
        default: ;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n)
    !(push_i && full_o) && !(pop_i && empty_o) && used<=2);
`endif
endmodule
