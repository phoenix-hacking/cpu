`timescale 1ns/1ps
module cpu06_uvm_top;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu06_uvm_pkg::*;
  bit clk;
  initial begin clk=0;forever #5 clk=~clk;end
  cpu06_uvm_if bus(clk);
  logic [1:0] core_req_valid,core_rsp_ready,core_clear;
  mem_req_t core_request[2];
  logic [1:0][11:0] core_interrupts;
  for(genvar h=0;h<2;h++)begin: harts
    assign core_interrupts[h]=bus.irq[h]|(bus.msip[h]?12'h008:12'h000);
    assign bus.request_valid[h]=bus.core_mode?core_req_valid[h]:bus.manual_req_valid[h];
    assign bus.response_ready[h]=bus.core_mode?core_rsp_ready[h]:bus.manual_rsp_ready[h];
    assign bus.request[h]=bus.core_mode?core_request[h]:bus.manual_request[h];
    assign bus.reservation_clear[h]=bus.manual_clear[h]|(bus.core_mode&&core_clear[h]);
    cpu06_hart #(.RESET_PC(cpu06_program_pkg::BASE),.HART_ID(64'(h))) cpu(
      .clk_i(clk),.rst_ni(bus.rst_n&&bus.core_mode),.irq_i(core_interrupts[h]),.time_i(bus.time_value),
      .req_valid_o(core_req_valid[h]),.req_ready_i(bus.request_ready[h]),.req_o(core_request[h]),
      .rsp_valid_i(bus.response_valid[h]),.rsp_ready_o(core_rsp_ready[h]),.rsp_i(bus.response[h]),
      .reservation_clear_o(core_clear[h]),.retire_o(bus.retirement[h]),
      .csr_state_o(bus.csr_state[h]),.halted_o(bus.halted[h]));
  end
  cpu06_fabric fabric(
    .clk_i(clk),.rst_ni(bus.rst_n),.req_valid_i(bus.request_valid),.req_ready_o(bus.request_ready),
    .req_i(bus.request),.rsp_valid_o(bus.response_valid),.rsp_ready_i(bus.response_ready),.rsp_o(bus.response),
    .reservation_clear_i(bus.reservation_clear),.quiesce_i(bus.quiesce),.quiesce_done_o(bus.quiesce_done),
    .quiesce_error_o(bus.quiesce_error),.snoop_pause_i(bus.snoop_pause),
    .dma_req_valid_i(bus.dma_req_valid),.dma_req_ready_o(bus.dma_req_ready),.dma_req_i(bus.dma_request),
    .dma_rsp_valid_o(bus.dma_rsp_valid),.dma_rsp_ready_i(bus.dma_rsp_ready),.dma_rsp_o(bus.dma_response),
    .msip_o(bus.msip),.mem_req_valid_o(bus.mem_req_valid),.mem_req_ready_i(bus.mem_req_ready),
    .mem_req_o(bus.mem_request),.mem_rsp_valid_i(bus.mem_rsp_valid),.mem_rsp_ready_o(bus.mem_rsp_ready),
    .mem_rsp_i(bus.mem_response),.event_o(bus.coherence),.cache_o(bus.entries),
    .l2_hits_o(bus.l2_hits),.l2_misses_o(bus.l2_misses),.l2_writebacks_o(bus.l2_writebacks));
  initial begin
    bus.rst_n=0;bus.core_mode=0;bus.manual_req_valid=0;bus.manual_rsp_ready=0;
    bus.manual_request[0]='0;bus.manual_request[1]='0;bus.manual_clear=0;
    bus.quiesce=0;bus.snoop_pause=0;bus.dma_req_valid=0;bus.dma_rsp_ready=0;bus.dma_request='0;
    bus.mem_req_ready=0;bus.mem_rsp_valid=0;bus.mem_response='0;bus.irq=0;bus.time_value=0;bus.max_delay=7;
    uvm_config_db#(virtual cpu06_uvm_if)::set(null,"*","vif",bus);
    run_test();
  end
  for(genvar h=0;h<2;h++)begin: held_request
    assert property(@(posedge clk)disable iff(!bus.rst_n)
      bus.request_valid[h]&&!bus.request_ready[h] |=> bus.request_valid[h]&&$stable(bus.request[h]))
      else $fatal(1,"CPU06_AGENT_HELD_REQUEST");
  end
endmodule
