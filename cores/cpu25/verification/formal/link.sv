`timescale 1ns/1ps
module link_check(input logic clk,offer,take,drop,drop_ack,reset_tx,reset_rx,
                  input logic [1:0] word_in,output logic witness);
  logic started=0;
  logic ready,valid;
  logic [1:0] word_out;
  cpu25_pkg::control_t control;
  cpu25_pkg::health_t health;
  always_comb begin
    control='0;
    control.reset_tx=reset_tx;
    control.reset_rx=reset_rx;
    control.drop=drop;
    control.drop_ack=drop_ack;
  end
  cpu25_d2d_link #(.W(2),.DEPTH(2),.LATENCY(1),.WIDTH(128),.TIMEOUT(4),.RETRIES(2)) dut(
    .clk,.rst_n(started),.control_i(control),.valid_i(offer),.ready_o(ready),.data_i(word_in),
    .valid_o(valid),.ready_i(take),.data_o(word_out),.health_o(health));
  // Independent queue. Up to two replay entries and one accepted word
  // in the reserved endpoint register can be pending simultaneously.
  logic [5:0] model=0;
  logic [2:0] count=0;
  logic [4:0] issued=0,retired=0;
  logic failed=0;
  wire put=ready && offer;
  wire get=valid && take;
  assign witness=health.duplicate>0 && retired>=1 && health.empty;
  always_ff @(posedge clk) begin
    started<=1;
    if(started) begin
      assert(count<=3);
      assert(health.admitted==32'(issued));
      assert(health.delivered==32'(retired));
      assert(!health.empty || count==0);
      if(failed) assert(health.poison && !valid && !ready);
      if(valid) assert(count!=0 && model[1:0]==word_out);
      if(put) issued<=issued+1;
      if(get) retired<=retired+1;
      count<=count+3'(put)-3'(get);
      if(get) model<=model>>2;
      if(put) model[2*(count-3'(get))+:2]<=word_in;
      failed<=health.poison;
    end
  end
endmodule
