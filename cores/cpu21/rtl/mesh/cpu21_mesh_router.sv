`timescale 1ns/1ps
module cpu21_mesh_router #(parameter int D=cpu21_mesh_net_pkg::DEPTH)(
  input logic clk_i,rst_ni,input logic [4:0] node_i,
  input cpu21_mesh_net_pkg::lane_t [3:0] incoming_i,input cpu21_mesh_net_pkg::lane_t [3:0] local_i,
  output cpu21_mesh_net_pkg::mask_t local_ready_o,input cpu21_mesh_net_pkg::mask_t [4:0] space_i,
  output cpu21_mesh_net_pkg::lane_t [4:0] forward_o,output logic [4:0][2:0] port_o,
  output cpu21_mesh_net_pkg::mask_t [4:0] release_o,lock_o,replace_o,
  output cpu21_mesh_net_pkg::counts_t [4:0] level_o
);
  import cpu21_mesh_net_pkg::*;
  localparam int AW=$clog2(D);
  flit_t [V-1:0][P-1:0] head;
  logic [V-1:0][P-1:0][2:0] destination;
  for(genvar p=0;p<P;p++) begin: inputs
    for(genvar c=0;c<V;c++) begin: queues
      flit_t fifo[D],data;
      logic [AW-1:0] wr,rd;
      logic put,get;
      if(p==LOCAL) begin: injection
        assign local_ready_o[c]=level_o[p][c]<3'(D);
        assign put=local_i[c].valid && local_ready_o[c];
        assign data=local_i[c].item;
      end else begin: transit
        assign put=incoming_i[p].valid && incoming_i[p].item.vc==2'(c);
        assign data=incoming_i[p].item;
      end
      assign head[c][p]=fifo[rd];
      assign destination[c][p]=route(node_i,head[c][p].hdr.dst[4:0]);
      always_comb begin
        get=0;
        for(int out=0;out<P;out++) if(forward_o[out].valid && port_o[out]==3'(p) &&
          forward_o[out].item.vc==2'(c)) get=1;
      end
      assign release_o[p][c]=get;
      always_ff @(posedge clk_i) begin
        if(!rst_ni) begin level_o[p][c]<=0;wr<=0;rd<=0;end
        else begin
          if(put) begin fifo[wr]<=data;wr<=wr+1;end
          if(get) rd<=rd+1;
          level_o[p][c]<=level_o[p][c]+3'(put)-3'(get);
`ifndef SYNTHESIS
          assert(!put || level_o[p][c]<3'(D)) else $fatal(1,"A20_OVERFLOW");
          assert(!get || level_o[p][c]!=0) else $fatal(1,"A20_UNDERFLOW");
`endif
        end
      end
    end
  end
  for(genvar o=0;o<P;o++) begin: outputs
    logic [V-1:0][P-1:0] contend;
    for(genvar p=0;p<P;p++) begin: ports
      for(genvar c=0;c<V;c++) begin: contenders
        assign contend[c][p]=level_o[p][c]!=0 && destination[c][p]==3'(o);
      end
    end
    cpu21_mesh_switch arb(.clk_i,.rst_ni,.contenders_i(contend),.item_i(head),
      .space_i(space_i[o]),.send_o(forward_o[o]),.port_o(port_o[o]),
      .lock_o(lock_o[o]),.replace_o(replace_o[o]));
  end
endmodule
