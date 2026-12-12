`timescale 1ns/1ps
// Each asserted grant consumes one physical read opportunity this cycle.
// A requester retains its request until the enclosing collector captures data.
// Fairness is per bank: a continuously requesting slot waits at most REQUESTS
// granted opportunities when that bank continues to have read capacity.
module cpu14_bank_arbiter #(
  parameter int REQUESTS=18,BANKS=4,READ_PORTS=1
)(
  input logic clk_i,rst_ni,
  input logic[REQUESTS-1:0] request_i,
  input int unsigned bank_i[REQUESTS],
  output logic[REQUESTS-1:0] grant_o,
  output int unsigned grants_o[BANKS]
);
  int unsigned turn_q[BANKS],turn_d[BANKS];
  always_comb begin
    grant_o='0;
    for(int bank=0;bank<BANKS;bank++)begin
      turn_d[bank]=turn_q[bank];grants_o[bank]=0;
      for(int offset=0;offset<REQUESTS;offset++)begin
        if(request_i[(int'(turn_q[bank])+offset)%REQUESTS]&&
           bank_i[(int'(turn_q[bank])+offset)%REQUESTS]==32'(bank)&&
           grants_o[bank]<32'(READ_PORTS))begin
          grant_o[(int'(turn_q[bank])+offset)%REQUESTS]=1;
          grants_o[bank]++;
          turn_d[bank]=32'((int'(turn_q[bank])+offset+1)%REQUESTS);
        end
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)for(int bank=0;bank<BANKS;bank++)turn_q[bank]<=0;
    else begin
      for(int bank=0;bank<BANKS;bank++)begin
        turn_q[bank]<=turn_d[bank];
`ifndef SYNTHESIS
        assert(grants_o[bank]<=32'(READ_PORTS))else $fatal(1,"CPU14_BANK_CAPACITY");
`endif
      end
      for(int r=0;r<REQUESTS;r++)begin
`ifndef SYNTHESIS
        assert(!grant_o[r]||request_i[r])else $fatal(1,"CPU14_BANK_SPURIOUS_GRANT");
        assert(!request_i[r]||bank_i[r]<32'(BANKS))else $fatal(1,"CPU14_BANK_RANGE");
`endif
      end
    end
  end
`ifndef SYNTHESIS
  initial assert(REQUESTS>0&&BANKS>0&&BANKS<=256&&READ_PORTS>0&&READ_PORTS<=REQUESTS)
    else $fatal(1,"CPU14_BANK_CONFIGURATION");
`endif
endmodule
