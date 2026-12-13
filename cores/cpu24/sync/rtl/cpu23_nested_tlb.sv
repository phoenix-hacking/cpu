`timescale 1ns/1ps
// Cache only successes. A checked store, fetch or read confers no rights on
// another access kind. Even global VS entries remain local to a VM.
module cpu23_nested_tlb #(parameter int N=8)(
  input logic clk,rst_n,flush,fill,
  input cpu23_pkg::translation_t request,
  input logic [63:0] pa,
  output logic hit,output logic [63:0] resolved
);
  import cpu23_pkg::*;
  translation_t keys[N],key;
  logic [51:0] pages[N];
  logic [N-1:0] valid;
  logic [$clog2(N)-1:0] victim;
  always_comb begin
    key=request; key.va[11:0]=0;
    hit=0;resolved=0;
    for(int i=0;i<N;i++) if(valid[i] && keys[i]==key && !flush) begin
      hit=1;resolved={pages[i],request.va[11:0]};
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n || flush) begin valid<=0;victim<=0;end
    else if(fill) begin
      valid[victim]<=1;keys[victim]<=key;pages[victim]<=pa[63:12];
      victim<=victim==($clog2(N))'(N-1) ? 0 : victim+1'b1;
    end
  end
endmodule
