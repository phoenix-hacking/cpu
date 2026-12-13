`timescale 1ns/1ps
// One outbound skid register. Each request reserves its return storage
// before it can reach the port. A delayed demand cannot block younger
// exploration returns from the same hart. Only a full identity can deposit.
module cpu17_memory #(parameter int DEPTH=1)(
  input logic clk_i,rst_ni,input logic [31:0] epoch_i,
  input logic [1:0] valid_i,output logic [1:0] grant_o,
  input cpu05_pkg::mem_req_t req_i[2],
  output logic [1:0] returned_o,input logic [1:0] take_i,
  output cpu05_pkg::mem_rsp_t rsp_o[2],
  output logic valid_o,input logic ready_i,output cpu17_pkg::request_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu17_pkg::response_t rsp_i,
  output logic stale_o,output logic [1:0] occupied_o,output logic exhausted_o,
  output logic [3:0] depth_o[2]
);
  import cpu17_pkg::*;
  logic [63:0] ticket_q;
  logic [1:0] match,space;
  wire send=valid_o && ready_i;
  assign exhausted_o=&ticket_q;
  cpu17_rr bus(.clk_i,.rst_ni,.available_i((!valid_o || ready_i) && !exhausted_o),
    .eligible_i(valid_i & space),.grant_o);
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
    memory_id_t owner[DEPTH];
    cpu05_pkg::mem_rsp_t data_q[DEPTH];
    logic [DEPTH-1:0] busy,sent,full,launch,hit;
    int vacant,chosen,held_q,first_q;
    always_comb begin
      vacant=-1;
      chosen=held_q;
      depth_o[h]=0;
      for(int j=0;j<DEPTH;j++) begin
        int i;
        i=(first_q+j)%DEPTH;
        if(!busy[j] && vacant<0) vacant=j;
        if(full[i] && chosen<0) chosen=i;
        depth_o[h]+=4'(busy[j]);
        launch[j]=send && busy[j] && owner[j]==req_o.owner;
        hit[j]=busy[j] && !full[j] && (sent[j] || launch[j]) &&
          rsp_i.owner==owner[j] && rsp_i.payload.id==owner[j].local_id;
      end
      match[h]=|hit;
      occupied_o[h]=|busy;
      space[h]=vacant>=0;
      returned_o[h]=chosen>=0;
      rsp_o[h]=chosen>=0 ? data_q[chosen] : '0;
    end
    always_ff @(posedge clk_i) begin
      if (!rst_ni) begin
        busy<='0;
        sent<='0;
        full<='0;
        held_q<=-1;
        first_q<=0;
        for(int j=0;j<DEPTH;j++) begin owner[j]<='0;data_q[j]<='0;end
      end else begin
        if (grant_o[h]) begin
          busy[vacant]<=1;
          owner[vacant]<='{bit'(h),epoch_i,ticket_q,req_i[h].id};
        end
        for(int j=0;j<DEPTH;j++) begin
          if(launch[j]) sent[j]<=1;
          if(hit[j] && rsp_valid_i) begin full[j]<=1;data_q[j]<=rsp_i.payload;end
        end
        if(returned_o[h]) begin
          if(take_i[h]) begin
            busy[chosen]<=0;
            sent[chosen]<=0;
            full[chosen]<=0;
            held_q<=-1;
            first_q<=(chosen+1)%DEPTH;
          end else held_q<=chosen;
        end
      end
    end
`ifndef SYNTHESIS
    always @(posedge clk_i) if(rst_ni) begin
      assert($onehot0(hit) && !(|(full & ~sent)) && !(|(sent & ~busy)))
        else $fatal(1,"CPU17_MEMORY_CREDIT");
      if(send && req_o.owner.hart==bit'(h))
        assert($onehot(launch) && !(|(launch & sent))) else $fatal(1,"CPU17_LAUNCH");
      if(grant_o[h]) for(int j=0;j<DEPTH;j++)
        assert(!busy[j] || owner[j].local_id!=req_i[h].id) else $fatal(1,"CPU17_LOCAL_REUSE");
    end
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      returned_o[h] && !take_i[h] |=> returned_o[h] && $stable(rsp_o[h]));
`endif
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    valid_o && !ready_i |=> valid_o && $stable(req_o));
`endif
endmodule
