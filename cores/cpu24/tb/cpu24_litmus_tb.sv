`timescale 1ns/1ps
// Check the ISA results independently of the fabric monitor. This test
// permits every fenced SB result except (0,0) and permits SC retries.
module cpu24_litmus_tb #(parameter int BIG=2);
  import cpu05_pkg::*;
  localparam int T=4;
  bit clk,rst_n;
  always #5 clk=~clk;
  int cycle,quiet,records[8],total,retries,atomic_ops,remote;
  logic [63:0] rom[512],bus[4];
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
    assign bus[t]=rom[index[t][8:0]];
    assign irq[t]='0;
  end
  logic [T-1:0] step,sleep_req,isolated,off;
  cpu24_pkg::image_t frame,resumed;
  cpu24_pkg::capability_t src,dst;
  logic sp,dp,mready,mreject,restore,transferred;
  logic [6:0] target;
  logic [11:0] pending;
  bit request,take,woke;
  int rate;
  always_comb begin
    for(int t=0;t<T;t++) step[t]=(t<BIG) || (cycle%rate==0);
  end
  bit full_context;
  bit [196:0] observed[8];
  int words;
  task automatic compare_word(cpu22_pkg::event_t e);
    int task_id,idx,base,h;
    logic [63:0] got,expected;
    task_id=int'(e.pkt.req.payload.addr[14:12]);
    idx=int'(e.pkt.req.payload.addr[10:3]);
    h=int'(e.pkt.tile)*2+int'(e.pkt.req.owner.hart);
    base=1024+task_id*256;
    got=e.after_data[e.pkt.req.payload.addr[3]*64+:64];
    if(idx>=197 || observed[task_id][idx] || h!=(task_id^4) ||
       e.failed || e.pkt.req.payload.wstrb!=255) $fatal(1,"FRAME_ID");
    case(idx)
      0: expected=0;
      192: expected=1;
      193: expected=64'(task_id);
      194: expected=64+64'(task_id);
      195: expected=4;
      196: expected=24;
      default: begin
        if(idx<32) expected=64'(base)+64'(idx);
        else if(idx<64) expected=64'(base)+96+64'(idx);
        else expected=64'(base)+64'(idx)-64;
      end
    endcase
    if(got!==expected)
      $fatal(1,"FRAME_WORD h=%d idx=%d expected=%h got=%h",h,idx,expected,got);
    observed[task_id][idx]=1;words++;
  endtask
  bit migrate,send,map_en,finished_dma;
  logic avail,programmed,pause_ack,accel_busy,reset_done,accel_irq,complete;
  cpu24_pkg::command_t descriptor;
  cpu24_pkg::mapping_t mapping;
  cpu24_pkg::completion_t result;

  logic [15:0] gen;
  logic [31:0] reads,writes,macs;
  bit [1:0] supplied;
  cpu24_system #(.T(T),.BIG(BIG)) dut(
    .src_i(7'd0),.dst_i(7'd4),.src_o(src),.dst_o(dst),.source_present_o(sp),.target_present_o(dp),
    .migrate_i(request),.allowed_i(1'b1),.restored_i(take),.required_i(src.profile),
    .saved_i(frame),.task_irq_i(12'h020),.migrate_ready_o(mready),.migrate_reject_o(mreject),
    .restore_o(restore),.transferred_o(transferred),.image_o(resumed),.target_o(target),
    .pending_o(pending),.submit_i(send),.command_i(descriptor),
    .ready_o(avail),.map_valid_i(map_en),.map_i(mapping),.map_ready_o(programmed),
    .map_generation_o(gen),.pause_i(1'b0),.abort_i(1'b0),.reset_i(1'b0),.irq_enable_i(1'b1),
    .consume_i(complete),.paused_o(pause_ack),.busy_o(accel_busy),.reset_done_o(reset_done),
    .irq_o(accel_irq),.complete_o(complete),.completion_o(result),.reads_o(reads),.writes_o(writes),
    .macs_o(macs),.step_i(step),.sleep_i(sleep_req),
    .isolated_o(isolated),.off_o(off),.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),
    .irq_i(irq),.index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),
    .trace_o(trace),.satp_o(satp),.scratch_o(scratch),.manage_i(1'b0),.restart_i(1'b0),
    .remove_i(1'b0),.readonly_i(1'b0),.page_i('0),.dest_i('0),.manage_ready_o(ready),
    .done_o(finished),.reject_o(rejected),.generation_o(generation),.moves_o(moves),
    .idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));
  task automatic observe(int h,retire_t r);
    int x;
    x=int'(r.rd_data);
    if(migrate) begin
      if(done[h] || r.order!=64'(records[h]) || r.trap || r.interrupt_taken ||
         r.insn!=rom[r.pc[11:3]][r.pc[2]*32+:32])
        $fatal(1,"MIGRATE h=%0d pc=%h trap=%b code=%h insn=%h",h,r.pc,r.trap,r.cause,r.insn);
      if($test$plusargs("TRACE") && h==0) $display("PC %h insn=%h rd=%h",r.pc,r.insn,r.rd_data);
      if(r.insn==32'h10500073) begin
        if(scratch[h/2][h%2]!=64'd256+(64'(h)^64'd4)) $fatal(1,"STATE");
        done[h]=1;
      end
      records[h]++;total++;
      return;
    end
    if(done[h] || r.order!=64'(records[h]) || r.trap || r.interrupt_taken ||
       r.privilege!=PRIV_M || r.pc<64'h80000000 || r.pc>=64'h80000098 ||
       r.insn!=rom[r.pc[11:3]][r.pc[2]*32+:32])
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
        if(full_context && ev[d].write && ev[d].pkt.req.payload.addr[11])
          compare_word(ev[d]);
        if(ev[d].write && ev[d].pkt.req.payload.addr==64'h80020000) supplied[0]=1;
        if(ev[d].write && ev[d].pkt.req.payload.addr==64'h80020400) supplied[1]=1;
        if(d!=int'(ev[d].pkt.src)) remote++;
        if(ev[d].pkt.req.payload.kind==MEM_AMO) atomic_ops++;
      end
    end
    if(complete) begin
      if(!accel_irq || finished_dma || result.status!=cpu24_pkg::OK || result.visible!=4 ||
         reads!=8 || writes!=4 || macs!=8) $fatal(1,"DMA");
      finished_dma=1;
    end
    if(fault || cycle>300000) $fatal(1,"TIMEOUT done=%h",done);
    if(&halted && idle) quiet++;else quiet=0;
    if(quiet==8 && $test$plusargs("POWER") && !woke) $fatal(1,"MISSING_WAKE");
    if(quiet==8 && full_context) begin
      if(!(&done) || words!=8*197) $fatal(1,"SNAPSHOT_COUNT");
      $display("CONTEXT_PASS cycles=%0d tasks=8 words=%0d retired=%0d",cycle,words,total);
      $finish;
    end else if(quiet==8 && migrate) begin
      if(!(&done) || !finished_dma) $fatal(1,"HANDOFF");
      $display("HANDOFF_PASS cycles=%0d retired=%0d tasks=8 vstart=1 dma_reads=%0d writes=%0d macs=%0d",cycle,total,reads,writes,macs);
      $finish;
    end else if(quiet==8) begin
      if(!(&word_tickets && &double_tickets && &passed && &failed && &identity && &done && &got_sb)
         || remote==0 || atomic_ops<32) $fatal(1,"LITMUS_DRAIN");
      for(int i=0;i<4;i++) if(!sb[i] && !sb[i+4]) $fatal(1,"FENCED_SB");
      $display("MIXED_LITMUS_PASS harts=8 cycles=%0d records=%0d retries=%0d amos=%0d remote=%0d sb=%0d messages=8",cycle,total,retries,atomic_ops,remote,int'(sb));
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    if(!$value$plusargs("RATE=%d",rate)) rate=2;
    if(rate<1 || rate>8) $fatal(1,"RATE");
    $display("POOL big=%0d little=%0d divisor=%0d",BIG,T-BIG,rate);
    full_context=$test$plusargs("CONTEXT");
    migrate=$test$plusargs("MIGRATE") || full_context;
    if(full_context) $readmemh("tb/context.hex",rom);
    else
    if(migrate) $readmemh("tb/migrate.hex",rom);
    else $readmemh("tb/litmus.hex",rom);
    repeat(5) @(negedge clk);
    rst_n=1;
    if(migrate && !full_context) begin
      mapping='{2'd0,18'd0,10'd8,4'h1,4'h2};
      map_en=1;
      @(negedge clk);
      map_en=0;
      wait(&supplied);
      @(negedge clk);
      if(!avail || gen!=1) $fatal(1,"SUBMIT");
      descriptor='{0,1,1,0,1024,4096,2,2,2,2,2,8,0};
      send=1;
      @(negedge clk);send=0;
    end
  end
  initial begin
    sleep_req='0;
    if($test$plusargs("POWER")) begin
      if($test$plusargs("MIGRATE")) wait(accel_busy && reads>0);
      else wait(atomic_ops>=2);
      @(negedge clk);
      sleep_req='1;
      wait(&off);
      if(!(&isolated) || accel_busy || !sp || !dp || src.profile!=dst.profile) $fatal(1,"CLAMP");
      @(negedge clk);
      if(!mready) $fatal(1,"SCHEDULER_BUSY");
      frame.x[20]=37;frame.f[12]=64'h400921fb54442d18;frame.v[31][255]=1;
      frame.vstart=1;frame.vl=4;frame.pc=64'h80001000;
      request=1;
      @(negedge clk);
      request=0;
      repeat(4) begin
        if(!restore || mreject || target!=4 || resumed!=frame) $fatal(1,"TRANSFER");
        @(negedge clk);
      end
      take=1;
      @(negedge clk);
      if(!transferred || pending!=12'h020) $fatal(1,"TRANSFER_DONE");
      take=0;
      sleep_req=0;
      wait(isolated==0);
      woke=1;
      $display("WAKE_PASS cycle=%0d",cycle);
    end
  end
endmodule
