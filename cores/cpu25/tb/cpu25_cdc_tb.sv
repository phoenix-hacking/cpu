`timescale 1ns/1ps
module cpu25_cdc_tb;
  bit wclk,rclk,wrst_n,rrst_n,wvalid,rready,freeze_tx,freeze_rx;
  logic wready,rvalid;
  logic [31:0] wdata,rdata;
  int src=3,dst=5,sent,received,full,empty,held,order;
  bit [31:0] expected[1024];
  cpu25_async_fifo #(.W(32)) dut(.*);
  initial begin
    if(!$value$plusargs("SRC=%d",src) || !$value$plusargs("DST=%d",dst) ||
       !$value$plusargs("ORDER=%d",order)) $fatal(1,"PARAMETERS");
    if(src<1 || dst<1) $fatal(1,"CLOCK_PERIOD");
    fork
      forever begin #(src);if(!freeze_tx) wclk=~wclk;end
      forever begin #(dst);if(!freeze_rx) rclk=~rclk;end
    join_none
    #100;
    if(order==0) wrst_n=1;else rrst_n=1;
    #140;
    wrst_n=1;rrst_n=1;
    wait(received>=64);
    @(negedge rclk);freeze_rx=1;#700;freeze_rx=0;
    wait(received>=320);
    @(negedge wclk);freeze_tx=1;#700;freeze_tx=0;
    wait(received==1024);
    repeat(10) @(negedge rclk);
    if(sent!=1024 || rvalid || !wready || full==0 || empty==0 || held==0)
      $fatal(1,"CDC_COVERAGE");
    $display("CELL V009.%0d.%0d.%0d",src,dst,order);
    $display("FIFO_PASS src=%0d dst=%0d order=%0d words=%0d full=%0d empty=%0d held=%0d",src,dst,order,received,full,empty,held);
    $finish;
  end
  initial begin #500000; $fatal(1,"CDC_DEADLINE"); end
  always @(negedge wclk) begin
    wvalid=wrst_n && sent<1024;
    wdata=32'h5a63e1ab+sent*712597;
  end
  int phase;
  always @(negedge rclk) begin
    phase++;
    rready=rrst_n && (phase%7<4);
  end
  always @(posedge wclk) if(wrst_n) begin
    if(wvalid && !wready) full++;
    if(wvalid && wready) begin
      if(sent-received>=4) $fatal(1,"OVERWRITE");
      expected[sent]=wdata;sent++;
    end
  end
  always @(posedge rclk) if(rrst_n) begin
    if(!rvalid) empty++;
    if(rvalid && !rready) held++;
    if(rvalid && rready) begin
      if(sent<=received || rdata!==expected[received]) $fatal(1,"CDC_DATA");
      received++;
    end
  end
endmodule
