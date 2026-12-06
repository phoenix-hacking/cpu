`timescale 1ns/1ps
// CPU4 MCU platform. RAM/ROM backing lives behind the explicit word port so a
// testbench, FPGA RAM or board memory controller can own latency and errors.
// Cold reset is joint: reset this module AND that endpoint together.
module cpu04_soc #(
  parameter logic [31:0] RESET_PC = 32'h00000000
) (
  input logic clk_i,rst_ni,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output logic [31:0] mem_req_addr_o,
  output logic mem_req_write_o,
  output logic [31:0] mem_req_wdata_o,
  output logic [3:0] mem_req_wstrb_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input logic [31:0] mem_rsp_rdata_i,
  input logic mem_rsp_error_i,
  input logic irq_software_i,irq_external_i,
  input logic uart_rx_valid_i,
  output logic uart_rx_ready_o,
  input logic [7:0] uart_rx_data_i,
  output logic uart_tx_valid_o,
  input logic uart_tx_ready_i,
  output logic [7:0] uart_tx_data_o,
  input logic [31:0] gpio_i,
  output logic [31:0] gpio_o,
  input logic debug_halt_i,debug_resume_i,debug_step_i,
  output logic halted_o,sleeping_o,
  output logic [31:0] trap_pc_o,trap_cause_o,trap_value_o,
  output logic [63:0] cycle_o,instret_o,time_o,
  output logic dma_busy_o,
  output logic [31:0] dma_bytes_o,
  output logic mmio_accept_o,
  output cpu01_pkg::cpu01_retire_t retire_o,
  output cpu03_pkg::cpu03_debug_t debug_o,
  output cpu04_pkg::csr_state_t csr_o,
  output cpu03_pkg::priv_req_t control_o,
  output cpu04_pkg::bus_observe_t bus_o
);
  import cpu04_pkg::*;
  bus_req_t requests[3], instruction_request, data_request, dma_request;
  bus_rsp_t responses[3];
  logic [2:0] request_ready,response_ready;
  bus_req_t memory_request,peripheral_request;
  bus_rsp_t memory_response,peripheral_response;
  logic peripheral_req_ready,peripheral_rsp_ready;
  logic device_msip,device_mtip,device_meip;
  logic [1:0] software_sync_q,external_sync_q;

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin software_sync_q <= 0; external_sync_q <= 0; end
    else begin
      software_sync_q <= {software_sync_q[0],irq_software_i};
      external_sync_q <= {external_sync_q[0],irq_external_i};
    end
  end
  assign requests[0] = instruction_request;
  assign requests[1] = data_request;
  assign requests[2] = dma_request;
  assign instruction_request.write = 1'b0;
  assign instruction_request.wdata = 0;
  assign instruction_request.wstrb = 0;
  assign mem_req_valid_o = memory_request.valid;
  assign mem_req_addr_o = memory_request.addr;
  assign mem_req_write_o = memory_request.write;
  assign mem_req_wdata_o = memory_request.wdata;
  assign mem_req_wstrb_o = memory_request.wstrb;
  assign memory_response.valid = mem_rsp_valid_i;
  assign memory_response.rdata = mem_rsp_rdata_i;
  assign memory_response.error = mem_rsp_error_i;

  cpu04_core #(.RESET_PC(RESET_PC)) cpu (
    .clk_i,.rst_ni,
    .imem_req_valid_o(instruction_request.valid), .imem_req_ready_i(request_ready[0]),
    .imem_req_addr_o(instruction_request.addr),
    .imem_rsp_valid_i(responses[0].valid), .imem_rsp_ready_o(response_ready[0]),
    .imem_rsp_rdata_i(responses[0].rdata), .imem_rsp_error_i(responses[0].error),
    .dmem_req_valid_o(data_request.valid), .dmem_req_ready_i(request_ready[1]),
    .dmem_req_addr_o(data_request.addr), .dmem_req_write_o(data_request.write),
    .dmem_req_wdata_o(data_request.wdata), .dmem_req_wstrb_o(data_request.wstrb),
    .dmem_rsp_valid_i(responses[1].valid), .dmem_rsp_ready_o(response_ready[1]),
    .dmem_rsp_rdata_i(responses[1].rdata), .dmem_rsp_error_i(responses[1].error),
    .irq_software_i(device_msip | software_sync_q[1]),
    .irq_timer_i(device_mtip), .irq_external_i(device_meip | external_sync_q[1]),
    .time_i(time_o), .debug_halt_i,.debug_resume_i,.debug_step_i,
    .halted_o,.sleeping_o,.trap_pc_o,.trap_cause_o,.trap_value_o,
    .cycle_o,.instret_o,.retire_o,.debug_o,.csr_o,.control_o
  );

  cpu04_fabric fabric (
    .clk_i,.rst_ni,.master_req_i(requests),.master_req_ready_o(request_ready),
    .master_rsp_o(responses),.master_rsp_ready_i(response_ready),
    .mem_req_o(memory_request),.mem_req_ready_i,.mem_rsp_i(memory_response),.mem_rsp_ready_o,
    .mmio_req_o(peripheral_request),.mmio_req_ready_i(peripheral_req_ready),
    .mmio_rsp_i(peripheral_response),.mmio_rsp_ready_o(peripheral_rsp_ready),.observe_o(bus_o)
  );
  cpu04_peripherals devices (
    .clk_i,.rst_ni,.req_i(peripheral_request),.req_ready_o(peripheral_req_ready),
    .rsp_o(peripheral_response),.rsp_ready_i(peripheral_rsp_ready),
    .dma_req_o(dma_request),.dma_req_ready_i(request_ready[2]),
    .dma_rsp_i(responses[2]),.dma_rsp_ready_o(response_ready[2]),
    .uart_rx_valid_i,.uart_rx_ready_o,.uart_rx_data_i,
    .uart_tx_valid_o,.uart_tx_ready_i,.uart_tx_data_o,
    .gpio_i,.gpio_o,.time_o,.irq_software_o(device_msip),
    .irq_timer_o(device_mtip),.irq_external_o(device_meip),
    .dma_busy_o,.dma_bytes_o,.mmio_accept_o
  );
endmodule
