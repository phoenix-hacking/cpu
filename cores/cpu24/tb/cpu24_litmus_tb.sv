`timescale 1ns/1ps
// Check the ISA results independently of the fabric monitor. This test
// permits every fenced SB result except (0,0) and permits SC retries.
module cpu24_litmus_tb;
  import cpu05_pkg::*;
  localparam int T=4;
  bit clk,rst_n;
  always #5 clk=~clk;
  int cycle,quiet,records[8],total,retries,atomic_ops,remote;
  logic [63:0] rom[32],bus[4];
  logic [20:0] index[4];
  logic [23:0] irq[4];
  logic [1:0][63:0] satp[4],scratch[4];
  retire_t [7:0] trace[4];
  cpu22_pkg::event_t ev[4];
  cpu22_pkg::counters_t pmu[4];
  logic idle,fault,ready,finished,rejected;
  logic [15:0] generation;
  logic [31:0] moves;
  logic [7:0] halted;
  bit [7:0] word_tickets,double_tickets,passed,failed,got_flag,got_sb,sb,mp,done,identity;
  int fences[8];
  `include "tb/dram.svh"
  for(genvar t=0;t<T;t++) begin: ports
    assign bus[t]=rom[index[t][4:0]];
    assign irq[t]='0;
  end
  logic [T-1:0] step,sleep_req,isolated,off;
  cpu17_pkg::response_t dma_return;
  logic dma_accept,dma_valid;
  always_comb begin
    for(int t=0;t<T;t++) step[t]=(t<T/2) || cycle%2==0;
  end
  cpu24_cluster #(.T(4)) dut(.step_i(step),.sleep_i(sleep_req),
    .isolated_o(isolated),.off_o(off),.dma_busy_i(1'b0),.dma_valid_i(1'b0),
    .dma_ready_o(dma_accept),.dma_i('0),.dma_rsp_valid_o(dma_valid),.dma_rsp_o(dma_return),.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),
    .irq_i(irq),.index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),
    .trace_o(trace),.satp_o(satp),.scratch_o(scratch),.manage_i(1'b0),.restart_i(1'b0),
    .remove_i(1'b0),.readonly_i(1'b0),.page_i('0),.dest_i('0),.manage_ready_o(ready),
    .done_o(finished),.reject_o(rejected),.generation_o(generation),.moves_o(moves),
    .idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));
  task automatic observe(int h,retire_t r);
    int x;
    x=int'(r.rd_data);
    if(done[h] || r.order!=64'(records[h]) || r.trap || r.interrupt_taken ||
       r.privilege!=PRIV_M || r.pc<64'h80000000 || r.pc>=64'h80000098 ||
       r.insn!=rom[r.pc[7:3]][r.pc[2]*32+:32])
      $fatal(1,"RETIRE h=%0d pc=%h insn=%h trap=%b",h,r.pc,r.insn,r.trap);
    case(r.insn)
      32'hf1402573: identity[h]=r.rd_write && r.rd_data==64'(h);
      32'h0663b5af: begin
        if(!r.rd_write || r.rd_data>=8 || double_tickets[x]) $fatal(1,"ADD_D");
        double_tickets[x]=1;
      end
      32'h1bc3b62f: begin
        if(!r.rd_write || passed[h]) $fatal(1,"SC_RETRY");
        if(x==0) passed[h]=1;else retries++;
      end
      32'h19c3b6af: begin
        if(!passed[h] || !r.rd_write || x==0) $fatal(1,"SC_REPEAT");
        failed[h]=1;
      end
      32'h0663a72f: begin
        if(!r.rd_write || r.rd_data>=8 || word_tickets[x]) $fatal(1,"ADD_W");
        word_tickets[x]=1;
      end
      32'h0330000f: fences[h]++;
      32'h0004b783: begin
        if(!r.rd_write || r.rd_data>1 || fences[h]!=1) $fatal(1,"SB_READ");
        got_sb[h]=1;sb[h]=r.rd_data[0];
      end
      32'h0a64392f: if(!r.rd_write || r.rd_data!=0) $fatal(1,"RELEASE");
      32'h0403b9af: begin
        if(!r.rd_write || r.rd_data>1) $fatal(1,"ACQUIRE");
        got_flag[h]=r.rd_data[0];
      end
      32'h0104b803: begin
        if(!got_flag[h] || !r.rd_write || r.rd_data!=(64'd256+(64'(h)^64'd4))) $fatal(1,"MP h=%0d data=%h",h,r.rd_data);
        mp[h]=1;
      end
      32'h10500073: begin
        if(fences[h]!=2 || !mp[h]) $fatal(1,"EARLY_WFI");
        done[h]=1;
      end
      default: ;
    endcase
    records[h]++;total++;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int d=0;d<T;d++) begin
      for(int l=0;l<8;l++) if(trace[d][l].valid) observe(2*d+l/4,trace[d][l]);
      if(ev[d].valid) begin
        if(d!=int'(ev[d].pkt.src)) remote++;
        if(ev[d].pkt.req.payload.kind==MEM_AMO) atomic_ops++;
      end
    end
    if(fault || cycle>50000) $fatal(1,"TIMEOUT done=%h",done);
    if(&halted && idle) quiet++;else quiet=0;
    if(quiet==8) begin
      if(!(&word_tickets && &double_tickets && &passed && &failed && &identity && &done && &got_sb)
         || remote==0 || atomic_ops<32) $fatal(1,"LITMUS_DRAIN");
      for(int i=0;i<4;i++) if(!sb[i] && !sb[i+4]) $fatal(1,"FENCED_SB");
      $display("MIXED_LITMUS_PASS harts=8 cycles=%0d records=%0d retries=%0d amos=%0d remote=%0d sb=%0d messages=8",cycle,total,retries,atomic_ops,remote,int'(sb));
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    $readmemh("tb/litmus.hex",rom);
    repeat(5) @(negedge clk);
    rst_n=1;
  end
  initial begin
    sleep_req='0;
    if($test$plusargs("POWER")) begin
      wait(atomic_ops>=2);
      @(negedge clk);
      sleep_req[2]=1;
      wait(off[2]);
      if(!isolated[2]) $fatal(1,"CLAMP");
      repeat(8) @(negedge clk);
      sleep_req[2]=0;
      wait(!isolated[2]);
      $display("WAKE_PASS cycle=%0d",cycle);
    end
  end
endmodule
