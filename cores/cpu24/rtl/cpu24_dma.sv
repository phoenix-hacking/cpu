`timescale 1ns/1ps
// Single outstanding translation lease. Reprogramming serializes behind a
// presented request, its memory response, and consumption by the engine.
module cpu24_dma import cpu24_pkg::*; (
  input logic clk,rst_n,map_valid_i,input mapping_t map_i,
  output logic map_ready_o,output logic [15:0] generation_o,
  input logic start_i,write_i,input logic [31:0] va_i,data_i,
  input logic [1:0] ctx_i,input logic [15:0] gen_i,
  output logic accept_o,done_o,output status_t status_o,output logic [7:0] byte_o,
  output logic valid_o,write_o,output logic [31:0] addr_o,data_o,
  input logic ready_i,response_i,error_i,input logic [63:0] rdata_i
);
  typedef enum logic [1:0] {FREE,SEND,WAIT_RSP,DONE} state_t;
  state_t state;
  mapping_t table_q[4],mapping;
  logic [3:0][15:0] epoch;
  logic permitted;
  assign mapping=table_q[ctx_i];
  assign generation_o=epoch[map_i.ctx];
  assign map_ready_o=rst_n && state==FREE && !(&generation_o);
  assign accept_o=rst_n && state==FREE && !(map_valid_i && map_ready_o);
  assign valid_o=state==SEND;
  assign done_o=state==DONE;
  assign permitted=gen_i!=0 && gen_i==epoch[ctx_i] && va_i[31:14]==mapping.vpn &&
    (write_i ? mapping.wr[va_i[13:12]] : mapping.rd[va_i[13:12]]);
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      state<=FREE;epoch<=0;write_o<=0;addr_o<=0;data_o<=0;status_o<=OK;byte_o<=0;
      for(int i=0;i<4;i++) table_q[i]<='0;
    end else begin
      if(map_valid_i && map_ready_o) begin
        table_q[map_i.ctx]<=map_i;
        epoch[map_i.ctx]<=generation_o+1'b1;
      end
      case(state)
        FREE: if(start_i && accept_o) begin
          write_o<=write_i;addr_o<={8'h80,mapping.ppn,va_i[13:0]};data_o<=data_i;
          state<=permitted ? SEND : DONE;
          status_o<=permitted ? OK : PROTECTION;
        end
        SEND: if(ready_i) state<=WAIT_RSP;
        WAIT_RSP: if(response_i) begin
          status_o<=error_i ? BUS_ERROR : OK;
          byte_o<=rdata_i[8*addr_o[2:0]+:8];state<=DONE;
        end
        DONE: begin state<=FREE;data_o<=0;byte_o<=0;end
        default: state<=FREE;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n)
    valid_o && !ready_i |=> valid_o && $stable({write_o,addr_o,data_o}));
  assert property(@(posedge clk) disable iff(!rst_n) response_i |-> state==WAIT_RSP);
`endif
endmodule
