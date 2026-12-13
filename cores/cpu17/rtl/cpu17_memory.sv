`timescale 1ns/1ps
// A single held request and one end-to-end credit per hart. Tickets are
// global across harts, including when their inner transport IDs collide.
module cpu17_memory(
  input logic clk_i,rst_ni,input logic [31:0] epoch_i,
  input logic [1:0] valid_i,output logic [1:0] grant_o,
  input cpu05_pkg::mem_req_t req_i[2],
  output logic [1:0] returned_o,input logic [1:0] take_i,
  output cpu05_pkg::mem_rsp_t rsp_o[2],
  output logic valid_o,input logic ready_i,output cpu17_pkg::request_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu17_pkg::response_t rsp_i,
  output logic stale_o,output logic [1:0] occupied_o,output logic exhausted_o
);
  import cpu17_pkg::*;
  memory_id_t owner_q[2];
  logic [63:0] ticket_q;
  logic [1:0] sent_q,match;
  wire send=valid_o && ready_i;
  assign exhausted_o=&ticket_q;
  cpu17_rr bus(.clk_i,.rst_ni,.available_i((!valid_o || ready_i) && !exhausted_o),
    .eligible_i(valid_i & ~occupied_o),.grant_o);
  assign rsp_ready_o=rst_ni;
  assign stale_o=rst_ni && rsp_valid_i && !(|match);
  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      ticket_q<=0;
      valid_o<=0;
      req_o<='0;
    end else begin
      if (send) valid_o<=0;
      if (|grant_o) begin
        valid_o<=1;
        req_o.owner<='{grant_o[1],epoch_i,ticket_q,req_i[grant_o[1]].id};
        req_o.payload<=req_i[grant_o[1]];
        ticket_q<=ticket_q+1;
      end
    end
  end
  for (genvar h=0;h<2;h++) begin: credit
    wire launch=send && req_o.owner.hart==bit'(h);
    assign match[h]=occupied_o[h] && !returned_o[h] && (sent_q[h] || launch) &&
      rsp_i.owner==owner_q[h] && rsp_i.payload.id==owner_q[h].local_id;
    always_ff @(posedge clk_i) begin
      if (!rst_ni) begin
        occupied_o[h]<=0;
        sent_q[h]<=0;
        owner_q[h]<='0;
        returned_o[h]<=0;
        rsp_o[h]<='0;
      end else begin
        if (grant_o[h]) begin
          occupied_o[h]<=1;
          owner_q[h]<='{bit'(h),epoch_i,ticket_q,req_i[h].id};
        end
        if (launch) sent_q[h]<=1;
        if (match[h] && rsp_valid_i) begin
          returned_o[h]<=1;
          rsp_o[h]<=rsp_i.payload;
        end
        if (returned_o[h] && take_i[h]) begin
          returned_o[h]<=0;
          sent_q[h]<=0;
          occupied_o[h]<=0;
        end
      end
    end
`ifndef SYNTHESIS
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      launch |-> occupied_o[h] && !sent_q[h] && owner_q[h]==req_o.owner);
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      returned_o[h] && !take_i[h] |=> returned_o[h] && $stable(rsp_o[h]));
`endif
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    valid_o && !ready_i |=> valid_o && $stable(req_o));
`endif
endmodule
