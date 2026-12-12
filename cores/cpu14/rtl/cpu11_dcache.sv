`timescale 1ns/1ps
// Nonblocking clean word cache; the inherited MSI fabric owns dirty data.
module cpu11_dcache #(parameter int ENTRIES=8,LINES=8,MSHRS=4)(
  input logic clk_i,rst_ni,input cpu11_pkg::live_t live_i[ENTRIES],
  input logic invalidate_i,snoop_valid_i,input logic[63:0] snoop_addr_i,
  input logic req_valid_i,output logic req_ready_o,input cpu11_pkg::data_req_t req_i,
  output logic rsp_valid_o,input logic rsp_ready_i,output cpu11_pkg::data_rsp_t rsp_o,
  output logic mem_valid_o,input logic mem_ready_i,output cpu11_pkg::data_req_t mem_req_o,
  input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu11_pkg::data_rsp_t mem_rsp_i,
  output logic[63:0] hits_o,misses_o,merges_o,stale_o,
  output logic[15:0] occupancy_o,max_occupancy_o
);
  import cpu05_pkg::*;import cpu11_pkg::*;
  typedef struct packed {logic valid;logic[63:0] address,data;} line_t;
  typedef struct packed {logic valid,sent,returned;logic[63:0] address,transport,version,data;logic error;} miss_t;
  typedef struct packed {logic valid;logic[63:0] token;logic[15:0] id;} waiter_t;
  line_t line_q[LINES],line_d[LINES];miss_t miss_q[MSHRS],miss_d[MSHRS];
  waiter_t waiter_q[MSHRS][ENTRIES],waiter_d[MSHRS][ENTRIES];
  logic[63:0] next_q,next_d,version_q,version_d;
  logic out_q,out_d,out_bypass_q,out_bypass_d;int out_mshr_q,out_mshr_d;
  data_req_t lower_q,lower_d,bypass_q,bypass_d;
  logic lower_valid_q,lower_valid_d,bypass_valid_q,bypass_valid_d,bypass_sent_q,bypass_sent_d;
  data_rsp_t response_q,response_d;logic response_valid_q,response_valid_d;
  logic[63:0] hits_q,hits_d,misses_q,misses_d,merges_q,merges_d,stale_q,stale_d;
  logic[15:0] max_q,max_d;
  function automatic logic cacheable(input mem_req_t request);
    logic unused_request;unused_request=^request;
    return request.kind==MEM_READ&&(request.addr&64'hffff_ffff_8000_0000)==64'h8000_0000;
  endfunction
  function automatic logic alive(input logic[63:0] token);
    logic yes;yes=0;
    for(int i=0;i<ENTRIES;i++)if(live_i[i].valid&&live_i[i].token==token)yes=1;
    return yes;
  endfunction
  assign rsp_valid_o=response_valid_q;
  assign rsp_o=response_q;
  assign mem_valid_o=lower_valid_q;
  assign mem_req_o=lower_q;
  assign mem_rsp_ready_o=out_q;
  assign hits_o=hits_q;assign misses_o=misses_q;assign merges_o=merges_q;assign stale_o=stale_q;assign max_occupancy_o=max_q;
  logic unused_snoop_bits;assign unused_snoop_bits=^snoop_addr_i[3:0];
  always_comb begin : transition
    int hit,match_miss,free_miss,free_waiter,selected,occupied;
    int unsigned selected_waiter,line_index;
    logic unused_index_bits;
    logic any_waiter;
    for(int i=0;i<LINES;i++)line_d[i]=line_q[i];
    for(int m=0;m<MSHRS;m++)begin miss_d[m]=miss_q[m];for(int w=0;w<ENTRIES;w++)waiter_d[m][w]=waiter_q[m][w];end
    next_d=next_q;version_d=version_q;out_d=out_q;out_bypass_d=out_bypass_q;out_mshr_d=out_mshr_q;
    lower_d=lower_q;lower_valid_d=lower_valid_q;bypass_d=bypass_q;bypass_valid_d=bypass_valid_q;bypass_sent_d=bypass_sent_q;
    response_d=response_q;response_valid_d=response_valid_q;
    hits_d=hits_q;misses_d=misses_q;merges_d=merges_q;stale_d=stale_q;max_d=max_q;
    req_ready_o=0;
    hit=-1;match_miss=-1;free_miss=-1;free_waiter=-1;selected=-1;selected_waiter=-1;occupied=0;line_index=0;any_waiter=0;
    if(response_valid_q&&rsp_ready_i)response_valid_d=0;
    if(invalidate_i||snoop_valid_i)begin
      version_d=version_q+1;
      for(int i=0;i<LINES;i++)if(invalidate_i||line_d[i].address[63:4]==snoop_addr_i[63:4])line_d[i].valid=0;
    end
    for(int m=0;m<MSHRS;m++)if(miss_d[m].valid)begin
      for(int w=0;w<ENTRIES;w++)if(waiter_d[m][w].valid&&!alive(waiter_d[m][w].token))begin waiter_d[m][w].valid=0;stale_d++;end
      any_waiter=0;for(int w=0;w<ENTRIES;w++)any_waiter|=waiter_d[m][w].valid;
      if(!any_waiter&&(miss_d[m].returned||(!miss_d[m].sent&&!(lower_valid_q&&!out_bypass_q&&out_mshr_q==m))))miss_d[m].valid=0;
    end
    if(lower_valid_q&&mem_ready_i)begin
      lower_valid_d=0;out_d=1;
      if(out_bypass_q)bypass_sent_d=1;else miss_d[out_mshr_q].sent=1;
    end
    if(mem_rsp_valid_i&&mem_rsp_ready_o)begin
      out_d=0;
`ifndef SYNTHESIS
      assert(mem_rsp_i.token==lower_q.token)else $fatal(1,"CPU11_MSHR_TRANSPORT");
`endif
      if(out_bypass_q)begin
`ifndef SYNTHESIS
        assert(!response_valid_d)else $fatal(1,"CPU11_BYPASS_RESPONSE_CAPACITY");
`endif
        response_valid_d=1;response_d.token=bypass_q.token;response_d.response=mem_rsp_i.response;response_d.response.id=bypass_q.request.id;
        bypass_valid_d=0;bypass_sent_d=0;
      end else begin
        miss_d[out_mshr_q].returned=1;miss_d[out_mshr_q].data=mem_rsp_i.response.rdata;miss_d[out_mshr_q].error=mem_rsp_i.response.error;
        if(!mem_rsp_i.response.error&&miss_d[out_mshr_q].version==version_d)begin
          line_index=int'((miss_d[out_mshr_q].address>>3)%64'(LINES));
          line_d[line_index].valid=1;line_d[line_index].address=miss_d[out_mshr_q].address;line_d[line_index].data=mem_rsp_i.response.rdata;
        end
      end
    end
    if(!response_valid_d&&!(bypass_valid_d&&(bypass_sent_d||(lower_valid_d&&out_bypass_d))))begin
      selected=-1;selected_waiter=-1;
      for(int m=0;m<MSHRS;m++)if(miss_d[m].valid&&miss_d[m].returned)
        for(int w=0;w<ENTRIES;w++)if(waiter_d[m][w].valid&&selected<0)begin selected=m;selected_waiter=w;end
      if(selected>=0)begin
        response_valid_d=1;response_d='0;response_d.token=waiter_d[selected][selected_waiter].token;
        response_d.response.rdata=miss_d[selected].data;response_d.response.error=miss_d[selected].error;
        response_d.response.id=waiter_d[selected][selected_waiter].id;waiter_d[selected][selected_waiter].valid=0;
      end
    end
    for(int m=0;m<MSHRS;m++)begin
      // An invalidated transaction remains a physical drain obligation, but
      // a new dynamic load must never attach to its pre-invalidation data.
      if(miss_d[m].valid&&miss_d[m].version==version_d&&
        miss_d[m].address[63:3]==req_i.request.addr[63:3])match_miss=m;
      if(!miss_d[m].valid&&free_miss<0)free_miss=m;
    end
    for(int i=0;i<LINES;i++)if(line_d[i].valid&&line_d[i].address[63:3]==req_i.request.addr[63:3])hit=i;
    if(cacheable(req_i.request))begin
      if(hit>=0)req_ready_o=!response_valid_d&&!(bypass_valid_d&&(bypass_sent_d||(lower_valid_d&&out_bypass_d)));
      else if(match_miss>=0)begin
        for(int w=0;w<ENTRIES;w++)if(!waiter_d[match_miss][w].valid&&free_waiter<0)free_waiter=w;
        req_ready_o=free_waiter>=0;
      end else req_ready_o=free_miss>=0;
    end else req_ready_o=!bypass_valid_d;
    if(req_valid_i&&req_ready_o)begin
      if(!cacheable(req_i.request))begin
        bypass_valid_d=1;bypass_sent_d=0;bypass_d=req_i;
        if(req_i.request.kind!=MEM_READ)begin
          version_d=version_d+1;
          for(int i=0;i<LINES;i++)if(line_d[i].address[63:4]==req_i.request.addr[63:4])line_d[i].valid=0;
        end
      end else if(hit>=0)begin
        response_valid_d=1;response_d='0;response_d.token=req_i.token;response_d.response.rdata=line_d[hit].data;response_d.response.id=req_i.request.id;hits_d++;
      end else begin
        if(match_miss<0)begin
          match_miss=free_miss;free_waiter=0;miss_d[match_miss]='0;miss_d[match_miss].valid=1;
          miss_d[match_miss].address={req_i.request.addr[63:3],3'b0};miss_d[match_miss].version=version_d;
          miss_d[match_miss].transport=next_d;next_d++;
          for(int w=0;w<ENTRIES;w++)waiter_d[match_miss][w]='0;
          misses_d++;
        end else merges_d++;
        waiter_d[match_miss][free_waiter].valid=1;waiter_d[match_miss][free_waiter].token=req_i.token;waiter_d[match_miss][free_waiter].id=req_i.request.id;
      end
    end
    if(!out_d&&!lower_valid_d)begin
      if (bypass_valid_d && !bypass_sent_d) begin
        // A store has already invalidated its line. Reserve the next lower
        // request even when an older response prevents launching the store.
        // Otherwise a younger miss can install pre-store data as current.
        if (!response_valid_d) begin
          lower_valid_d = 1'b1;
          lower_d = bypass_d;
          lower_d.token = next_d;
          next_d = next_d + 64'd1;
          out_bypass_d = 1'b1;
        end
      end else begin
        selected=-1;
        for(int m=0;m<MSHRS;m++)if(miss_d[m].valid&&!miss_d[m].sent&&!miss_d[m].returned)
          if(selected<0||miss_d[m].transport<miss_d[selected].transport)selected=m;
        if(selected>=0)begin
          lower_valid_d=1;lower_d='0;lower_d.token=miss_d[selected].transport;
          lower_d.request.addr=miss_d[selected].address;lower_d.request.size=3;lower_d.request.kind=MEM_READ;
          out_bypass_d=0;out_mshr_d=selected;
        end
      end
    end
    for(int m=0;m<MSHRS;m++)if(miss_d[m].valid)occupied++;
    occupancy_o=16'(occupied);if(occupied>int'(max_q))max_d=16'(occupied);
    unused_index_bits=^{selected_waiter,line_index};
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      // A hit requires valid. Refill writes both the tag and data.
      for (int i = 0; i < LINES; i++) line_q[i].valid <= 1'b0;
      for(int m=0;m<MSHRS;m++)begin miss_q[m]<='0;for(int w=0;w<ENTRIES;w++)waiter_q[m][w]<='0;end
      next_q<=1;version_q<=0;out_q<=0;out_bypass_q<=0;out_mshr_q<=0;lower_q<='0;lower_valid_q<=0;
      bypass_q<='0;bypass_valid_q<=0;bypass_sent_q<=0;response_q<='0;response_valid_q<=0;
      hits_q<=0;misses_q<=0;merges_q<=0;stale_q<=0;max_q<=0;
    end else begin
      for(int i=0;i<LINES;i++)line_q[i]<=line_d[i];
      for(int m=0;m<MSHRS;m++)begin miss_q[m]<=miss_d[m];for(int w=0;w<ENTRIES;w++)waiter_q[m][w]<=waiter_d[m][w];end
      next_q<=next_d;version_q<=version_d;out_q<=out_d;out_bypass_q<=out_bypass_d;out_mshr_q<=out_mshr_d;lower_q<=lower_d;lower_valid_q<=lower_valid_d;
      bypass_q<=bypass_d;bypass_valid_q<=bypass_valid_d;bypass_sent_q<=bypass_sent_d;response_q<=response_d;response_valid_q<=response_valid_d;
      hits_q<=hits_d;misses_q<=misses_d;merges_q<=merges_d;stale_q<=stale_d;max_q<=max_d;
`ifndef SYNTHESIS
      assert(next_d>=next_q&&next_d!=0)else $fatal(1,"CPU11_CACHE_TOKEN_EXHAUSTED");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)mem_valid_o&&!mem_ready_i|=>mem_valid_o&&$stable(mem_req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)rsp_valid_o&&!rsp_ready_i|=>rsp_valid_o&&$stable(rsp_o));
  initial assert(LINES>=1&&MSHRS>=1&&MSHRS<=16&&ENTRIES>=2)else $fatal(1,"CPU11_CACHE_CONFIGURATION");
`endif
endmodule
