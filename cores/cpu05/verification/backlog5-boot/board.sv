`timescale 1ns/1ps
module backlog5_boot_board(
 input logic clk_i,rst_ni,
 output logic tx_valid_o,output logic[7:0] tx_data_o,
 output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
 input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
 output cpu05_pkg::retire_t retired[2][2],output cpu05_pkg::csr_state_t csr[2]
);

 cpu05_soc #(.RESET_PC(64'h1000),.L2_LINES(256)) core(
 .clk_i,.rst_ni,.external_irq_i(1'b0),.rx_valid_i(1'b0),.rx_data_i(8'b0),
 .tx_valid_o,.tx_data_o,.tx_ready_i(1'b1),
 .mem_req_valid_o,.mem_req_ready_i,.mem_req_o,.mem_rsp_valid_i,.mem_rsp_ready_o,.mem_rsp_i,
 .flush_i(1'b0),.retire_o(retired[0][0]),.csr_state_o(csr[0]));
 assign retired[0][1]='0;assign retired[1][0]='0;assign retired[1][1]='0;assign csr[1]='0;
endmodule
