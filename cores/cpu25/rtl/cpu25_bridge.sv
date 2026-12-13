`timescale 1ns/1ps
// Each source has a reserved sink. Backpressure on an architectural
// response never prevents a probe, writeback or controller return.
module cpu25_bridge #(
  parameter int N=4, W=32, WIDTH=256, LATENCY=2, DEPTH=4,
  localparam int P=$clog2(N)
)(
  input logic clk,rst_n,input cpu25_pkg::control_t control_i,
  input logic [N-1:0] valid_i,output logic [N-1:0] ready_o,
  input logic [W-1:0] data_i[N],
  output logic valid_o,input logic ready_i,
  output logic [P-1:0] index_o, output logic [W-1:0] data_o,
  output cpu25_pkg::health_t health_o
);
  logic [P-1:0] turn,pick;
  logic ready;
  always_comb begin
    pick=0;
    for(int i=N-1;i>=0;i--) begin
      int k;
      k=(int'(turn)+i)%N;
      if(valid_i[k]) pick=P'(k);
    end
    ready_o='0;
    ready_o[pick]=ready && valid_i[pick];
  end
  always_ff @(posedge clk) begin
    if(!rst_n) turn<=0;
    else if(|ready_o) turn<=pick==P'(N-1) ? '0 : pick+1'b1;
  end
  cpu25_d2d_link #(.W(P+W),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) link(
    .clk,.rst_n,.control_i,.valid_i(|valid_i),.ready_o(ready),.data_i({pick,data_i[pick]}),
    .valid_o,.ready_i,.data_o({index_o,data_o}),.health_o);
endmodule
