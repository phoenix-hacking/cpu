`timescale 1ns/1ps
module cpu15_boot_timer_route_tb;
  import cpu05_pkg::*;
  logic clk, rst_n, mem_req_valid, mem_req_ready, mem_rsp_valid, mem_rsp_ready;
  logic other_req_valid, other_rsp_valid, other_rsp_ready;
  logic [1:0] req_valid, req_ready, rsp_valid, rsp_ready, msip, mtip;
  logic [63:0] time_counter;
  int checks, fabric_external_reqs, other_reqs;
  mem_req_t req[2], mem_req, other_req;
  mem_rsp_t rsp[2], mem_rsp, other_rsp;
  initial begin clk=0; forever #5 clk=~clk; end
  cpu06_fabric #(.L1_LINES(4), .L2_LINES(8)) fabric (
    .clk_i(clk), .rst_ni(rst_n), .req_valid_i(req_valid), .req_ready_o(req_ready), .req_i(req),
    .rsp_valid_o(rsp_valid), .rsp_ready_i(rsp_ready), .rsp_o(rsp),
    .reservation_clear_i(2'b0), .quiesce_i(2'b0), .quiesce_done_o(), .quiesce_error_o(),
    .snoop_pause_i(2'b0), .dma_req_valid_i(1'b0), .dma_req_ready_o(), .dma_req_i('0),
    .dma_rsp_valid_o(), .dma_rsp_ready_i(1'b1), .dma_rsp_o(), .msip_o(msip),
    .mem_req_valid_o(mem_req_valid), .mem_req_ready_i(mem_req_ready), .mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid), .mem_rsp_ready_o(mem_rsp_ready), .mem_rsp_i(mem_rsp),
    .event_o(), .cache_o(), .l2_hits_o(), .l2_misses_o(), .l2_writebacks_o()
  );
  cpu15_boot_timer_route route (
    .clk_i(clk), .rst_ni(rst_n), .req_valid_i(mem_req_valid), .req_ready_o(mem_req_ready), .req_i(mem_req),
    .rsp_valid_o(mem_rsp_valid), .rsp_ready_i(mem_rsp_ready), .rsp_o(mem_rsp),
    .other_req_valid_o(other_req_valid), .other_req_ready_i(!other_rsp_valid), .other_req_o(other_req),
    .other_rsp_valid_i(other_rsp_valid), .other_rsp_ready_o(other_rsp_ready), .other_rsp_i(other_rsp),
    .time_o(time_counter), .mtip_o(mtip)
  );
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      fabric_external_reqs<=0; other_reqs<=0; other_rsp_valid<=0; other_rsp<='0;
    end else begin
      if(mem_req_valid && mem_req_ready) fabric_external_reqs<=fabric_external_reqs+1;
      if(other_rsp_valid && other_rsp_ready) other_rsp_valid<=0;
      if(other_req_valid && !other_rsp_valid) begin
        other_reqs<=other_reqs+1; other_rsp_valid<=1;
        if(other_req.addr!=64'h1000 || !other_req.instruction || other_req.kind!=MEM_READ)
          $fatal(1,"unexpected bypass request");
        other_rsp <= '{id:other_req.id,error:0,sc_success:0,rdata:64'h1122_3344_5566_7788};
      end
    end
  end
  task automatic check(input bit condition,input string why);
    if(!condition) $fatal(1,"%s",why);
    checks++;
  endtask
  task automatic access(input int hart,input logic [63:0] addr,input logic [2:0] size,
                        input mem_kind_t kind,input logic [63:0] data,input logic [7:0] mask,
                        input bit is_insn,err,input logic [63:0] value);
    mem_rsp_t captured;
    logic [15:0] tag;
    tag = 16'(100 + checks);
    @(negedge clk);
    req[hart]='{addr:addr,wdata:data,wstrb:mask,size:size,kind:kind,amo:0,instruction:is_insn,id:tag};
    req_valid[hart]=1;
    do @(posedge clk); while (!req_ready[hart]);
    @(negedge clk); req_valid[hart]=0;
    do @(negedge clk); while (!rsp_valid[hart]);
    captured=rsp[hart];
    check(rsp_valid[1-hart]==0 && captured.id==tag && captured.error==err && !captured.sc_success,"fabric response owner or status");
    if(kind==MEM_READ) check(captured.rdata==value,"fabric response data");
    repeat(2) begin
      @(negedge clk);
      check(rsp_valid[hart] && rsp[hart]==captured,"fabric response not held");
    end
    rsp_ready[hart]=1;
    @(negedge clk); rsp_ready[hart]=0;
    check(!rsp_valid[hart],"fabric response duplicated");
  endtask
  initial begin
    checks=0; rst_n=0; req_valid=0; rsp_ready=0; req='{default:'0};
    repeat(3) @(negedge clk);
    rst_n=1;
    check(msip==0 && mtip==0 && time_counter==0,"reset state");
    access(0,64'h0200_0004,2,MEM_WRITE,64'h1_0000_0000,8'hf0,0,0,0);
    check(msip==2'b10 && mtip==0 && fabric_external_reqs==0,"MSIP must stay fabric-owned");
    access(1,64'h0200_4000,3,MEM_WRITE,0,8'hff,0,0,0);
    check(msip==2'b10 && mtip==2'b01 && fabric_external_reqs==1,"cross-hart compare 0 routing");
    access(0,64'h0200_4008,3,MEM_WRITE,0,8'hff,0,0,0);
    check(msip==2'b10 && mtip==2'b11 && fabric_external_reqs==2,"cross-hart compare 1 routing");
    access(1,64'h0200_4000,3,MEM_READ,0,0,1,1,0);
    check(mtip==2'b11 && other_reqs==0,"timer instruction read must fail and never bypass");
    access(1,64'h1000,3,MEM_READ,0,0,1,0,64'h1122_3344_5566_7788);
    check(other_reqs==1 && fabric_external_reqs==4,"non-timer ROM request bypass");
    access(0,64'h0200_4000,3,MEM_WRITE,'1,8'hff,0,0,0);
    check(msip==2'b10 && mtip==2'b10,"reprogram compare without altering MSIP");
    access(1,64'h0200_0004,2,MEM_WRITE,0,8'hf0,0,0,0);
    check(msip==0 && mtip==2'b10 && fabric_external_reqs==5 && other_reqs==1,"MSIP clear and separate ownership");
    $display("CHECKED CPU15_BOOT_TIMER_ROUTE checks=%0d",checks);
    $finish;
  end
  initial begin #10000; $fatal(1,"fabric/timer route watchdog"); end
endmodule
