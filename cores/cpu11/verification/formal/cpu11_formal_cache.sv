`timescale 1ns/1ps
// Actual two-MSHR clean cache with arbitrary words, kill masks and stalls.
module cpu11_formal_cache #(parameter int INVALIDATE=1, SNOOP=0)(input logic clk,input logic[63:0] old_word,new_word,input logic[1:0] kill_mask,input logic output_ready,
  output logic[3:0] formal_seen=0);
  import cpu05_pkg::*; import cpu08_pkg::*; import cpu11_pkg::*;
  logic [5:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle<63)cycle<=cycle+1;
  live_t owners[3];
  data_req_t req,mem_req;
  data_rsp_t rsp,mem_rsp;
  logic req_valid,req_ready,rsp_valid,mem_valid,mem_ready,mem_rsp_valid,mem_rsp_ready;
  logic invalidate,snoop;
  logic [63:0] hits,misses,merges,stale;
  logic [15:0] occupancy,max_occupancy;
  logic [2:0] accepted=0,delivered=0;
  logic changed=0,external_pending=0;
  logic [3:0] external_delay=0;
  logic [63:0] external_token=0,external_word=0;
  logic [3:0] phase=0;
  logic[3:0] formal_cover;
  always_comb begin
    formal_cover[0]=accepted==3'b111&&delivered[2];
    formal_cover[1]=changed&&external_pending&&kill_mask==2'b11;
    formal_cover[2]=merges!=0&&delivered[1];
    formal_cover[3]=rsp_valid&&!output_ready;
  end
  always_ff @(posedge clk)if(rst_n)formal_seen<=formal_seen|formal_cover;
  always_comb begin
    for(int i=0;i<3;i++)begin
      owners[i]='0;owners[i].valid=rst_n;owners[i].token=64'(i+1);
      if(changed&&i<2&&kill_mask[i])owners[i].valid=0;
    end
    req='0;req.request.kind=MEM_READ;req.request.size=3;req.request.addr=64'h80000000;
    req_valid=0;
    if(phase==1)begin req_valid=1;req.token=1;req.request.id=1;end
    if(phase==2)begin req_valid=1;req.token=2;req.request.id=2;end
    if(phase==4)begin req_valid=1;req.token=3;req.request.id=3;end
    invalidate=rst_n&&phase==3&&INVALIDATE!=0&&SNOOP==0;
    snoop=rst_n&&phase==3&&INVALIDATE!=0&&SNOOP!=0;
    mem_ready=!external_pending;
    mem_rsp='0;mem_rsp.token=external_token;mem_rsp.response.rdata=external_word;
    mem_rsp_valid=external_pending&&external_delay==0;
  end
  always_ff @(posedge clk)begin
    if(!rst_n)begin phase<=1;accepted<=0;delivered<=0;changed<=0;external_pending<=0;end
    else begin
      assume($stable({old_word,new_word,kill_mask}));
      if(req_valid&&req_ready)begin
        accepted[req.token-1]<=1;
        phase<=phase+1;
      end
      if(phase==3)begin phase<=4;changed<=1;end
      if(mem_valid&&mem_ready)begin
        external_pending<=1;external_token<=mem_req.token;
        external_word<=(changed&&INVALIDATE!=0)?new_word:old_word;
        external_delay<=5;
      end
      if(external_pending&&external_delay!=0)external_delay<=external_delay-1;
      if(mem_rsp_valid&&mem_rsp_ready)external_pending<=0;
      if(rsp_valid&&output_ready)begin
        assert(rsp.token>=1&&rsp.token<=3);
        assert(accepted[rsp.token-1]);
        assert(!delivered[rsp.token-1]);
        // Both old consumers are killed before the delayed physical response
        // can become an offered result. No pre-kill held result exists here.
        if(changed&&rsp.token<=2)assert(!kill_mask[rsp.token-1]);
        assert(rsp.response.id==16'(rsp.token));
        if(rsp.token==3&&INVALIDATE!=0)assert(rsp.response.rdata==new_word);
        else assert(rsp.response.rdata==old_word);
        delivered[rsp.token-1]<=1;
      end
      assert(occupancy<=2);
      // Current offers and outstanding responses keep their physical owner.
      if(mem_rsp_valid)assert(mem_rsp_ready);
      cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);cover(formal_cover[3]);
    end
  end
  cpu11_dcache #(.ENTRIES(3),.LINES(2),.MSHRS(2)) dut(
    .clk_i(clk),.rst_ni(rst_n),.live_i(owners),.invalidate_i(invalidate),
    .snoop_valid_i(snoop),.snoop_addr_i(64'h80000000),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(output_ready),.rsp_o(rsp),
    .mem_valid_o(mem_valid),.mem_ready_i(mem_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .hits_o(hits),.misses_o(misses),.merges_o(merges),.stale_o(stale),
    .occupancy_o(occupancy),.max_occupancy_o(max_occupancy));
endmodule
