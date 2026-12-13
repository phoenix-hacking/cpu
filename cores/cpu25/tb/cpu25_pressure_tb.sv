`timescale 1ns/1ps
// Contend on all four homes at once. Precisely two slots per channel
// make full-window cases reachable even for the one-operation home FSM.
module cpu25_pressure_tb #(parameter int SLOW=12);
  import cpu05_pkg::*;
  bit clk,io_clk,rst_n;
  always #5 clk=~clk;
  always #3 io_clk=~io_clk;
  `include "tb/dram.svh"
  cpu25_pkg::control_t ctl[6];
  cpu25_pkg::health_t health[6];
  cpu25_pkg::tiers_t tiers;
  cpu17_pkg::request_t q[8];
  cpu17_pkg::response_t r[8];
  cpu22_pkg::event_t ev[4];
  cpu22_pkg::counters_t pmu[4];
  bit [7:0] offer,take;
  logic [7:0] ready,valid,snoop,shoot;
  logic [15:0] gen;
  logic [31:0] moves;
  logic [63:0] address;
  logic allowed,done,rejected,stop,idle,fault;
  bit [63:0] model[bit [19:0]],expected[8];
  bit [7:0] live,linear;
  int ticks,grants,replies,dirty,blocked,begin_time,phase_start[2],cost[2],full_wb;
  cpu25_numa #(.T(8),.DEPTH(2),.LATENCY(9),.WIDTH(256),.EXTRA(SLOW),.GAP(SLOW/3)) dut(
    .clk,.rst_n,.io_clk,.ctl_i(ctl),.health_o(health),.tiers_o(tiers),
    .valid_i(offer),.ready_o(ready),.request_i(q),.valid_o(valid),.ready_i(take),
    .response_o(r),.clear_i('0),.snoop_o(snoop),.address_o(address),
    .progress_i('1),.return_i('1),.manage_i(1'b0),.restart_i(1'b0),.remove_i(1'b0),
    .readonly_i(1'b0),.page_i('0),.dest_i('0),.manage_ready_o(allowed),
    .done_o(done),.reject_o(rejected),.stop_o(stop),.shoot_o(shoot),.ack_i('0),
    .ack_gen_i('0),.generation_o(gen),.moves_o(moves),.cmd_o(cmd),.rd_i(rd),
    .idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));
  always @(posedge clk) if(rst_n) begin
    ticks++;
    if(ticks>250000 || fault || stop) $fatal(1,"PROGRESS");
    if(|(valid & ~take)) blocked++;
    if(dut.controllers.request.link.fill==2 && dut.controllers.request.link.replay_buf[0][148] &&
       dut.controllers.request.link.replay_buf[1][148]) full_wb++;
    for(int i=0;i<8;i++) begin
      if(offer[i] && ready[i]) begin
        if(live[i]) $fatal(1,"ALIAS");
        live[i]=1;
      end
      if(valid[i] && take[i]) begin
        if(!live[i] || !linear[i] || r[i].owner!=q[i].owner || r[i].payload.rdata!=expected[i] ||
           r[i].payload.error) $fatal(1,"ORDER");
        live[i]=0;linear[i]=0;replies++;
      end
    end
    for(int d=0;d<4;d++) begin
      if(|(dut.modified[d] & dut.acks[d])) dirty++;
      if(ev[d].valid) begin
        bit [19:0] line;
        int t;
        t=int'(ev[d].pkt.tile);line=q[t].payload.addr[23:4];
        if(!live[t] || linear[t] || ev[d].pkt.req!=q[t] || ev[d].failed) $fatal(1,"IDENTITY");
        expected[t]=model.exists(line) ? model[line] : 0;
        if(q[t].payload.kind==MEM_WRITE) model[line]=q[t].payload.wdata;
        if(q[t].payload.kind==MEM_AMO) model[line]=expected[t]+1;
        if(ev[d].before_data[63:0]!=expected[t] || ev[d].after_data[63:0]!=model[line])
          $fatal(1,"DIRTY_BYTES");
        linear[t]=1;grants++;
      end
    end
  end
  task automatic batch(int line,mem_kind_t kind,int offset,bit stall);
    int base;
    base=ticks;
    for(int i=0;i<4;i++) begin
      int t;
      t=i+offset;
      q[t].owner='{1'b0,32'd25,64'(base+i),16'(t)};
      q[t].payload='{64'h80000000+(64'(i)<<22)+64'(line)*256,
        kind==MEM_AMO ? 64'd1 : 64'(base+t),8'hff,3'd3,kind,5'd0,1'b0,16'(t)};
    end
    take=stall ? 0 : '1;
    offer=8'h0f<<offset;
    @(negedge clk);offer=0;
    while(!idle || live!=0) begin
      @(negedge clk);
      if(ticks-base>180) take='1;
    end
    if(replies!=grants) $fatal(1,"DRAIN");
  endtask
  initial begin
    int bytes_total;
    repeat(6) @(negedge clk);
    rst_n=1;
    repeat(6) @(negedge clk);
    begin_time=ticks;
    for(int k=0;k<20;k++) begin
      batch(k,MEM_WRITE,0,1);
      batch(k,MEM_AMO,4,1);
      batch(k,MEM_READ,0,0);
    end
    for(int k=19;k>=0;k--) batch(k,MEM_READ,4,0);
    for(int s=0;s<2;s++) begin
      int t;
      t=4*s;phase_start[s]=ticks;
      for(int j=0;j<48;j++) begin
        q[t].owner='{1'b0,32'd25,64'(j),16'(t)};
        q[t].payload='{64'h80080000+(64'(s)<<23)+64'(j)*256,64'd0,8'd0,3'd3,MEM_READ,5'd0,1'b0,16'(t)};
        offer=8'(1<<t);take='1;@(negedge clk);offer=0;
        while(!idle || live!=0) @(negedge clk);
      end
      cost[s]=ticks-phase_start[s];
    end
    bytes_total=0;
    for(int c=0;c<6;c++) begin
      $display("CHANNEL id=%0d depth=%0d accepted=%0d delivered=%0d wire=%0d",c,health[c].peak,
               health[c].admitted,health[c].delivered,health[c].wire_bits);
      if(health[c].admitted!=health[c].delivered || health[c].peak!=2 ||
         health[c].resent!=0) $fatal(1,"RESERVED_PATH");
      bytes_total+=health[c].wire_bits;
      $display("CELL V007.full.%0d.%0d",SLOW,c);
    end
    if(dirty<80 || replies!=416 || blocked==0 || tiers.writes==0 || full_wb==0 ||
       tiers.slow==0 || tiers.fast==0 || (SLOW>0 && cost[1]<=cost[0])) $fatal(1,"PRESSURE");
    $display("PRESSURE_PASS slow=%0d cycles=%0d grants=%0d dirty=%0d blocked=%0d full_wb=%0d wire=%0d fast_cycles=%0d slow_cycles=%0d",
             SLOW,ticks-begin_time,grants,dirty,blocked,full_wb,bytes_total,cost[0],cost[1]);
    $finish;
  end
endmodule
