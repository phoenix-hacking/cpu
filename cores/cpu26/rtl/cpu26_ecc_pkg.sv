`timescale 1ns/1ps
// Shortened extended Hamming. Physical order is systematic. The syndrome
// labels are the non-power-of-two positions 3..71 followed by 1,2,..,64.
package cpu26_ecc_pkg;
  typedef logic [71:0] code_t;
  typedef struct packed {
    logic ue,ce;
    logic [6:0] syndrome;
    logic [63:0] data;
  } result_t;
  function automatic logic [6:0] checks(input logic [63:0] d);
    logic [6:0] bits;
    integer n;
    begin
      bits=0;
      n=0;
      for(integer k=1;k<=71;k=k+1) if((k & (k-1))!=0) begin
        if(d[n]) bits=bits ^ k[6:0];
        n=n+1;
      end
      checks=bits;
    end
  endfunction
  function automatic code_t encode(input logic [63:0] d);
    logic [6:0] p;
    begin
      p=checks(d);
      encode={^{p,d},p,d};
    end
  endfunction
  function automatic result_t decode(input code_t c);
    result_t r;
    integer n;
    begin
      r.data=c[63:0];
      r.syndrome=checks(c[63:0])^c[70:64];
      r.ce=(^c) && r.syndrome<=71;
      r.ue=((^c) && r.syndrome>71) || (!(^c) && r.syndrome!=0);
      n=0;
      for(integer k=1;k<=71;k=k+1) if((k & (k-1))!=0) begin
        if(r.ce && r.syndrome==k[6:0]) r.data[n]=~c[n];
        n=n+1;
      end
      if(r.ue) r.data=0;
      decode=r;
    end
  endfunction
  function automatic logic [143:0] protect(input logic [127:0] data);
    protect={encode(data[127:64]),encode(data[63:0])};
  endfunction
endpackage
