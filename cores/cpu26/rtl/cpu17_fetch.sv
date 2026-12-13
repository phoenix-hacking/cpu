`timescale 1ns/1ps
// On the first contested cycle prefer the less occupied context. After
// any loss, a continuous eligible requester owns the next opportunity.
module cpu17_fetch(
  input logic clk_i,rst_ni,round_robin_i,input logic [1:0] eligible_i,
  input logic [3:0] occupancy_i[2],output logic [1:0] grant_o
);
  logic [1:0] owed_q;
  logic turn_q;
  always_comb begin
    grant_o=rst_ni ? eligible_i : 0;
    if (rst_ni && &eligible_i) begin
      if (|owed_q) grant_o=owed_q;
      else if(!round_robin_i && occupancy_i[0]!=occupancy_i[1]) grant_o=occupancy_i[0]<occupancy_i[1] ? 1 : 2;
      else grant_o=turn_q ? 2 : 1;
    end
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin owed_q<=0;turn_q<=0;end
    else begin
      owed_q<=eligible_i & ~grant_o;
      if(|grant_o) turn_q<=grant_o[0];
`ifndef SYNTHESIS
      assert($onehot0(grant_o) && !(|(owed_q & eligible_i & ~grant_o)))
        else $fatal(1,"CPU17_BOUNDED_SERVICE");
`endif
    end
  end
endmodule
