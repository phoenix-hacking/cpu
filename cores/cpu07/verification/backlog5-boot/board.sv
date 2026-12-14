`timescale 1ns/1ps
module backlog5_boot_board(
 input logic clk_i,rst_ni,
 output logic tx_valid_o,output logic[7:0] tx_data_o,
 output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
 input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
 output cpu05_pkg::retire_t retired[2][2],output cpu05_pkg::csr_state_t csr[2]
);

 import cpu05_pkg::*;
 logic[1:0][11:0] irq;
 logic[1:0] mtip,meip,seip;
 logic[63:0] ticks;
 retire_t r0[2],r1[2];
 logic cv,cr,sv,sr,iv,ir,jv,jr;
 mem_req_t cq,iq;mem_rsp_t cs,is_;
 always_comb begin
   irq='0;for(int h=0;h<2;h++)begin
     irq[h][7]=mtip[h];irq[h][9]=seip[h];irq[h][11]=meip[h];
     retired[h][0]=r0[h];retired[h][1]=r1[h];
   end
 end
 cpu07_soc #(.RESET_PC0(64'h1000),.RESET_PC1(64'h1000),.L1_LINES(16),.L2_LINES(256)) cores(
 .clk_i,.rst_ni,.irq_i(irq),.time_i(ticks),.dual_issue_enable_i(2'b11),.prediction_enable_i(2'b11),.gshare_i(2'b11),.retire0_o(r0),.retire1_o(r1),
 .quiesce_i(2'b00),.dma_req_valid_i(1'b0),.dma_req_i('0),.dma_rsp_ready_i(1'b1),
 .mem_req_valid_o(cv),.mem_req_ready_i(cr),.mem_req_o(cq),
 .mem_rsp_valid_i(sv),.mem_rsp_ready_o(sr),.mem_rsp_i(cs),.csr_state_o(csr));
 backlog5_boot_timer_route timer_route(
 .clk_i,.rst_ni,.req_valid_i(cv),.req_ready_o(cr),.req_i(cq),
 .rsp_valid_o(sv),.rsp_ready_i(sr),.rsp_o(cs),.other_req_valid_o(iv),.other_req_ready_i(ir),.other_req_o(iq),
 .other_rsp_valid_i(jv),.other_rsp_ready_o(jr),.other_rsp_i(is_),.mtip_o(mtip),.time_o(ticks));
 backlog5_boot_console_irq io_route(
 .clk_i,.rst_ni,.req_valid_i(iv),.req_ready_o(ir),.req_i(iq),.rsp_valid_o(jv),.rsp_ready_i(jr),.rsp_o(is_),
 .other_req_valid_o(mem_req_valid_o),.other_req_ready_i(mem_req_ready_i),.other_req_o(mem_req_o),
 .other_rsp_valid_i(mem_rsp_valid_i),.other_rsp_ready_o(mem_rsp_ready_o),.other_rsp_i(mem_rsp_i),
 .rx_valid_i(1'b0),.rx_data_i(8'b0),.tx_valid_o,.tx_ready_i(1'b1),.tx_data_o,
 .external_irq_i(1'b0),.meip_o(meip),.seip_o(seip));
endmodule
