`timescale 1ns/1ps
// Nonblocking clean word cache with explicit physical bank-port admission.
// The inherited MSI fabric owns dirty data. Each word maps to one bank/row;
// a refill writes that bank and demand lookup consumes another bank port.
// One-port banks retain a colliding demand at its upstream ready/valid boundary.
// Two-port banks permit an explicit write-first refill-to-demand bypass.
module cpu15_runahead_dcache #(
  parameter int ENTRIES=8,LINES=8,MSHRS=4,DATA_BANKS=4,DATA_PORTS=1
)(
  input logic clk_i,rst_ni,input cpu11_pkg::live_t live_i[ENTRIES],
  input logic invalidate_i,snoop_valid_i,input logic[63:0] snoop_addr_i,
  input logic prefetch_fill_valid_i,
  input logic[63:0] prefetch_fill_address_i,prefetch_fill_data_i,prefetch_fill_version_i,
  output logic prefetch_fill_accepted_o,prefetch_fill_rejected_o,
  output logic[63:0] coherence_version_o,
  input logic req_valid_i,output logic req_ready_o,input cpu11_pkg::data_req_t req_i,
  output logic rsp_valid_o,input logic rsp_ready_i,output cpu11_pkg::data_rsp_t rsp_o,
  output logic mem_valid_o,input logic mem_ready_i,output cpu11_pkg::data_req_t mem_req_o,
  input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu11_pkg::data_rsp_t mem_rsp_i,
  output logic[63:0] hits_o,misses_o,merges_o,stale_o,
  output logic[15:0] occupancy_o,max_occupancy_o,
  output logic[DATA_BANKS-1:0] demand_bank_o,refill_bank_o,denied_bank_o,
  output logic[63:0] bank_conflicts_o,bank_reads_o,bank_writes_o
);
  import cpu05_pkg::*;import cpu11_pkg::*;
  typedef struct packed {logic valid;logic[63:0] address,data;} line_t;
  typedef struct packed {logic valid,sent,returned;logic[63:0] address,transport,version,data;logic error;} miss_t;
  typedef struct packed {logic valid;logic[63:0] token;logic[15:0] id;} waiter_t;
  localparam int ROWS=LINES/DATA_BANKS;
  line_t line_q[DATA_BANKS][ROWS],line_d[DATA_BANKS][ROWS];
  miss_t miss_q[MSHRS],miss_d[MSHRS];
  waiter_t waiter_q[MSHRS][ENTRIES],waiter_d[MSHRS][ENTRIES];
  logic[63:0] next_q,next_d,version_q,version_d;
  logic out_q,out_d,out_bypass_q,out_bypass_d;int out_mshr_q,out_mshr_d;
  data_req_t lower_q,lower_d,bypass_q,bypass_d;
  logic lower_valid_q,lower_valid_d,bypass_valid_q,bypass_valid_d,bypass_sent_q,bypass_sent_d;
  data_rsp_t response_q,response_d;logic response_valid_q,response_valid_d;
  logic[63:0] hits_q,hits_d,misses_q,misses_d,merges_q,merges_d,stale_q,stale_d;
  logic[15:0] max_q,max_d;
  logic[63:0] bank_conflicts_q,bank_reads_q,bank_writes_q;
  function automatic int bank_for(input logic[63:0] address);
    return int'((address>>3)%64'(DATA_BANKS));
  endfunction
  function automatic int row_for(input logic[63:0] address);
    return int'(((address>>3)/64'(DATA_BANKS))%64'(ROWS));
  endfunction
  function automatic logic cacheable(input mem_req_t request);
    logic unused_request;unused_request=^request;
    return request.kind==MEM_READ&&(request.addr&64'hffff_ffff_8000_0000)==64'h8000_0000;
  endfunction
  function automatic logic alive(input logic[63:0] token);
    logic yes;yes=0;
    for(int i=0;i<ENTRIES;i++)if(live_i[i].valid&&live_i[i].token==token)yes=1;
    return yes;
  endfunction
  assign coherence_version_o=version_q;
  assign rsp_valid_o=response_valid_q;
  assign rsp_o=response_q;
  assign mem_valid_o=lower_valid_q;
  assign mem_req_o=lower_q;
  assign mem_rsp_ready_o=out_q;
  assign hits_o=hits_q;assign misses_o=misses_q;assign merges_o=merges_q;assign stale_o=stale_q;assign max_occupancy_o=max_q;
  assign bank_conflicts_o=bank_conflicts_q;
  assign bank_reads_o=bank_reads_q;assign bank_writes_o=bank_writes_q;
  logic unused_snoop_bits;assign unused_snoop_bits=^snoop_addr_i[3:0];
  always_comb begin : transition
    int hit,match_miss,free_miss,free_waiter,selected,occupied;
    int unsigned selected_waiter;
    int demand_bank,demand_row,fill_bank,fill_row;
    logic unused_index_bits;
    logic any_waiter;
    for(int b=0;b<DATA_BANKS;b++)for(int r=0;r<ROWS;r++)line_d[b][r]=line_q[b][r];
    for(int m=0;m<MSHRS;m++)begin miss_d[m]=miss_q[m];for(int w=0;w<ENTRIES;w++)waiter_d[m][w]=waiter_q[m][w];end
    next_d=next_q;version_d=version_q;out_d=out_q;out_bypass_d=out_bypass_q;out_mshr_d=out_mshr_q;
    lower_d=lower_q;lower_valid_d=lower_valid_q;bypass_d=bypass_q;bypass_valid_d=bypass_valid_q;bypass_sent_d=bypass_sent_q;
    response_d=response_q;response_valid_d=response_valid_q;
    hits_d=hits_q;misses_d=misses_q;merges_d=merges_q;stale_d=stale_q;max_d=max_q;
    req_ready_o=0;prefetch_fill_accepted_o=0;prefetch_fill_rejected_o=0;
    hit=-1;match_miss=-1;free_miss=-1;free_waiter=-1;selected=-1;selected_waiter=-1;occupied=0;any_waiter=0;
    demand_bank=bank_for(req_i.request.addr);demand_row=row_for(req_i.request.addr);
    fill_bank=0;fill_row=0;
    demand_bank_o='0;refill_bank_o='0;denied_bank_o='0;
    if(response_valid_q&&rsp_ready_i)response_valid_d=0;
    if(invalidate_i||snoop_valid_i)begin
      version_d=version_q+1;
      for(int b=0;b<DATA_BANKS;b++)for(int r=0;r<ROWS;r++)
        if(invalidate_i||line_d[b][r].address[63:4]==snoop_addr_i[63:4])line_d[b][r].valid=0;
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
          fill_bank=bank_for(miss_d[out_mshr_q].address);fill_row=row_for(miss_d[out_mshr_q].address);
          refill_bank_o[fill_bank]=1;
          line_d[fill_bank][fill_row].valid=1;
          line_d[fill_bank][fill_row].address=miss_d[out_mshr_q].address;
          line_d[fill_bank][fill_row].data=mem_rsp_i.response.rdata;
        end
      end
    end
    // A read-only exploratory return warms the actual data array only while
    // its captured coherence version remains current. Normal refills own
    // their bank first; a dropped prefetch fill never stalls response drainage.
    if(prefetch_fill_valid_i)begin
      fill_bank=bank_for(prefetch_fill_address_i);fill_row=row_for(prefetch_fill_address_i);
      if(prefetch_fill_version_i==version_d&&!refill_bank_o[fill_bank]&&
         !(req_valid_i&&req_i.request.kind!=MEM_READ))begin
        line_d[fill_bank][fill_row].valid=1;
        line_d[fill_bank][fill_row].address={prefetch_fill_address_i[63:3],3'b0};
        line_d[fill_bank][fill_row].data=prefetch_fill_data_i;
        refill_bank_o[fill_bank]=1;prefetch_fill_accepted_o=1;
      end else prefetch_fill_rejected_o=1;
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
    if(line_d[demand_bank][demand_row].valid&&
       line_d[demand_bank][demand_row].address[63:3]==req_i.request.addr[63:3])hit=demand_row;
    if(cacheable(req_i.request))begin
      if(hit>=0)req_ready_o=!response_valid_d&&!(bypass_valid_d&&(bypass_sent_d||(lower_valid_d&&out_bypass_d)));
      else if(match_miss>=0)begin
        for(int w=0;w<ENTRIES;w++)if(!waiter_d[match_miss][w].valid&&free_waiter<0)free_waiter=w;
        req_ready_o=free_waiter>=0;
      end else req_ready_o=free_miss>=0;
    end else req_ready_o=!bypass_valid_d;
    // Invalidation changes valid tags, not data-array ports. Refills have
    // priority so an accepted lower response can always discharge its owner.
    // Miss/merge requests also require their bank's tag lookup port.
    if(req_valid_i&&cacheable(req_i.request)&&refill_bank_o[demand_bank]&&DATA_PORTS==1)begin
      req_ready_o=0;denied_bank_o[demand_bank]=1;
    end
    if(req_valid_i&&req_ready_o)begin
      if(cacheable(req_i.request))demand_bank_o[demand_bank]=1;
      if(!cacheable(req_i.request))begin
        bypass_valid_d=1;bypass_sent_d=0;bypass_d=req_i;
        if(req_i.request.kind!=MEM_READ)begin
          version_d=version_d+1;
          for(int b=0;b<DATA_BANKS;b++)for(int r=0;r<ROWS;r++)
            if(line_d[b][r].address[63:4]==req_i.request.addr[63:4])line_d[b][r].valid=0;
        end
      end else if(hit>=0)begin
        response_valid_d=1;response_d='0;response_d.token=req_i.token;
        response_d.response.rdata=line_d[demand_bank][demand_row].data;
        response_d.response.id=req_i.request.id;hits_d++;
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
      if(bypass_valid_d&&!bypass_sent_d)begin
        // Admission has already advanced the cache version for a store.
        // It owns the next lower transaction even while an older response
        // prevents launching it. A younger miss must not read pre-store
        // bytes and then install them under that new version.
        if(!response_valid_d)begin
          lower_valid_d=1;lower_d=bypass_d;lower_d.token=next_d;next_d++;out_bypass_d=1;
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
    unused_index_bits=^{selected_waiter,demand_bank,demand_row,fill_bank,fill_row};
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      for(int b=0;b<DATA_BANKS;b++)for(int r=0;r<ROWS;r++)line_q[b][r]<='0;
      for(int m=0;m<MSHRS;m++)begin miss_q[m]<='0;for(int w=0;w<ENTRIES;w++)waiter_q[m][w]<='0;end
      next_q<=1;version_q<=0;out_q<=0;out_bypass_q<=0;out_mshr_q<=0;lower_q<='0;lower_valid_q<=0;
      bypass_q<='0;bypass_valid_q<=0;bypass_sent_q<=0;response_q<='0;response_valid_q<=0;
      hits_q<=0;misses_q<=0;merges_q<=0;stale_q<=0;max_q<=0;
      bank_conflicts_q<=0;bank_reads_q<=0;bank_writes_q<=0;
    end else begin
      for(int b=0;b<DATA_BANKS;b++)for(int r=0;r<ROWS;r++)line_q[b][r]<=line_d[b][r];
      for(int m=0;m<MSHRS;m++)begin miss_q[m]<=miss_d[m];for(int w=0;w<ENTRIES;w++)waiter_q[m][w]<=waiter_d[m][w];end
      next_q<=next_d;version_q<=version_d;out_q<=out_d;out_bypass_q<=out_bypass_d;out_mshr_q<=out_mshr_d;lower_q<=lower_d;lower_valid_q<=lower_valid_d;
      bypass_q<=bypass_d;bypass_valid_q<=bypass_valid_d;bypass_sent_q<=bypass_sent_d;response_q<=response_d;response_valid_q<=response_valid_d;
      hits_q<=hits_d;misses_q<=misses_d;merges_q<=merges_d;stale_q<=stale_d;max_q<=max_d;
      bank_conflicts_q<=bank_conflicts_q+64'(|denied_bank_o);
      bank_reads_q<=bank_reads_q+64'(|demand_bank_o);
      bank_writes_q<=bank_writes_q+64'(|refill_bank_o);
`ifndef SYNTHESIS
      for(int b=0;b<DATA_BANKS;b++)
        assert(int'(demand_bank_o[b])+int'(refill_bank_o[b])<=DATA_PORTS)
          else $fatal(1,"CPU14_CACHE_BANK_PORTS");
      assert(!(req_valid_i&&req_ready_o&&(|denied_bank_o)))
        else $fatal(1,"CPU14_CACHE_DENIED_ACCEPT");
      assert(next_d>=next_q&&next_d!=0)else $fatal(1,"CPU11_CACHE_TOKEN_EXHAUSTED");
      assert(version_d>=version_q)else $fatal(1,"CPU15_RA_CACHE_VERSION_EXHAUSTED");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)mem_valid_o&&!mem_ready_i|=>mem_valid_o&&$stable(mem_req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)rsp_valid_o&&!rsp_ready_i|=>rsp_valid_o&&$stable(rsp_o));
  initial assert(LINES>=1&&MSHRS>=1&&MSHRS<=16&&ENTRIES>=2&&
                 DATA_BANKS>=1&&DATA_BANKS<=LINES&&LINES%DATA_BANKS==0&&
                 (DATA_PORTS==1||DATA_PORTS==2))else $fatal(1,"CPU14_CACHE_CONFIGURATION");
`endif
endmodule
