`timescale 1ns/1ps
// A grant is an acceptance, never a speculative selection. A requester
// remains eligible only while it has credit for its eventual response.
module cpu17_rr #(parameter bit FIRST=0)(
  input logic clk_i,rst_ni,available_i,
  input logic [1:0] eligible_i,output logic [1:0] grant_o
);
  logic turn_q;
  always_comb begin
    grant_o='0;
    if (rst_ni && available_i && |eligible_i) begin
      if (eligible_i[turn_q]) grant_o[turn_q]=1;
      else grant_o[!turn_q]=1;
    end
  end
  always_ff @(posedge clk_i)
    if (!rst_ni) turn_q<=FIRST;
    else if (|grant_o) turn_q<=grant_o[0];

`ifndef SYNTHESIS
  // A continuous requester can lose at most one available opportunity.
  logic [1:0] owed_q;
  always_ff @(posedge clk_i) begin
    if (!rst_ni) owed_q<=0;
    else begin
      assert($onehot0(grant_o) && !(|(grant_o & ~eligible_i)) &&
             ((|grant_o)==(available_i && |eligible_i))) else $fatal(1,"CPU17_RR_PROTOCOL");
      for (int h=0;h<2;h++) begin
        if (available_i && eligible_i[h] && owed_q[h])
          assert(grant_o[h]) else $fatal(1,"CPU17_BOUNDED_SERVICE");
        if (!eligible_i[h] || grant_o[h]) owed_q[h]<=0;
        else if (available_i) owed_q[h]<=1;
      end
    end
  end
`endif
endmodule
