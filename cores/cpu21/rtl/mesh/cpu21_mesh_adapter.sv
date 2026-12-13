`timescale 1ns/1ps
// One independent message slot in each direction per virtual channel.
// Bad endpoint offers are consumed into a separate held error response.
module cpu21_mesh_adapter(
  input logic clk_i,rst_ni,input logic [4:0] node_i,input logic [1:0] vc_i,
  input logic valid_i,output logic ready_o,input cpu21_mesh_net_pkg::msg_t message_i,
  output logic reject_o,input logic reject_ready_i,output cpu21_mesh_net_pkg::header_t rejected_o,
  output cpu21_mesh_net_pkg::lane_t tx_o,input logic tx_ready_i,
  input cpu21_mesh_net_pkg::lane_t rx_i,output logic rx_ready_o,
  output logic valid_o,input logic ready_i,output cpu21_mesh_net_pkg::msg_t message_o,
  output logic fault_o,occupied_o
);
  import cpu21_mesh_net_pkg::*;
  msg_t sending;
  logic busy,drop;
  logic [1:0] cursor,expected;
  flit_t fragment;
  assign fragment=rx_i.item;
  assign ready_o=rst_ni && !busy && !reject_o;
  assign tx_o.valid=busy;
  assign tx_o.item='{sending.hdr,vc_i,cursor,cursor==0,({1'b0,cursor}+1==sending.hdr.words),
                     sending.data[cursor]};
  assign rx_ready_o=!valid_o;
  assign occupied_o=busy || reject_o || valid_o || expected!=0 || drop;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      busy<=0;cursor<=0;sending<='0;reject_o<=0;rejected_o<='0;
      valid_o<=0;message_o<='0;fault_o<=0;expected<=0;drop<=0;
    end else begin
      if(reject_o && reject_ready_i) reject_o<=0;
      if(valid_i && ready_o) begin
        if(legal(message_i,node_i,vc_i)) begin sending<=message_i;busy<=1;cursor<=0;end
        else begin rejected_o<=message_i.hdr;reject_o<=1;end
      end
      if(busy && tx_ready_i) begin
        if(tx_o.item.last) busy<=0;
        else cursor<=cursor+1;
      end
      if(valid_o && ready_i) begin valid_o<=0;message_o<='0;end
      if(rx_i.valid && rx_ready_o) begin
        if(drop) drop<=!fragment.last;
        else if(fragment.vc!=vc_i || fragment.hdr.dst!={1'b0,node_i} ||
                fragment.hdr.kind[3] || channel(fragment.hdr.kind)!=vc_i ||
                fragment.hdr.words==0 || fragment.hdr.words>4 ||
                fragment.first!=(expected==0) || fragment.idx!=expected ||
                (expected!=0 && fragment.hdr!=message_o.hdr) ||
                fragment.last!=({1'b0,expected}+1==fragment.hdr.words)) begin
          fault_o<=1;drop<=!fragment.last;expected<=0;message_o<='0;
        end else begin
          message_o.hdr<=fragment.hdr;message_o.data[expected]<=fragment.data;
          expected<=expected+1;
          if(fragment.last) begin expected<=0;valid_o<=1;end
        end
      end
    end
  end
endmodule
