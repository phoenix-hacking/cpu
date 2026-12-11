`timescale 1ns/1ps
module cpu15_boot_console_irq_tb;
  import cpu05_pkg::*;
  localparam logic[63:0] UART=64'h10000000,PLIC=64'h0c000000,IP=PLIC+64'h1000,
    ENABLE_M0=PLIC+64'h2000,ENABLE_S1=PLIC+64'h2180,CLAIM_M0=PLIC+64'h200004,
    THRESHOLD_S1=PLIC+64'h203000,CLAIM_S1=THRESHOLD_S1+4;
  logic clk,rst_n,req_valid,req_ready,rsp_valid,rsp_ready,rx_valid,rx_ready,tx_valid,tx_ready,ext_irq;
  logic [7:0] rx_data,tx_data;
  logic [1:0] meip,seip;
  mem_req_t req;
  mem_rsp_t rsp;
  logic bypass_req,bypass_rsp,bypass_ready;
  mem_req_t out_req;
  mem_rsp_t out_rsp;
  int checks;
  initial begin clk=0;forever #5 clk=~clk;end
  cpu15_boot_console_irq dut(.clk_i(clk),.rst_ni(rst_n),.req_i(req),.req_valid_i(req_valid),.req_ready_o(req_ready),
    .rsp_o(rsp),.rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),
    .other_req_valid_o(bypass_req),.other_req_ready_i(!bypass_rsp),.other_req_o(out_req),
    .other_rsp_valid_i(bypass_rsp),.other_rsp_ready_o(bypass_ready),.other_rsp_i(out_rsp),
    .rx_valid_i(rx_valid),.rx_ready_o(rx_ready),.rx_data_i(rx_data),.tx_valid_o(tx_valid),
    .tx_ready_i(tx_ready),.tx_data_o(tx_data),.external_irq_i(ext_irq),.meip_o(meip),.seip_o(seip));
  always_ff @(posedge clk)begin
    if(!rst_n)begin bypass_rsp<=0;out_rsp<='0;end
    else if(bypass_rsp&&bypass_ready)bypass_rsp<=0;
    else if(bypass_req&&!bypass_rsp)begin
      if(out_req.addr!=64'h80000000)$fatal(1,"bad bypass route");
      bypass_rsp<=1;
      out_rsp<='{id:out_req.id,rdata:64'h12345678,error:0,sc_success:0};
    end
  end
  task automatic check(input bit ok,input string why);
    if(!ok)$fatal(1,"%s",why);
    checks++;
  endtask
  task automatic transact(input logic[63:0] addr,input int size,input mem_kind_t kind,
      input logic[63:0] data,input bit instruction,error_expected,input logic[63:0] expected);
    logic[15:0] tag;
    logic[7:0] mask;
    logic[63:0] value_mask;
    mem_rsp_t first;
    mask=8'(((1<<(1<<size))-1)<<addr[2:0]);
    value_mask=(size==3)?'1:((64'd1<<(8<<size))-1);
    tag=16'(checks+100);
    @(negedge clk);
    req='{addr:addr,wdata:(data<<(8*addr[2:0])),wstrb:kind==MEM_WRITE?mask:8'b0,size:3'(size),
      kind:kind,amo:0,instruction:instruction,id:tag};
    req_valid=1;
    do @(posedge clk);while(!req_ready);
    @(negedge clk);req_valid=0;
    while(!rsp_valid)@(negedge clk);
    check(rsp.id==tag&&rsp.error==error_expected&&!rsp.sc_success,"response tag or status");
    check(((rsp.rdata>>(8*addr[2:0]))&value_mask)==expected,$sformatf("read data addr=%h actual=%h expected=%h",addr,(rsp.rdata>>(8*addr[2:0]))&value_mask,expected));
    first=rsp;
    repeat(2)begin @(negedge clk);check(rsp_valid&&rsp==first&&!req_ready,"held response");end
    rsp_ready=1;@(negedge clk);rsp_ready=0;
    check(!rsp_valid,"response duplicate");
  endtask
  task automatic wr(input logic[63:0] addr,input int size,input logic[63:0] data);
    transact(addr,size,MEM_WRITE,data,0,0,0);
  endtask
  task automatic rd(input logic[63:0] addr,input int size,input logic[63:0] value);
    transact(addr,size,MEM_READ,0,0,0,value);
  endtask
  initial begin
    checks=0;rst_n=0;req_valid=0;rsp_ready=0;req='0;rx_valid=0;rx_data=0;tx_ready=0;ext_irq=0;
    repeat(4) @(negedge clk);
    rst_n=1;
    wr(UART+3,0,64'h80);wr(UART,0,13);wr(UART+1,0,1);rd(UART,0,13);rd(UART+1,0,1);
    check(!tx_valid,"divisor write drove TX");
    wr(UART+3,0,3);wr(UART+1,0,1);
    wr(PLIC+40,2,3);wr(PLIC+4,2,3);
    wr(ENABLE_S1,2,64'h402);wr(ENABLE_M0,2,64'h400);wr(THRESHOLD_S1,2,3);
    @(negedge clk);rx_valid=1;rx_data=8'ha6;ext_irq=1;
    @(negedge clk);rx_valid=0;
    repeat(2) @(negedge clk);
    rd(IP,2,64'h402);check(meip==2'b01&&seip==0,"threshold and context route");
    wr(THRESHOLD_S1,2,0);
    check(seip==2'b10,"hart 1 supervisor route");
    rd(CLAIM_S1,2,1);
    ext_irq=0;
    transact(CLAIM_M0,2,MEM_READ,0,1,1,0);
    check(meip==2'b01,"instruction claim consumed UART source");
    rd(CLAIM_M0,2,10);
    check(meip==0&&seip==0,"claim did not suppress source globally");
    wr(CLAIM_S1,2,10);
    rd(CLAIM_S1,2,0);
    rd(UART+2,0,4);rd(UART+5,0,64'h61);rd(UART,0,64'ha6);rd(UART+2,0,1);
    wr(CLAIM_M0,2,10);
    wr(CLAIM_S1,2,1);
    rd(IP,2,0);
    wr(UART+1,0,2);
    check(meip==2'b01&&seip==2'b10,"THRE output");
    rd(CLAIM_S1,2,10);rd(UART+2,0,2);wr(CLAIM_S1,2,10);
    rd(UART+2,0,1);check(meip==0&&seip==0,"THRE acknowledge and release");
    wr(UART,0,64'h42);
    repeat(3)begin @(negedge clk);check(tx_valid&&tx_data==8'h42,"TX holds data");end
    tx_ready=1;@(negedge clk);tx_ready=0;check(!tx_valid,"TX did not drain");
    rd(UART+2,0,2);
    rd(64'h80000000,3,64'h12345678);
    $display("CHECKED CPU15_BOOT_CONSOLE_IRQ checks=%0d",checks);
    $finish;
  end
  initial begin #10000;$fatal(1,"console/PLIC watchdog");end
endmodule
