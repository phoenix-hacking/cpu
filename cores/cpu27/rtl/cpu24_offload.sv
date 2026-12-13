`timescale 1ns/1ps
module cpu24_offload import cpu24_pkg::*; (
  input logic clk,rst_n,
  input logic [71:0] scratch_xor_i,output logic scratch_ce_o,scratch_ue_o,
  input logic submit_i,input command_t command_i,output logic ready_o,
  input logic map_valid_i,input mapping_t map_i,output logic map_ready_o,
  output logic [15:0] generation_o,
  input logic pause_i,abort_i,reset_i,irq_enable_i,consume_i,
  output logic paused_o,busy_o,reset_done_o,irq_o,complete_o,
  output completion_t completion_o,
  output logic [31:0] reads_o,writes_o,macs_o,
  output logic dma_valid_o, input logic dma_ready_i,
  output cpu17_pkg::request_t dma_o,
  input logic dma_rsp_valid_i,input cpu17_pkg::response_t dma_rsp_i
);
  logic [31:0] pa,data;
  logic store;
  logic [63:0] ticket;
  cpu17_pkg::memory_id_t expected;
  wire bad=dma_rsp_i.owner!=expected || dma_rsp_i.payload.id!=expected.local_id;
  always_comb begin
    dma_o='0;
    dma_o.owner='{1'b0,32'h80000024,ticket,ticket[15:0]};
    dma_o.payload.addr=64'(pa);
    dma_o.payload.kind=store ? cpu05_pkg::MEM_WRITE : cpu05_pkg::MEM_READ;
    dma_o.payload.size=store ? 3'd2 : 3'd0;
    dma_o.payload.wstrb=store ? (pa[2] ? 8'hf0 : 8'h0f) : 0;
    dma_o.payload.wdata={2{data}};
    dma_o.payload.id=ticket[15:0];
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin ticket<=0;expected<='0;end
    else if(dma_valid_o && dma_ready_i) begin
      expected<=dma_o.owner;ticket<=ticket+1'b1;
    end
  end
  cpu24_matrix accel(.clk,.scratch_xor_i,.scratch_ce_o,.scratch_ue_o,.rst_n,.submit_i,.command_i,.ready_o,.map_valid_i,.map_i,
    .map_ready_o,.generation_o,.pause_i,.abort_i,.reset_i,.irq_enable_i,.consume_i,
    .paused_o,.busy_o,.reset_done_o,.irq_o,.complete_o,.completion_o,
    .reads_o,.writes_o,.macs_o,.valid_o(dma_valid_o),.write_o(store),.addr_o(pa),
    .data_o(data),.ready_i(dma_ready_i),.response_i(dma_rsp_valid_i),
    .error_i(dma_rsp_i.payload.error || bad),.rdata_i(dma_rsp_i.payload.rdata));
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n) dma_rsp_valid_i |-> !bad);
`endif
endmodule
