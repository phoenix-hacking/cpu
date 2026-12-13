`timescale 1ns/1ps
// Four dual-clock entries. Only Gray pointers pass through synchronizer
// flops. Each word remains reserved until read credit returns to the writer.
// Both local resets are derived from one cold reset, never a warm retrain.
module cpu25_async_fifo #(parameter int W=32)(
  input logic wclk,wrst_n,wvalid, output logic wready,input logic [W-1:0] wdata,
  input logic rclk,rrst_n,output logic rvalid,input logic rready,output logic [W-1:0] rdata
);
  logic [W-1:0] ram[4];
  logic [2:0] wbin,rbin,wgray,rgray;
  (* ASYNC_REG="TRUE" *) logic [2:0] w1,w2,r1,r2;
  assign wready=wrst_n && wgray!={~r2[2:1],r2[0]};
  assign rvalid=rrst_n && w2!=rgray;
  assign rdata=ram[rbin[1:0]];
  function automatic logic [2:0] gray(logic [2:0] x);
    return (x>>1)^x;
  endfunction
  always_ff @(posedge wclk) begin
    if(!wrst_n) begin wbin<=0;wgray<=0;r1<=0;r2<=0;end
    else begin
      r1<=rgray;r2<=r1;
      if(wvalid && wready) begin
        ram[wbin[1:0]]<=wdata;
        wbin<=wbin+1'b1;wgray<=gray(wbin+1'b1);
      end
    end
  end
  always_ff @(posedge rclk) begin
    if(!rrst_n) begin rbin<=0;rgray<=0;w1<=0;w2<=0;end
    else begin
      w1<=wgray;w2<=w1;
      if(rvalid && rready) begin rbin<=rbin+1'b1;rgray<=gray(rbin+1'b1);end
    end
  end
`ifndef SYNTHESIS
  assert property (@(posedge wclk) disable iff(!wrst_n) 1'b1 |=> $onehot0(wgray^$past(wgray)));
  assert property (@(posedge rclk) disable iff(!rrst_n) 1'b1 |=> $onehot0(rgray^$past(rgray)));
  assert property (@(posedge rclk) disable iff(!rrst_n) rvalid && !rready |=> rvalid && $stable(rdata));
`endif
endmodule
