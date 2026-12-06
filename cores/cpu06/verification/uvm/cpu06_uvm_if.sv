`timescale 1ns/1ps
interface cpu06_uvm_if(input logic clk);
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  logic rst_n,core_mode;
  logic [1:0] manual_req_valid,manual_rsp_ready,request_valid,request_ready,response_valid,response_ready;
  mem_req_t manual_request[2],request[2];mem_rsp_t response[2];
  logic [1:0] manual_clear,reservation_clear,quiesce,quiesce_done,quiesce_error,snoop_pause;
  logic dma_req_valid,dma_req_ready,dma_rsp_valid,dma_rsp_ready;
  mem_req_t dma_request;mem_rsp_t dma_response;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_request;mem_rsp_t mem_response;
  logic [1:0][11:0] irq;
  logic [1:0] halted,msip;
  logic [63:0] time_value,l2_hits,l2_misses,l2_writebacks;
  retire_t retirement[2];csr_state_t csr_state[2];
  coherence_event_t coherence;
  cache_entry_t entries[2][16];
  rv64_memory physical;
  int unsigned max_delay;
endinterface
