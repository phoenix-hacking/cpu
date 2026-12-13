`timescale 1ns/1ps
// One requester, no other memory master. The bridge keeps the slot
// through both halves of an atomic add and checks each return separately.
module cpu21_boot_bridge import cpu21_pkg::*; (
  input logic clk,rst_n,
  input logic valid_i, output logic ready_o, input cpu17_pkg::request_t packet_i,
  output logic valid_o, input logic ready_i, output cpu17_pkg::response_t packet_o,
  output logic [20:0] word_o,input logic [63:0] rom_i,
  output logic req_valid_o,input logic req_ready_i,output req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input rsp_t rsp_i,
  output logic fault_o
);
  import cpu05_pkg::*;
  typedef enum logic [1:0] {IDLE,SEND,WAIT_RSP,RETURN} state_t;
  state_t state;
  logic rmw,upper,dword;
  logic [63:0] operand;
  logic [23:0] serial;
  assign word_o=packet_i.payload.addr[23:3];
  assign ready_o=state==IDLE;
  assign valid_o=state==RETURN;
  assign req_valid_o=state==SEND;
  assign rsp_ready_o=state==WAIT_RSP;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      state<=IDLE; req_o<='0; packet_o<='0; serial<=0;
      fault_o<=0; rmw<=0; upper<=0; dword<=0; operand<=0;
    end else begin
      case(state)
        IDLE: if(valid_i) begin
          packet_o.owner<=packet_i.owner;
          packet_o.payload<='{rom_i,1'b0,1'b0,packet_i.owner.local_id};
          state<=RETURN;
          if(packet_i.payload.addr[63:24]!=40'h80 ||
             (packet_i.payload.instruction && packet_i.payload.kind!=MEM_READ) ||
             !(packet_i.payload.kind inside {MEM_READ,MEM_WRITE,MEM_AMO}) ||
             (packet_i.payload.kind==MEM_AMO && (packet_i.payload.amo!=0 ||
               !(packet_i.payload.size inside {3'd2,3'd3})))) begin
            packet_o.payload.error<=1; fault_o<=1;
          end else if(!packet_i.payload.instruction) begin
            req_o.key<='{2'd0,6'd0,16'd0,serial[23:8],serial[7:0]};
            req_o.addr<={packet_i.payload.addr[31:3],3'd0};
            req_o.len<=8;
            req_o.write<=packet_i.payload.kind==MEM_WRITE;
            req_o.mask<={8'b0,packet_i.payload.wstrb};
            req_o.data<={64'b0,packet_i.payload.wdata};
            rmw<=packet_i.payload.kind==MEM_AMO;
            upper<=packet_i.payload.addr[2];
            dword<=packet_i.payload.size==3;
            operand<=packet_i.payload.wdata;
            state<=SEND;
          end
        end
        SEND: if(req_ready_i) begin
          if(&serial) fault_o<=1;
          serial<=serial+1'b1;
          state<=WAIT_RSP;
        end
        WAIT_RSP: if(rsp_valid_i) begin
          if(rsp_i.key!=req_o.key || rsp_i.error) begin
            packet_o.payload.error<=1; fault_o<=1; state<=RETURN;
          end else if(rmw && !req_o.write) begin
            packet_o.payload.rdata<=rsp_i.data[63:0];
            req_o.key.generation<=serial[23:8]; req_o.key.tid<=serial[7:0];
            req_o.write<=1;
            if(dword) req_o.data[63:0]<=rsp_i.data[63:0]+operand;
            else req_o.data[32*upper+:32]<=rsp_i.data[32*upper+:32]+operand[32*upper+:32];
            state<=SEND;
          end else begin
            if(!rmw) packet_o.payload.rdata<=rsp_i.data[63:0];
            state<=RETURN;
          end
        end
        RETURN: if(ready_i) state<=IDLE;
      endcase
    end
  end
endmodule
