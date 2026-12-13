module ecc_proof(input [63:0] data,input [6:0] a,b,input [71:0] arbitrary_error,
                 input [63:0] other,output [5:0] proved);
  /* CODE */
  wire [71:0] one = 72'b1 << a;
  wire [71:0] two = one | (72'b1 << b);
  wire [71:0] good = encode(data);
  result_t clean,first,second;
  always @* begin
    clean=decode(good);
    first=decode(good ^ one);
    second=decode(good ^ two);
  end
  assign proved[0]=!clean.ce && !clean.ue && clean.data==data;
  assign proved[1]=a>=72 || (first.ce && !first.ue && first.data==data);
  assign proved[2]=a>=72 || b>=72 || a==b || (!second.ce && second.ue && second.data==0);
  assign proved[3]=(^(good ^ arbitrary_error))==(^arbitrary_error);
  assign proved[4]=encode(data ^ other)==(good ^ encode(other));
  assign proved[5]=checks(data)==parallel_checks(data);
endmodule
