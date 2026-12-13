`timescale 1ns/1ps
// A decoded DC/PC pair is cached as one unit. The only fill path follows
// successful descriptor validation. A directory invalidate covers both.
module cpu23_context_cache(
  input logic clk,rst_n,flush,fill,
  input cpu23_pkg::dma_t req,input logic [63:0] g,s,input logic dtf,
  input logic [19:0] pscid,
  output logic hit,output logic [63:0] cached_g,cached_s,output logic cached_dtf,
  output logic [19:0] cached_pscid
);
  logic valid;
  logic [44:0] tag;
  assign hit=valid && tag=={req.did,req.pv,req.pid} && !flush;
  always_ff @(posedge clk) begin
    if(!rst_n || flush) valid<=0;
    else if(fill) begin
      valid<=1;tag<={req.did,req.pv,req.pid};
      cached_g<=g;cached_s<=s;cached_dtf<=dtf;cached_pscid<=pscid;
    end
  end
endmodule
