`timescale 1ns/1ps
// The reference ranks all eligible entries independently by the tuple
// (priority class, circular distance). The implementation uses two passes.
module promotion_proof #(
  parameter logic [2:0] HEAD=0,parameter bit PREFER=0
)(
  input logic [3:0] limit,input logic [7:0] waiting,ready,
  output logic bad
);
  logic [7:0] active,predicted;
  cpu27_promote #(.N(8)) dut({29'b0,HEAD},{28'b0,limit},PREFER,waiting,ready,active);
  always_comb begin
    for(int i=0;i<8;i++) begin
      int rank;
      rank=0;
      for(int j=0;j<8;j++) if(waiting[j]) begin
        if(PREFER && ready[j]!=ready[i]) rank+=int'(ready[j]);
        else if(((j+8-int'(HEAD))%8)<((i+8-int'(HEAD))%8)) rank++;
      end
      predicted[i]=waiting[i] && rank<int'(limit);
    end
  end
  assign bad=active!=predicted;
endmodule
