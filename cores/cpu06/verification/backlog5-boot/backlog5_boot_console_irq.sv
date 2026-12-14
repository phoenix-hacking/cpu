`timescale 1ns/1ps
// Chain after the timer router to keep ROM/RAM and other requests on the bypass.
module backlog5_boot_console_irq (
  input logic clk_i,rst_ni,
  input logic req_valid_i,output logic req_ready_o,input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,input logic rsp_ready_i,output cpu05_pkg::mem_rsp_t rsp_o,
  output logic other_req_valid_o,input logic other_req_ready_i,output cpu05_pkg::mem_req_t other_req_o,
  input logic other_rsp_valid_i,output logic other_rsp_ready_o,input cpu05_pkg::mem_rsp_t other_rsp_i,
  input logic rx_valid_i,output logic rx_ready_o,input logic [7:0] rx_data_i,
  output logic tx_valid_o,input logic tx_ready_i,output logic [7:0] tx_data_o,
  input logic external_irq_i,output logic [1:0] meip_o,seip_o
);
  import cpu05_pkg::*;
  typedef enum logic [1:0] {IDLE,UART,PLIC,MEMORY} target_t;
  target_t current_q,target;
  logic uart_irq,external_meta_q,external_sync_q;
  logic uart_req_ready,uart_rsp_valid,plic_req_ready,plic_rsp_valid;
  logic [31:1] sources;
  mem_rsp_t uart_rsp,plic_rsp;
  assign other_req_o=req_i;
  assign other_req_valid_o=current_q==IDLE&&req_valid_i&&target==MEMORY;
  assign other_rsp_ready_o=current_q==MEMORY&&rsp_ready_i;
  always_comb begin
    sources='0;sources[10]=uart_irq;sources[1]=external_sync_q;
    if(req_i.addr>=64'h1000_0000&&req_i.addr<64'h1000_0100)target=UART;
    else if(req_i.addr>=64'h0c00_0000&&req_i.addr<64'h1000_0000)target=PLIC;
    else target=MEMORY;
    req_ready_o=current_q==IDLE&&((target==UART)?uart_req_ready:
                ((target==PLIC)?plic_req_ready:other_req_ready_i));
    rsp_o='0;rsp_valid_o=0;
    case(current_q)
      UART:begin rsp_o=uart_rsp;rsp_valid_o=uart_rsp_valid;end
      PLIC:begin rsp_o=plic_rsp;rsp_valid_o=plic_rsp_valid;end
      MEMORY:begin rsp_o=other_rsp_i;rsp_valid_o=other_rsp_valid_i;end
      default:;
    endcase
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni)begin current_q<=IDLE;external_meta_q<=0;external_sync_q<=0;end
    else begin
      external_meta_q<=external_irq_i;external_sync_q<=external_meta_q;
      if(req_valid_i&&req_ready_o)current_q<=target;
      else if(rsp_valid_o&&rsp_ready_i)current_q<=IDLE;
    end
  end
  backlog5_boot_uart uart(
    .clk_i,.rst_ni,.req_i,.req_valid_i(current_q==IDLE&&req_valid_i&&target==UART),
    .req_ready_o(uart_req_ready),.rsp_o(uart_rsp),.rsp_valid_o(uart_rsp_valid),
    .rsp_ready_i(current_q==UART&&rsp_ready_i),.rx_valid_i,.rx_ready_o,.rx_data_i,
    .tx_valid_o,.tx_ready_i,.tx_data_o,.irq_o(uart_irq));
  backlog5_boot_plic plic(
    .clk_i,.rst_ni,.source_i(sources),.req_i,.req_valid_i(current_q==IDLE&&req_valid_i&&target==PLIC),
    .req_ready_o(plic_req_ready),.rsp_o(plic_rsp),.rsp_valid_o(plic_rsp_valid),
    .rsp_ready_i(current_q==PLIC&&rsp_ready_i),.meip_o,.seip_o);
endmodule
