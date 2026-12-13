`timescale 1ns/1ps
// Always-on. Advance the epoch once per reset assertion. An exhausted
// epoch must enter containment before any identity can be reused.
module cpu25_sideband_mgr (
  input logic clk,rst_n,reset_tx,reset_rx,lost_state,exhausted,
  output logic up,poison,output logic [7:0] epoch,output logic [31:0] retrains
);
  logic held;
  logic [9:0] down_cycles;
  logic [2:0] train;
  wire warm=reset_tx || reset_rx;
  assign up=rst_n && !poison && !warm && !lost_state && train==0;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      epoch<=0;down_cycles<=0;held<=0;train<=4;poison<=0;retrains<=0;
    end else begin
      held<=warm;
      if(up) down_cycles<=0;else if(!poison) down_cycles<=down_cycles+1'b1;
      if(lost_state || exhausted || (&down_cycles)) poison<=1;
      if(warm) begin
        train<=4;
        if(!held && !poison) begin
          if(&epoch) poison<=1;
          else begin epoch<=epoch+1'b1;retrains<=retrains+1;end
        end
      end else if(train!=0) train<=train-1'b1;
    end
  end
endmodule
