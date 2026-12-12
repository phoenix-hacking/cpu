`timescale 1ns/1ps
module cpu15_cache_fill_boundary_tb #(parameter int PORTS=1);
  import cpu05_pkg::*; import cpu11_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam logic [63:0] A=64'h8000_0100,B=A+64,C=A+32,D=A+8;
  logic clk=0,resetn=0,req_valid=0,req_ready,rsp_valid,mem_valid,mem_ready=0;
  logic mr_valid=0,mr_ready,fill=0,accepted,rejected,snoop=0;
  logic [63:0] addr=0,data=0,version=0,current_version;
  data_req_t req,mreq; data_rsp_t rsp,mrsp;
  live_t live[4];
  int checks=0;
  always #5 clk=~clk;
  for(genvar i=0;i<4;i++)begin : live_tag
  assign live[i]={1'b1,3'b0,64'(1+i),{($bits(live_t)-68){1'b0}}};
  end
  cpu15_runahead_dcache #(.ENTRIES(4),.LINES(8),.DATA_BANKS(4),.DATA_PORTS(PORTS)) dut(
    .clk_i(clk),.rst_ni(resetn),.live_i(live),.invalidate_i(1'b0),.snoop_valid_i(snoop),.snoop_addr_i(B),
    .prefetch_fill_valid_i(fill),.prefetch_fill_address_i(addr),.prefetch_fill_data_i(data),.prefetch_fill_version_i(version),
    .prefetch_fill_accepted_o(accepted),.prefetch_fill_rejected_o(rejected),.coherence_version_o(current_version),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),.rsp_valid_o(rsp_valid),.rsp_ready_i(1'b1),.rsp_o(rsp),
    .mem_valid_o(mem_valid),.mem_ready_i(mem_ready),.mem_req_o(mreq),.mem_rsp_valid_i(mr_valid),.mem_rsp_ready_o(mr_ready),.mem_rsp_i(mrsp),
    .hits_o(),.misses_o(),.merges_o(),.stale_o(),.occupancy_o(),.max_occupancy_o(),.demand_bank_o(),.refill_bank_o(),
    .denied_bank_o(),.bank_conflicts_o(),.bank_reads_o(),.bank_writes_o());
  task automatic ck(input bit ok,input string name);
    checks++;
    if(!ok)$fatal(1,"CPU15_CACHE_FILL_%s ports=%0d",name,PORTS);
  endtask
  function automatic logic [63:0] word(input logic [63:0] a);
    return 64'h21adc52a18f344ee^a;
  endfunction
  task automatic step; @(negedge clk); endtask
  task automatic cold;
    resetn=0;req_valid=0;mem_ready=0;fill=0;mr_valid=0;snoop=0;
    repeat(2)step();resetn=1; step();
    ck(current_version==0,"RESET");
  endtask
  task automatic drive_load(input logic [63:0] a);
    req='0;req.token=1;req.request.kind=MEM_READ;req.request.addr=a;req.request.size=3;
    req.request.id=16'h7250;req_valid=1;
    #1;ck(req_ready,"DEMAND_ADMISSION");
    step();req_valid=0;
  endtask
  task automatic lower(input logic [63:0] a,input bit write);
    #1;
    ck(mem_valid&&mreq.request.addr==a&&mreq.request.kind==(write?MEM_WRITE:MEM_READ),
       "LOWER_OWNER_REQUEST");
    if(write)ck(mreq.request.wdata==word(a)&&mreq.request.wstrb==8'hff,"STORE_BYTES");
    mrsp='0;mrsp.token=mreq.token;mrsp.response.rdata=word(a);
    mem_ready=1;step();mem_ready=0;
    ck(mr_ready,"LOWER_RESPONSE_OWNER");
  endtask
  task automatic response_at(input logic[63:0] a);
    #1;
    ck(rsp_valid&&rsp.token==1&&rsp.response.id==16'h7250&&rsp.response.rdata==word(a)&&!rsp.response.error,
      "DEMAND_VALUE_ID");
    step();
    #1;ck(!rsp_valid,"DUPLICATE_DEMAND");
  endtask
  task automatic send_mem;
    mr_valid=1; #1;ck(mr_ready,"LOWER_RESPONSE_HANDSHAKE"); step();mr_valid=0;
  endtask
  task automatic demand(input logic [63:0] a,input bit miss);
    drive_load(a);
    #1;
    if(miss)begin
      ck(!rsp_valid&&mem_valid,"EXPECTED_PHYSICAL_MISS");
      lower(a,0);send_mem();
    end else ck(!mem_valid&&rsp_valid,"EXPECTED_HIT_WITHOUT_LOWER");
    response_at(a);
  endtask
  task automatic offer(input logic [63:0] a,input bit expect_accept,input string name);
    addr=a;data=word(a);version=current_version;fill=1;
    #1;
    ck(accepted==expect_accept&&rejected==!expect_accept,name);
    step();fill=0;
  endtask
  initial begin
    req='0;mrsp='0;step();
    // Paired demand-only control and one genuine replacement-only miss.
    cold();demand(A,1);demand(A,0);
    cold();demand(A,1);offer(B,1,"CONFLICT_PREFETCH_ACCEPT");demand(B,0);demand(A,1);demand(A,0);
    $display("CPU15_CACHE_FILL_CASE replacement_eviction=1 extra_physical_miss=1");
    // Same bank, different row: normal fill wins without poisoning the demand bytes.
    cold();drive_load(A);lower(A,0);mr_valid=1;offer(C,0,"NORMAL_BANK_PRIORITY");
    mr_valid=0;response_at(A);demand(A,0);demand(C,1);
    // Different bank: both genuine writes can complete on the same edge.
    cold();drive_load(A);lower(A,0);mr_valid=1;offer(D,1,"DIFFERENT_BANK_CONCURRENCY");
    mr_valid=0;response_at(A);demand(D,0);
    $display("CPU15_CACHE_FILL_CASE same_bank_rejected=1 different_bank_accepted=1");
    // Local boundary late prefetch: lower demand is physically outstanding.
    cold();drive_load(A);lower(A,0);offer(A,1,"LATE_PREFETCH");
    #1;ck(!rsp_valid,"LATE_PREFETCH_COMPLETED_DEMAND");
    send_mem();response_at(A);demand(A,0);
    $display("CPU15_CACHE_FILL_CASE outstanding_demand_then_accepted_prefetch=1");
    // A store offer suppresses a current-version fill, even at an unrelated word.
    cold();req='0;req.token=1;req.request.kind=MEM_WRITE;req.request.addr=D;req.request.id=16'h7250;
    req.request.size=3;req.request.wdata=word(D);req.request.wstrb=8'hff;req_valid=1;
    #1;ck(req_ready,"STORE_ADMISSION");offer(B,0,"STORE_OVERLAP");
    req_valid=0;ck(current_version==1,"STORE_VERSION");
    lower(D,1);send_mem();response_at(D);demand(B,1);
    $display("CPU15_CACHE_FILL_CASE unrelated_write_overlap_rejected=1");
    $display("CPU15_CACHE_FILL_PASS ports=%0d independent_checks=%0d",PORTS,checks);$finish;
  end
  initial begin #10000;$fatal(1,"CPU15_CACHE_FILL_TIMEOUT");end
endmodule
