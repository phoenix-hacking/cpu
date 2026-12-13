`timescale 1ns/1ps
// A read leaves one prediction waiting. Deliver a failing SC at the first
// legal opportunity, then backpressure both its grant and receipt.
module cpu21_smp_sc_tb;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n;
  always #1 clk=~clk;
  mask_t rx,tx,take,ready;
  msg_t [3:0] inbound,outbound;
  logic valid,reply,failed,idle;
  cpu21_pkg::req_t req;
  cpu21_pkg::rsp_t rsp;
  cpu21_mesh_pkg::pmu_t pmu;
  int ticks,issues;
  cpu21_smp_full_home home(
    .clk_i(clk),.rst_ni(rst_n),.node_i(0),.epoch_i(19),.rotate_i(0),.adaptive_i(1),
    .clear_i(0),.irq_valid_i(0),.irq_ready_o(),.irq_dest_i(0),.irq_mask_i(0),.irq_o(),
    .rx_i(rx),.take_o(take),.in_i(inbound),.tx_o(tx),.ready_i(ready),.out_o(outbound),
    .valid_i(0),.ready_o(),.request_i('0),.valid_o(),.ready_rsp_i(1),.response_o(),
    .word_o(),.rom_i(0),.snoop_o(),.snoop_addr_o(),.fault_o(failed),.idle_o(idle),
    .mem_valid_o(valid),.mem_ready_i(1),.mem_req_o(req),.mem_reply_i(reply),.mem_rsp_i(rsp),.pmu_o(pmu));
  always @(posedge clk) begin
    reply<=rst_n && valid;
    rsp<='0;
    if(!rst_n) issues<=0;
    else if(valid) begin
      if(req.write || req.key.domain!=2'(issues)) $fatal(1,"G21_SC_ISSUE");
      issues<=issues+1;
      rsp.key<=req.key;
    end
    ticks++;
    if(ticks>4000 || (rst_n && failed)) $fatal(1,"G21_SC_FAULT");
  end
  task automatic hold_check();
    if(valid || issues!=1 || pmu.installed!=0 || pmu.canceled!=0 || pmu.late!=0)
      $fatal(1,"G21_SC_OVERLAP");
  endtask
  task automatic access(int tag,bit sc,int delay);
    msg_t response;
    inbound='0;
    inbound[0].hdr.src=sc ? 2 : 1;
    inbound[0].hdr.kind=sc ? WRITE : READ;
    inbound[0].hdr.epoch=19;
    inbound[0].hdr.words=sc ? 2 : 1;
    inbound[0].data[0][11:8]=4'(tag);
    inbound[0].data[0][42]=sc;
    inbound[0].data[0][20]=sc;
    inbound[0].data[0][19:12]=sc ? '1 : '0;
    rx=1;#1ps;
    if(!take[0]) $fatal(1,"G21_SC_ACCEPT");
    @(negedge clk);rx=0;inbound='0;
    while(!tx[3]) @(negedge clk);
    response=outbound[3];
    if(response.hdr.kind!=GRANT || response.data[0][23]!=sc ||
       (sc && response.data[3:1]!=0)) $fatal(1,"G21_SC_RESULT");
    repeat(delay) begin
      if(!tx[3] || outbound[3]!=response) $fatal(1,"G21_SC_HOLD");
      if(sc) hold_check();
      @(negedge clk);
    end
    ready=8;@(negedge clk);ready=0;
    repeat(delay) begin
      if(sc) hold_check();
      @(negedge clk);
    end
    inbound[2]=response;
    inbound[2].hdr.src=response.hdr.dst[3:0];
    inbound[2].hdr.dst=0;
    inbound[2].hdr.kind=ACK;
    inbound[2].hdr.words=1;
    inbound[2].data[3:1]=0;
    inbound[2].data[0][22]=1;
    rx=4;@(negedge clk);rx=0;inbound='0;
  endtask
  initial begin
    for(int tag=0;tag<=7;tag+=7) for(int d=0;d<=1;d++) begin
      rst_n=0;rx=0;ready=0;inbound='0;
      repeat(2) @(negedge clk);rst_n=1;
      access(tag,0,0);
      if(pmu.issued!=1 || pmu.accesses!=1 || idle) $fatal(1,"G21_SC_PRIME");
      access(tag+1,1,d==0 ? 3 : 12);
      while(!idle) @(negedge clk);
      if(issues!=2 || pmu.accesses!=1 || pmu.installed!=1 || failed)
        $fatal(1,"G21_SC_DEBT");
      $display("G21_SC tag=%0d stall=%0d resumed=1",tag,d==0 ? 3 : 12);
    end
    $finish;
  end
endmodule
