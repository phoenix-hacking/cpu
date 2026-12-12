`timescale 1ns/1ps
// One-hart application platform: cached RAM, CLINT-style software/timer
// registers, a small 8250-compatible byte console, and a two-context PLIC.
// Serial pins are ready/valid bytes; baud generation is outside this platform.
module cpu05_soc #(
  parameter logic[63:0] RESET_PC=64'h80000000,
  parameter int L2_LINES=64
)(
  input logic clk_i,rst_ni,
  input logic external_irq_i,
  input logic rx_valid_i,input logic[7:0] rx_data_i,output logic rx_ready_o,
  output logic tx_valid_o,output logic[7:0] tx_data_o,input logic tx_ready_i,
  output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
  input logic flush_i,output logic flush_done_o,flush_error_o,
  output cpu05_pkg::retire_t retire_o,output cpu05_pkg::csr_state_t csr_state_o,
  output logic halted_o,output logic[63:0] time_o,
  output logic[11:0] irq_o,
  output logic[63:0] cache_hits_o,cache_misses_o,writebacks_o
);
  import cpu05_pkg::*;
  logic cv,cr,rv,rr,clear_reservation;
  mem_req_t cq,lq;
  mem_rsp_t cp,lp;
  logic lv,lr,prv,prr;
  cpu05_core #(.RESET_PC(RESET_PC)) core(.clk_i,.rst_ni,.irq_i(irq_o),.time_i(time_o),
    .req_valid_o(cv),.req_ready_i(cr),.req_o(cq),.rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(cp),
    .reservation_clear_o(clear_reservation),.retire_o,.csr_state_o,.halted_o);
  cpu05_l2 #(.LINES(L2_LINES)) l2(.clk_i,.rst_ni,.req_valid_i(cv),.req_ready_o(cr),.req_i(cq),
    .rsp_valid_o(rv),.rsp_ready_i(rr),.rsp_o(cp),.reservation_clear_i(clear_reservation),
    .flush_i,.flush_done_o,.flush_error_o,.mem_req_valid_o(lv),.mem_req_ready_i(lr),.mem_req_o(lq),
    .mem_rsp_valid_i(prv),.mem_rsp_ready_o(prr),.mem_rsp_i(lp),
    .hit_count_o(cache_hits_o),.miss_count_o(cache_misses_o),.writeback_count_o(writebacks_o));
  typedef enum logic[1:0] {IDLE,DEVICE_RESPONSE,RAM_RESPONSE} route_t;
  route_t route;
  mem_rsp_t device_response;
  logic uart_access,clint_access,plic_access,device_access,device_ready,request_accept;
  logic[63:0] mtime,mtimecmp;
  logic msip,ext_meta,ext_sync;
  logic tx_full,rx_full;
  logic[7:0] tx_byte,rx_byte,ier,lcr,mcr,scratch,dll,dlm;
  logic[31:0] source_priority[32],pending,enabled_m,enabled_s,in_service;
  logic[31:0] threshold_m,threshold_s,claim_m,claim_s,source_levels;
  logic[63:0] read_value,write_value;
  logic access_error;
  logic[31:0] device_word;
  logic[63:0] aligned_addr;
  assign tx_valid_o=tx_full;assign tx_data_o=tx_byte;assign rx_ready_o=!rx_full;
  assign time_o=mtime;
  always_comb begin
    uart_access=lq.addr>=64'h10000000&&lq.addr<64'h10000100;
    clint_access=lq.addr>=64'h02000000&&lq.addr<64'h02010000;
    plic_access=lq.addr>=64'h0c000000&&lq.addr<64'h10000000;
    device_access=uart_access||clint_access||plic_access;
    device_ready=1;
    if(uart_access&&lq.kind==MEM_WRITE&&lq.addr[7:0]==0&&!lcr[7]&&tx_full&&!tx_ready_i)
      device_ready=0;
    lr=(route==IDLE)&&(device_access?device_ready:mem_req_ready_i);
    mem_req_valid_o=(route==IDLE)&&lv&&!device_access;
    mem_req_o=lq;
    mem_rsp_ready_o=(route==RAM_RESPONSE)&&prr;
    prv=(route==DEVICE_RESPONSE)||(route==RAM_RESPONSE&&mem_rsp_valid_i);
    lp=(route==DEVICE_RESPONSE)?device_response:mem_rsp_i;
    request_accept=lv&&lr;
    source_levels=0; source_levels[1]=ext_sync;
    source_levels[10]=(ier[0]&&rx_full)||(ier[1]&&!tx_full);
    claim_m=0;claim_s=0;
    for(int n=1;n<32;n++)begin
      if(pending[n]&&!in_service[n]&&enabled_m[n]&&source_priority[n]>threshold_m&&
        (claim_m==0||source_priority[n]>source_priority[claim_m[4:0]]))claim_m=32'(n);
      if(pending[n]&&!in_service[n]&&enabled_s[n]&&source_priority[n]>threshold_s&&
        (claim_s==0||source_priority[n]>source_priority[claim_s[4:0]]))claim_s=32'(n);
    end
    irq_o=0;irq_o[3]=msip;irq_o[7]=(mtime>=mtimecmp);irq_o[11]=(claim_m!=0);irq_o[9]=(claim_s!=0);
    read_value=0;write_value=lq.wdata;access_error=0;device_word=0;
    aligned_addr={lq.addr[63:3],3'b0};
    if(lq.kind!=MEM_READ&&lq.kind!=MEM_WRITE)access_error=1;
    if(lq.instruction)access_error=1;
    if(uart_access)begin
      if(lq.size!=0||lq.addr[7:3]!=0)access_error=1;
      read_value[7:0]=lcr[7]?dll:(rx_full?rx_byte:8'b0);
      read_value[15:8]=lcr[7]?dlm:ier;
      read_value[23:16]=(ier[0]&&rx_full)?8'h04:((ier[1]&&!tx_full)?8'h02:8'h01);
      read_value[31:24]=lcr;read_value[39:32]=mcr;
      read_value[47:40]={1'b0,!tx_full,!tx_full,4'b0,rx_full};
      read_value[55:48]=8'hb0;read_value[63:56]=scratch;
    end else if(clint_access)begin
      case(aligned_addr)
        64'h02000000:read_value={63'b0,msip};
        64'h02004000:read_value=mtimecmp;
        64'h0200bff8:read_value=mtime;
        default:access_error=1;
      endcase
    end else if(plic_access)begin
      if(lq.size!=2)access_error=1;
      if(lq.addr<64'h0c000080)device_word=source_priority[lq.addr[6:2]];
      else case(lq.addr)
        64'h0c001000:device_word=pending;
        64'h0c002000:device_word=enabled_m;
        64'h0c002080:device_word=enabled_s;
        64'h0c200000:device_word=threshold_m;
        64'h0c200004:device_word=claim_m;
        64'h0c201000:device_word=threshold_s;
        64'h0c201004:device_word=claim_s;
        default:device_word=0;
      endcase
      read_value=lq.addr[2]?{device_word,32'b0}:{32'b0,device_word};
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      route<=IDLE;device_response<='0;mtime<=0;mtimecmp<='1;msip<=0;ext_meta<=0;ext_sync<=0;
      tx_full<=0;rx_full<=0;tx_byte<=0;rx_byte<=0;ier<=0;lcr<=0;mcr<=0;scratch<=0;dll<=0;dlm<=0;
      pending<=0;enabled_m<=0;enabled_s<=0;in_service<=0;threshold_m<=0;threshold_s<=0;
      for(int n=0;n<32;n++)source_priority[n]<=0;
    end else begin
      mtime<=mtime+1;ext_meta<=external_irq_i;ext_sync<=ext_meta;
      pending<=pending|(source_levels&~in_service);
      if(tx_full&&tx_ready_i)tx_full<=0;
      if(rx_valid_i&&rx_ready_o)begin rx_full<=1;rx_byte<=rx_data_i;end
      if(route==DEVICE_RESPONSE&&prr)route<=IDLE;
      if(route==RAM_RESPONSE&&mem_rsp_valid_i&&prr)route<=IDLE;
      if(request_accept)begin
        if(!device_access)route<=RAM_RESPONSE;
        else begin
          route<=DEVICE_RESPONSE;device_response<='0;device_response.id<=lq.id;
          device_response.error<=access_error;
          if(lq.kind==MEM_READ)device_response.rdata<=read_value;
          if(!access_error)begin
            if(uart_access)begin
              if(lq.kind==MEM_WRITE)begin
                logic[7:0] byte_value;
                byte_value=8'(write_value>>(int'(lq.addr[2:0])*8));
                if(lq.wstrb[lq.addr[2:0]])case(lq.addr[2:0])
                  0:if(lcr[7])dll<=byte_value;else begin tx_byte<=byte_value;tx_full<=1;end
                  1:if(lcr[7])dlm<=byte_value;else ier<=byte_value&8'h0f;
                  2:begin if(byte_value[1])rx_full<=0;end
                  3:lcr<=byte_value;
                  4:mcr<=byte_value;
                  7:scratch<=byte_value;
                  default:;
                endcase
              end else if(lq.addr[2:0]==0&&!lcr[7])rx_full<=0;
            end else if(clint_access&&lq.kind==MEM_WRITE)begin
              case(aligned_addr)
                64'h02000000:if(lq.wstrb[0])msip<=lq.wdata[0];
                64'h02004000:mtimecmp<=byte_merge(mtimecmp,lq.wdata,lq.wstrb);
                64'h0200bff8:mtime<=byte_merge(mtime,lq.wdata,lq.wstrb);
                default:;
              endcase
            end else if(plic_access)begin
              logic[31:0] value;
              value=lq.addr[2]?lq.wdata[63:32]:lq.wdata[31:0];
              if(lq.kind==MEM_WRITE)begin
                if(lq.addr<64'h0c000080)begin if(lq.addr[6:2]!=0)source_priority[lq.addr[6:2]]<=value&7;end
                else case(lq.addr)
                  64'h0c002000:enabled_m<=value&32'hfffffffe;
                  64'h0c002080:enabled_s<=value&32'hfffffffe;
                  64'h0c200000:threshold_m<=value&7;
                  64'h0c201000:threshold_s<=value&7;
                  64'h0c200004,64'h0c201004:if(value>0&&value<32)in_service[value[4:0]]<=0;
                  default:;
                endcase
              end else if(lq.addr==64'h0c200004&&claim_m!=0)begin
                pending[claim_m[4:0]]<=0;in_service[claim_m[4:0]]<=1;
              end else if(lq.addr==64'h0c201004&&claim_s!=0)begin
                pending[claim_s[4:0]]<=0;in_service[claim_s[4:0]]<=1;
              end
            end
          end
        end
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni) tx_valid_o&&!tx_ready_i |=> tx_valid_o&&$stable(tx_data_o));
`endif
endmodule
