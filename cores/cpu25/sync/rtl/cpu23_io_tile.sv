`timescale 1ns/1ps
// I/O and tile zero share a single CPU22 directory admission slot.
// Arbitration rotates on actual grants. An I/O beat completes only
// on the matching fabric return, including for a posted DMA write.
module cpu23_io_tile(
  input logic clk,rst_n,quiesce,output logic idle,
  input logic cfg_write,input logic [11:0] offset,input logic [63:0] wdata,
  output logic [63:0] rdata,output logic cfg_ready,irq,
  input logic valid,output logic ready,input cpu23_pkg::dma_t dma,
  output logic done,input logic take,output cpu23_pkg::completion_t response,
  input logic cpu_valid,output logic cpu_ready,input cpu17_pkg::request_t cpu_req,
  output logic cpu_done,input logic cpu_take,
  output logic fabric_valid,input logic fabric_ready,output cpu17_pkg::request_t fabric_req,
  input logic fabric_done,output logic fabric_take,input cpu17_pkg::response_t fabric_rsp,
  output logic [31:0] commands,fences,cache_hits,io_hits,walk_reads
);
  logic mem_valid,ack,io_inflight,io_turn,reg_ready;
  logic [63:0] address,value,serial;
  logic [7:0] mask;
  cpu17_pkg::request_t io_req;
  wire route_io=mem_valid && !io_inflight && io_turn;
  assign cfg_ready=reg_ready && !quiesce;
  assign fabric_valid=route_io || cpu_valid;
  assign fabric_req=route_io ? io_req : cpu_req;
  assign cpu_ready=fabric_ready && !route_io;
  assign cpu_done=fabric_done && !io_inflight;
  assign fabric_take=io_inflight || cpu_take;
  assign ack=io_inflight && fabric_done;
  always_comb begin
    io_req='0;
    io_req.owner='{1'b0,32'hffff0023,serial,serial[15:0]};
    io_req.payload.id=serial[15:0];io_req.payload.addr=address;
    io_req.payload.kind=|mask ? cpu05_pkg::MEM_WRITE : cpu05_pkg::MEM_READ;
    io_req.payload.size=3;io_req.payload.wstrb=mask;io_req.payload.wdata=value;
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin io_inflight<=0;io_turn<=0;serial<=0;end
    else begin
      if(fabric_ready && mem_valid && !io_turn) io_turn<=1;
      if(fabric_valid && fabric_ready) begin
        io_inflight<=route_io;io_turn<=!route_io;
      end
      if(ack) begin
        io_inflight<=0;serial<=serial+1;
`ifndef SYNTHESIS
        assert(fabric_rsp.owner==io_req.owner && fabric_rsp.payload.id==serial[15:0])
          else $fatal(1,"coherent IO response identity");
`endif
      end
    end
  end
  cpu23_iommu iommu(.clk,.rst_n,.quiesce,.idle,.cfg_write(cfg_write && !quiesce),.offset,
    .wdata,.rdata,.cfg_ready(reg_ready),.irq,.valid,.ready,.dma,.done,.take,.response,
    .mem_valid,.address,.value,.mask,.ack,.failed(fabric_rsp.payload.error),
    .data(fabric_rsp.payload.rdata),.commands,.fences,.cache_hits,.io_hits,.walk_reads);
endmodule
