// Verification-only compositional boundary: one owned read/write at a time,
// exact four-word storage, unique matching responses, bounded response service.
// The production L2 cache is qualified separately; this proves the MSI fabric.
module cpu05_l2 #(parameter int LINES=2)(
 input logic clk_i,rst_ni,req_valid_i,output logic req_ready_o,input cpu05_pkg::mem_req_t req_i,
 output logic rsp_valid_o,input logic rsp_ready_i,output cpu05_pkg::mem_rsp_t rsp_o,
 input logic reservation_clear_i,flush_i,output logic flush_done_o,flush_error_o,
 output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
 input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
 output logic[63:0] hit_count_o,miss_count_o,writeback_count_o);
 import cpu05_pkg::*;
 logic[63:0] words[4];mem_req_t held;mem_rsp_t answer;
 logic busy,available;logic[1:0] age;
 (* anyseq *) logic release_response;
 assign req_ready_o=!busy;
 assign rsp_valid_o=available;
 assign rsp_o=answer;
 assign mem_req_valid_o=0;assign mem_req_o='0;assign mem_rsp_ready_o=0;
 assign flush_done_o=0;assign flush_error_o=0;assign hit_count_o=0;assign miss_count_o=0;assign writeback_count_o=0;
 always_ff @(posedge clk_i)begin
  if(!rst_ni)begin
   busy<=0;available<=0;age<=0;held<='0;answer<='0;
   for(int i=0;i<4;i++)words[i]<=0;
  end else begin
   if(req_valid_i&&req_ready_o)begin
    assert(req_i.addr[63:5]==(64'h80000000>>5));
    assert(req_i.kind inside {MEM_READ,MEM_WRITE});
    held<=req_i;busy<=1;age<=0;answer<='0;answer.id<=req_i.id;
    answer.rdata<=words[req_i.addr[4:3]];
    if(req_i.kind==MEM_WRITE)
     for(int b=0;b<8;b++)if(req_i.wstrb[b])words[req_i.addr[4:3]][8*b+:8]<=req_i.wdata[8*b+:8];
   end
   if(busy&&!available)begin
    age<=age+1'b1;
    if(release_response||age==2)available<=1;
   end
   if(available&&rsp_ready_i)begin busy<=0;available<=0;age<=0;end
  end
 end
endmodule
