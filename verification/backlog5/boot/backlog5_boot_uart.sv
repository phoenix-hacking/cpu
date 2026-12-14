`timescale 1ns/1ps
// Byte-stream 8250 subset used by the boot harness; no serial line timing or FIFO.
module backlog5_boot_uart (
  input logic clk_i, rst_ni,
  input logic req_valid_i,
  output logic req_ready_o,
  input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o,
  input logic rx_valid_i,
  output logic rx_ready_o,
  input logic [7:0] rx_data_i,
  output logic tx_valid_o,
  input logic tx_ready_i,
  output logic [7:0] tx_data_o,
  output logic irq_o
);
  import cpu05_pkg::*;
  logic [7:0] rx_q, tx_q, ier_q, lcr_q, mcr_q, scratch_q, dll_q, dlm_q;
  logic rx_full_q,tx_full_q,thre_q;
  logic legal,tx_store,rx_pop,drain_tx,accept_rx,io_access;
  logic [2:0] reg_num;
  logic [7:0] write_byte,iir;
  logic [63:0] registers;
  assign reg_num=req_i.addr[2:0];
  assign tx_valid_o=tx_full_q;
  assign tx_data_o=tx_q;
  assign irq_o=(ier_q[0]&&rx_full_q)||(ier_q[1]&&thre_q);
  assign legal=req_i.addr>=64'h1000_0000&&req_i.addr<64'h1000_0008&&req_i.size==0&&!req_i.instruction&&
    (req_i.kind==MEM_READ || (req_i.kind==MEM_WRITE&&req_i.wstrb==(8'b1<<reg_num)));
  assign tx_store=legal&&req_i.kind==MEM_WRITE&&reg_num==0&&!lcr_q[7];
  assign rx_pop=legal&&req_i.kind==MEM_READ&&reg_num==0&&!lcr_q[7];
  assign req_ready_o=(!rsp_valid_o||rsp_ready_i)&&
    (!req_valid_i||!tx_store||(mcr_q[4]?!rx_full_q:(!tx_full_q||tx_ready_i)));
  assign io_access=req_valid_i&&req_ready_o&&legal;
  assign rx_ready_o=!mcr_q[4]&&(!rx_full_q||(io_access&&rx_pop));
  assign drain_tx=tx_full_q&&tx_ready_i;
  assign accept_rx=rx_valid_i&&rx_ready_o;
  assign write_byte=req_i.wdata[8*int'(reg_num)+:8];
  assign iir=(ier_q[0]&&rx_full_q)?8'h04:((ier_q[1]&&thre_q)?8'h02:8'h01);
  assign registers={scratch_q,8'hb0,{1'b0,!tx_full_q,!tx_full_q,4'b0,rx_full_q},mcr_q,lcr_q,iir,
    lcr_q[7]?dlm_q:ier_q,lcr_q[7]?dll_q:(rx_full_q?rx_q:8'b0)};
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      rx_q<=0;tx_q<=0;ier_q<=0;lcr_q<=0;mcr_q<=0;scratch_q<=0;dll_q<=0;dlm_q<=0;
      rx_full_q<=0;tx_full_q<=0;thre_q<=0;rsp_valid_o<=0;rsp_o<='0;
    end else begin
      if(drain_tx)begin tx_full_q<=0;thre_q<=1;end
      if(rsp_valid_o&&rsp_ready_i)rsp_valid_o<=0;
      if(req_valid_i&&req_ready_o)begin
        rsp_valid_o<=1;
        rsp_o<='{id:req_i.id,error:!legal,sc_success:0,rdata:(legal&&req_i.kind==MEM_READ)?registers:64'b0};
      end
      if(io_access&&req_i.kind==MEM_READ)begin
        if(rx_pop)rx_full_q<=0;
        if(reg_num==2&&iir==8'h02)thre_q<=0;
      end
      if(io_access&&req_i.kind==MEM_WRITE)case(reg_num)
        0:if(lcr_q[7])dll_q<=write_byte;
          else if(mcr_q[4])begin rx_q<=write_byte;rx_full_q<=1;thre_q<=1;end
          else begin tx_q<=write_byte;tx_full_q<=1;thre_q<=0;end
        1:if(lcr_q[7])dlm_q<=write_byte;
          else begin
            ier_q<=write_byte&8'h0f;
            if(write_byte[1]&&!ier_q[1]&&(!tx_full_q||drain_tx))thre_q<=1;
          end
        // The subset reports no FIFO. Reset bits clear the byte holding registers.
        2:begin if(write_byte[1])rx_full_q<=0;if(write_byte[2])begin tx_full_q<=0;thre_q<=1;end end
        3:lcr_q<=write_byte;
        4:mcr_q<=write_byte;
        7:scratch_q<=write_byte;
        default:;
      endcase
      if(accept_rx)begin rx_q<=rx_data_i;rx_full_q<=1;end
    end
  end
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    tx_valid_o&&!tx_ready_i && !(io_access&&req_i.kind==MEM_WRITE&&reg_num==2&&write_byte[2])
    |=> tx_valid_o&&$stable(tx_data_o));
endmodule
