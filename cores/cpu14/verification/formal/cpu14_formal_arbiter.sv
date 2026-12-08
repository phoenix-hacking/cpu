`timescale 1ns/1ps
// Requests and other requesters' banks are arbitrary every cycle. Requester
// zero's bank is fixed, so its consecutive asserted requests define the
// fairness antecedent. No arrival-rate or availability assumption is needed.
module cpu14_formal_arbiter #(parameter int PORTS=1)(
  input logic clk,
  input logic[2:0] request,bank_choice,
  output logic[3:0] formal_seen=0
);
  logic[4:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<31)cycle<=cycle+1;
  int unsigned bank[3],per_bank[2];
  logic[2:0] grant;
  logic[2:0] waited=0;
  logic[3:0] formal_cover;
  int count[2];
  always_comb begin
    bank[0]=0;bank[1]=32'(bank_choice[1]);bank[2]=32'(bank_choice[2]);
    count[0]=0;count[1]=0;
    for(int i=0;i<3;i++)if(grant[i])count[bank[i]]=count[bank[i]]+1;
    formal_cover[0]=request==3'b111;
    formal_cover[1]=request[0]&&!grant[0];
    formal_cover[2]=grant[0]&&waited!=0;
    formal_cover[3]=(PORTS==1)?count[0]==1&&count[1]==1:count[0]==2;
  end
  cpu14_bank_arbiter #(.REQUESTS(3),.BANKS(2),.READ_PORTS(PORTS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.request_i(request),.bank_i(bank),
    .grant_o(grant),.grants_o(per_bank));
  always_ff @(posedge clk)begin
    if(!rst_n)waited<=0;
    else begin
      assert((grant&~request)==0);
      for(int b=0;b<2;b++)begin
        assert(count[b]<=PORTS);assert(32'(count[b])==per_bank[b]);
      end
      assert(waited<3);
      if(request[0]&&!grant[0])waited<=waited+1;
      else waited<=0;
      formal_seen<=formal_seen|formal_cover;
      cover(formal_cover[0]);cover(formal_cover[1]);
      cover(formal_cover[2]);cover(formal_cover[3]);
    end
  end
endmodule
