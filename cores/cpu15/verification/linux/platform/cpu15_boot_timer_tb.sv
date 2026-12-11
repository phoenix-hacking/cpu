`timescale 1ns/1ps
module cpu15_boot_timer_tb;
  import cpu05_pkg::*;
  localparam logic [63:0] CMP0 = 64'h0200_4000;
  localparam logic [63:0] CMP1 = 64'h0200_4008;
  localparam logic [63:0] TIMER = 64'h0200_bff8;
  logic clk, rst_n, req_valid, req_ready, rsp_valid, rsp_ready;
  mem_req_t req;
  mem_rsp_t rsp;
  logic [63:0] now_time;
  logic [1:0] irq;
  int checks;
  cpu15_boot_timer dut(.clk_i(clk), .rst_ni(rst_n), .req_valid_i(req_valid), .req_ready_o(req_ready),
    .req_i(req), .rsp_valid_o(rsp_valid), .rsp_ready_i(rsp_ready), .rsp_o(rsp),
    .time_o(now_time), .mtip_o(irq));
  initial begin clk=0; forever #5 clk=~clk; end
  task automatic check(input bit condition, input string why);
    if (!condition) $fatal(1,"%s",why);
    checks++;
  endtask
  task automatic access(input mem_kind_t kind, input logic [63:0] addr, input logic [2:0] size,
                        input logic [63:0] data, input logic [7:0] mask,
                        input logic instruction, error_expected, input logic [63:0] expected,
                        input int hold_cycles);
    mem_rsp_t snapshot;
    logic [15:0] tag;
    tag=16'(checks+32);
    @(negedge clk);
    check(req_ready,"timer request blocked with no response in flight");
    req='{addr:addr,wdata:data,wstrb:mask,size:size,kind:kind,amo:0,instruction:instruction,id:tag};
    req_valid=1;
    @(negedge clk);
    req_valid=0;
    check(rsp_valid && rsp.id==tag && rsp.error==error_expected && !rsp.sc_success,"timer response status or tag");
    check(rsp.rdata==expected,"timer response data");
    snapshot=rsp;
    repeat(hold_cycles) begin
      @(negedge clk);
      check(rsp_valid && rsp==snapshot && !req_ready,"held timer response changed");
    end
    rsp_ready=1;
    @(negedge clk);
    rsp_ready=0;
    check(!rsp_valid,"timer response duplicated after handshake");
  endtask
  initial begin
    checks=0;
    rst_n=0; req_valid=0; rsp_ready=0; req='0;
    repeat(3) @(negedge clk);
    check(now_time==0 && irq==0,"reset MTIME, compares, or interrupts");
    rst_n=1;
    access(MEM_READ,CMP0,3,0,0,0,0,'1,2);
    access(MEM_READ,CMP1,3,0,0,0,0,'1,0);
    access(MEM_WRITE,CMP0,3,64'd50,8'hff,0,0,0,0);
    access(MEM_WRITE,CMP1,3,64'd100,8'hff,0,0,0,0);
    check(irq==0,"compare interrupted early");
    access(MEM_WRITE,TIMER,3,64'd48,8'hff,0,0,0,0);
    check(now_time==49 && irq==0,"write restarts time and remains below compare");
    @(negedge clk);
    check(now_time==50 && irq==2'b01,"only hart 0 interrupts at its exact compare");
    access(MEM_WRITE,CMP0,3,'1,8'hff,0,0,0,0);
    check(irq==0,"reprogramming hart 0 clears its interrupt");
    access(MEM_WRITE,TIMER,3,64'd100,8'hff,0,0,0,1);
    check(irq==2'b10,"only hart 1 interrupts at its compare");
    access(MEM_WRITE,CMP1+4,2,64'h1_0000_0000,8'hf0,0,0,0,0);
    check(irq==0,"high-word update must clear hart 1 IRQ");
    access(MEM_READ,CMP1,3,0,0,0,0,64'h1_0000_0064,3);
    access(MEM_WRITE,CMP1,2,64'h0000_aa00,8'h02,0,0,0,0);
    access(MEM_READ,CMP1+4,2,0,0,0,0,64'h1_0000_aa64,0);
    access(MEM_WRITE,CMP1,2,0,8'hf0,0,1,0,0);
    access(MEM_WRITE,CMP1,3,0,8'hff,1,1,0,0);
    access(MEM_READ,CMP1,3,0,0,1,1,0,0);
    access(MEM_AMO,CMP1,3,0,8'hff,0,1,0,0);
    access(MEM_READ,CMP1+1,2,0,0,0,1,0,0);
    access(MEM_WRITE,64'h0200_0000,2,1,8'h0f,0,1,0,0);
    access(MEM_READ,CMP1,3,0,0,0,0,64'h1_0000_aa64,0);
    check(irq==0,"illegal accesses disturbed compare state");
    $display("CHECKED CPU15_BOOT_TIMER checks=%0d",checks);
    $finish;
  end
  initial begin #5000; $fatal(1,"timer watchdog"); end
endmodule
