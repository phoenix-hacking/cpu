`timescale 1ns/1ps
// Exact-access checked translation cache. An entry authorizes precisely one
// virtual byte address, size and direction in one complete protection context;
// a checked byte access never grants permissions to its containing page/word.
// A retained miss may coexist with hits. The two response slots independently
// own accepted results. PORTS controls actual lookup/fill bank contention.
module cpu14_dtlb #(
  parameter int ENTRIES=8,PORTS=1
)(
  input logic clk_i,rst_ni,input cpu05_pkg::csr_state_t csr_i,input logic invalidate_i,
  input logic req_valid_i,output logic req_ready_o,input cpu11_pkg::translate_req_t req_i,
  output logic rsp_valid_o,input logic rsp_ready_i,output cpu11_pkg::translate_rsp_t rsp_o,
  output logic lower_valid_o,input logic lower_ready_i,output cpu11_pkg::translate_req_t lower_req_o,
  input logic lower_rsp_valid_i,output logic lower_rsp_ready_o,input cpu11_pkg::translate_rsp_t lower_rsp_i,
  output logic lookup_o,fill_o,port_denied_o,walk_busy_o,
  output logic[1:0] response_occupancy_o,
  output logic[63:0] accepted_o,hits_o,misses_o,fills_o,faults_o,
  output logic[63:0] port_stalls_o,walk_stalls_o,hits_under_walk_o,context_flushes_o
);
  import cpu05_pkg::*;import cpu11_pkg::*;
  typedef struct packed {
    logic[1:0] privilege;
    logic[63:0] mstatus,satp,hgatp,hstatus;logic virt;
    logic[PMP_ENTRIES-1:0][7:0] pmpcfg;
    logic[PMP_ENTRIES-1:0][53:0] pmpaddr;
  } context_t;
  typedef struct packed {
    logic valid,store;
    logic[2:0] size;
    logic[63:0] va,pa;
  } entry_t;
  context_t context_now,context_q;
  entry_t entry_q[ENTRIES],entry_d[ENTRIES];
  translate_req_t walk_q,walk_d;
  logic walk_valid_q,walk_valid_d,walk_sent_q,walk_sent_d,walk_fill_q,walk_fill_d;
  translate_rsp_t response_q[2],response_d[2];
  int unsigned response_count_q,response_count_d,replacement_q,replacement_d;
  logic context_changed,return_accept,request_accept;
  logic[63:0] accepted_q,accepted_d,hits_q,hits_d,misses_q,misses_d,fills_q,fills_d,faults_q,faults_d;
  logic[63:0] port_stalls_q,port_stalls_d,walk_stalls_q,walk_stalls_d,under_walk_q,under_walk_d,flushes_q,flushes_d;
  logic unused_csr;
  assign unused_csr=^csr_i;
  always_comb begin
    context_now.virt=csr_i.virt;context_now.hgatp=csr_i.hgatp;context_now.hstatus=csr_i.hstatus;
    context_now.privilege=csr_i.privilege;context_now.mstatus=csr_i.mstatus;context_now.satp=csr_i.satp;
    context_now.pmpcfg=csr_i.pmpcfg;context_now.pmpaddr=csr_i.pmpaddr;
  end
  assign context_changed=context_now!=context_q;
  assign lower_valid_o=walk_valid_q&&!walk_sent_q;
  assign lower_req_o=walk_q;
  assign rsp_valid_o=response_count_q!=0;
  assign rsp_o=response_q[0];
  assign walk_busy_o=walk_valid_q;
  assign response_occupancy_o=2'(response_count_q);
  assign accepted_o=accepted_q;assign hits_o=hits_q;assign misses_o=misses_q;assign fills_o=fills_q;assign faults_o=faults_q;
  assign port_stalls_o=port_stalls_q;assign walk_stalls_o=walk_stalls_q;
  assign hits_under_walk_o=under_walk_q;assign context_flushes_o=flushes_q;
  always_comb begin : transition
    int hit;
    for(int i=0;i<ENTRIES;i++)entry_d[i]=entry_q[i];
    for(int i=0;i<2;i++)response_d[i]=response_q[i];
    walk_d=walk_q;walk_valid_d=walk_valid_q;walk_sent_d=walk_sent_q;walk_fill_d=walk_fill_q;
    response_count_d=response_count_q;replacement_d=replacement_q;
    accepted_d=accepted_q;hits_d=hits_q;misses_d=misses_q;fills_d=fills_q;faults_d=faults_q;
    port_stalls_d=port_stalls_q;walk_stalls_d=walk_stalls_q;under_walk_d=under_walk_q;flushes_d=flushes_q;
    hit=-1;lookup_o=0;fill_o=0;port_denied_o=0;req_ready_o=0;lower_rsp_ready_o=0;
    return_accept=0;request_accept=0;
    if(rsp_valid_o&&rsp_ready_i)begin
      response_d[0]=response_q[1];response_d[1]='0;response_count_d--;
    end
    if(context_changed||invalidate_i)begin
      for(int i=0;i<ENTRIES;i++)entry_d[i].valid=0;
      // Once invalidated, an old miss may return to its original owner, but
      // cannot populate a later context even if CSR values change back.
      walk_fill_d=0;flushes_d++;
    end
    if(lower_valid_o&&lower_ready_i)walk_sent_d=1;
    lower_rsp_ready_o=walk_valid_q&&walk_sent_q&&response_count_d<2;
    return_accept=lower_rsp_valid_i&&lower_rsp_ready_o;
    if(return_accept)begin
      response_d[response_count_d]=lower_rsp_i;response_count_d++;
      walk_valid_d=0;walk_sent_d=0;
      if(lower_rsp_i.fault)faults_d++;
      else if(walk_fill_d)begin
        fill_o=1;fills_d++;
        entry_d[replacement_q].valid=1;entry_d[replacement_q].store=walk_q.store;
        entry_d[replacement_q].size=walk_q.size;entry_d[replacement_q].va=walk_q.va;entry_d[replacement_q].pa=lower_rsp_i.pa;
        replacement_d=(replacement_q+1)%32'(ENTRIES);
      end
    end
    if(!context_changed&&!invalidate_i)for(int i=0;i<ENTRIES;i++)
      if(entry_q[i].valid&&entry_q[i].va==req_i.va&&entry_q[i].store==req_i.store&&entry_q[i].size==req_i.size)hit=i;
    port_denied_o=req_valid_i&&fill_o&&PORTS==1;
    if(!port_denied_o)begin
      if(hit>=0)req_ready_o=response_count_d<2;
      else req_ready_o=!walk_valid_d;
    end
    if(port_denied_o)port_stalls_d++;
    if(req_valid_i&&hit<0&&walk_valid_d&&!port_denied_o)walk_stalls_d++;
    request_accept=req_valid_i&&req_ready_o;
    lookup_o=request_accept;
    if(request_accept)begin
      accepted_d++;
      if(hit>=0)begin
        response_d[response_count_d]='0;
        response_d[response_count_d].token=req_i.token;response_d[response_count_d].pa=entry_q[hit].pa;
        response_count_d++;hits_d++;
        if(walk_valid_q)under_walk_d++;
      end else begin
        walk_d=req_i;walk_valid_d=1;walk_sent_d=0;walk_fill_d=1;misses_d++;
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      for(int i=0;i<ENTRIES;i++)entry_q[i]<='0;
      for(int i=0;i<2;i++)response_q[i]<='0;
      context_q<='0;walk_q<='0;walk_valid_q<=0;walk_sent_q<=0;walk_fill_q<=0;
      response_count_q<=0;replacement_q<=0;
      accepted_q<=0;hits_q<=0;misses_q<=0;fills_q<=0;faults_q<=0;
      port_stalls_q<=0;walk_stalls_q<=0;under_walk_q<=0;flushes_q<=0;
    end else begin
      for(int i=0;i<ENTRIES;i++)entry_q[i]<=entry_d[i];
      for(int i=0;i<2;i++)response_q[i]<=response_d[i];
      context_q<=context_now;walk_q<=walk_d;walk_valid_q<=walk_valid_d;walk_sent_q<=walk_sent_d;walk_fill_q<=walk_fill_d;
      response_count_q<=response_count_d;replacement_q<=replacement_d;
      accepted_q<=accepted_d;hits_q<=hits_d;misses_q<=misses_d;fills_q<=fills_d;faults_q<=faults_d;
      port_stalls_q<=port_stalls_d;walk_stalls_q<=walk_stalls_d;under_walk_q<=under_walk_d;flushes_q<=flushes_d;
`ifndef SYNTHESIS
      assert(response_count_d<=2)else $fatal(1,"CPU14_DTLB_RESPONSE_CAPACITY");
      if(return_accept)assert(lower_rsp_i.token==walk_q.token)else $fatal(1,"CPU14_DTLB_RESPONSE_OWNER");
      assert(!(PORTS==1&&lookup_o&&fill_o))else $fatal(1,"CPU14_DTLB_PORT_QUOTA");
      assert(accepted_d==hits_d+misses_d)else $fatal(1,"CPU14_DTLB_CONSERVATION");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)lower_valid_o&&!lower_ready_i|=>lower_valid_o&&$stable(lower_req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)rsp_valid_o&&!rsp_ready_i|=>rsp_valid_o&&$stable(rsp_o));
  initial assert(ENTRIES>=1&&(PORTS==1||PORTS==2))else $fatal(1,"CPU14_DTLB_CONFIGURATION");
`endif
endmodule
