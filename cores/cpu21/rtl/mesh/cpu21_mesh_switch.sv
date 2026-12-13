`timescale 1ns/1ps
// One physical output. Rotate across eligible classes every flit and
// across ports every packet. A blocked class cannot seize another VC.
module cpu21_mesh_switch(
  input logic clk_i,rst_ni,input logic [cpu21_mesh_net_pkg::V-1:0][cpu21_mesh_net_pkg::P-1:0] contenders_i,
  input cpu21_mesh_net_pkg::flit_t [cpu21_mesh_net_pkg::V-1:0][cpu21_mesh_net_pkg::P-1:0] item_i,
  input cpu21_mesh_net_pkg::mask_t space_i,output cpu21_mesh_net_pkg::lane_t send_o,
  output logic [2:0] port_o,output cpu21_mesh_net_pkg::mask_t lock_o,replace_o
);
  import cpu21_mesh_net_pkg::*;
  counts_t first,owner,choice,successor;
  mask_t qualified,waiting;
  logic [1:0] rr,chosen;
  function automatic logic [2:0] pick(logic [4:0] bits,logic [2:0] begin_at);
    logic [2:0] found;
    int k;
    found=0;
    for(int j=4;j>=0;j--) begin
      k=int'(begin_at)+j;
      if(k>=5) k=k-5;
      if(bits[k]) found=3'(k);
    end
    return found;
  endfunction
  always_comb begin
    for(int c=0;c<V;c++) begin
      logic [4:0] others;
      choice[c]=lock_o[c] ? owner[c] : pick(contenders_i[c],first[c]);
      qualified[c]=space_i[c] && contenders_i[c][choice[c]];
      others=contenders_i[c] & ~(5'b1<<choice[c]);
      waiting[c]=|others;
      successor[c]=pick(others,choice[c]==4 ? 0 : choice[c]+1);
    end
    chosen=rr;
    for(int i=3;i>=0;i--) if(qualified[rr+2'(i)]) chosen=rr+2'(i);
    port_o=choice[chosen];
    send_o.valid=rst_ni && |qualified;
    send_o.item=item_i[chosen][port_o];
    replace_o='0;
    if(send_o.valid && send_o.item.last && waiting[chosen]) replace_o[chosen]=1;
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin first<='0;lock_o<=0;owner<='0;rr<=0;end
    else if(send_o.valid) begin
      rr<=chosen+1;
      if(send_o.item.last) begin
        first[chosen]<=port_o==4 ? 0 : port_o+1;
        lock_o[chosen]<=replace_o[chosen];
        owner[chosen]<=successor[chosen];
      end else begin
        lock_o[chosen]<=1;owner[chosen]<=port_o;
      end
    end
  end
endmodule
