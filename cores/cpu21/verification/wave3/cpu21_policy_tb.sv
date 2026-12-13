`timescale 1ns/1ps
// Inject visible beats at the scheduler boundary. Slot zero is oldest.
// Test the policy against absolute issue edges, without reading DUT timers.
module cpu21_policy_tb import cpu21_pkg::*; ;
  import cpu21_history::*;
  bit clk,rst_n;
  always #1 clk=~clk;
  cfg_t cfg;
  entry_t q[Q];
  beat_t beat[Q];
  slots_t older[Q],issued;
  logic urgent,drain;
  logic [1:0] maintenance;
  cmd_t cmd,seen;
  int tick;
  bit override_seen,draining;
  history hist;
  cpu21_cmd_sched dut(.clk,.rst_n,.cfg_i(cfg),.q_i(q),.beat_i(beat),.older_i(older),
    .cmd_o(cmd),.issued_o(issued),.urgent_o(urgent),.drain_o(drain),.maintenance_o(maintenance));
  task automatic step();
    @(posedge clk);
    tick++;
    seen=cmd; override_seen=urgent; draining=drain;
    if(hist.observe(tick,cmd)!=OK || tick>180) $fatal(1,"P21_HISTORY t=%0d",tick);
    if($countones(issued)!=int'(cmd.op inside {READ,WRITE})) $fatal(1,"P21_ISSUE");
    for(int r=0;r<2;r++)
      if(maintenance[r] && cmd.rank==1'(r) && (cmd.op inside {ACT,READ,WRITE}))
        $fatal(1,"P21_MAINTENANCE");
    @(negedge clk);
  endtask
  task automatic start();
    rst_n=0;tick=0;hist=new();
    for(int i=0;i<Q;i++) begin
      q[i]='0;beat[i]='0;older[i]=8'((1<<i)-1);
    end
    repeat(2) @(negedge clk);
    rst_n=1;
  endtask
  task automatic offer(int slot,int bank_id,int row_id,bit wr,int age=0,int domain=0);
    q[slot].valid=1; q[slot].req.write=wr; q[slot].age=8'(age);
    q[slot].req.key.domain=2'(domain); q[slot].req.key.tid=8'(slot);
    beat[slot].active=1;
    beat[slot].loc.rank=bank_id[3]; beat[slot].loc.bank=bank_id[2:0]; beat[slot].loc.row=12'(row_id);
    beat[slot].cmd.key=q[slot].req.key;
    beat[slot].cmd.rank=bank_id[3]; beat[slot].cmd.bank=bank_id[2:0]; beat[slot].cmd.row=12'(row_id);
  endtask
  task automatic fairness(int domain,int pressure,int rank_id);
    int begin_tick,hit_count,first_act;
    start();
    begin_tick=pressure!=0 ? 72 : 12;
    offer(1,rank_id*8,9,0);
    while(tick<begin_tick-1) step();
    for(int age=0;age<=60;age++) begin
      offer(0,rank_id*8,7,0,age,domain);
      step();
      if(override_seen!=(age>=24)) $fatal(1,"P21_AGE age=%0d",age);
      if(seen.op==READ && seen.key.tid==1) begin
        if(age>=24) $fatal(1,"P21_BYPASS");
        hit_count++;
      end
      if(age==23 && !(seen.op==READ && seen.key.tid==1)) $fatal(1,"P21_BEFORE");
      if(seen.op==ACT && seen.row==7) first_act=tick;
      if(seen.op==READ && seen.key.tid==0) begin
        if(seen.key.domain!=2'(domain) || hit_count!=8 || tick!=first_act+4 ||
           (pressure!=0)!=(hist.count[REF]==2) || first_act==0) $fatal(1,"P21_AGE_SERVICE");
        $display("P21_AGE domain=%0d pressure=%0d rank=%0d hits=%0d age=%0d refresh=%0d",domain,pressure,rank_id,hit_count,age,hist.count[REF]);
        return;
      end
    end
    $fatal(1,"P21_STARVED");
  endtask
  task automatic batches(int rr,int wr,int sustained);
    int count,last_wr,service;
    start();
    // Open the two ranks and start with a read on the selected rank.
    for(int r=0;r<2;r++) begin
      offer(0,8*r,3,0);step();
      if(seen.op!=ACT) $fatal(1,"P21_PRIME");
      beat[0].active=0;
    end
    while(tick<15) step();
    offer(0,8*rr,3,0);step();
    if(seen.op!=READ) $fatal(1,"P21_FIRST");
    beat[0].active=0;
    repeat(3) step();
    beat[0].active=1;
    for(int i=1;i<=3;i++) offer(i,8*wr,3,1);
    for(int age=0;age<40;age++) begin
      q[0].age=8'(age);
      step();
      if(draining!=(count>0 && count<4) || override_seen!=(age>=24))
        $fatal(1,"P21_BATCH n=%0d age=%0d",count,age);
      if(seen.op==WRITE) begin
        if(seen.rank!=1'(wr) || seen.key.tid!=1 || tick!=(count==0 ? 20 : last_wr+3))
          $fatal(1,"P21_TURN");
        count++;last_wr=tick;
        if(sustained==0 && count==4) for(int i=1;i<=3;i++) beat[i].active=0;
      end
      if(seen.op==READ) begin
        if(tick!=last_wr+5 || seen.rank!=1'(rr) || seen.key.tid!=0 ||
           count!=(sustained!=0 ? 8 : 4)) $fatal(1,"P21_WAIT t=%0d count=%0d age=%0d",tick,count,age);
        service=age;
        break;
      end
    end
    if(service==0) $fatal(1,"P21_NO_READ");
    beat[0].active=0;
    offer(1,8*wr,3,1);
    repeat(4) step();
    if(seen.op!=WRITE || hist.switches!=3) $fatal(1,"P21_FINAL_TURN");
    $display("P21_BATCH rr=%0d wr=%0d sustained=%0d writes=%0d age=%0d switches=%0d",rr,wr,sustained,count,service,hist.switches);
  endtask
  task automatic refresh_case(int busy);
    start();
    if(busy!=0) begin
      for(int i=0;i<16;i++) begin
        offer(0,i,1,1);
        do step(); while(seen.op!=ACT);
      end
      for(int i=0;i<8;i++) offer(i,2*i,1,1);
    end
    while(hist.count[REF]<2) step();
    if(hist.count[ACT]!=16*busy || hist.count[PRE]!=16*busy ||
       hist.ref_at[0]!=(busy!=0 ? 108 : 97) || hist.ref_at[1]!=(busy!=0 ? 117 : 98))
      $fatal(1,"P21_REFRESH busy=%0d a=%0d b=%0d",busy,hist.ref_at[0],hist.ref_at[1]);
    repeat(16) step();
    if(busy!=0 && hist.count[ACT]<=16) $fatal(1,"P21_RESUME");
    $display("P21_REFRESH busy=%0d pre=%0d rank0=%0d rank1=%0d",busy,hist.count[PRE],hist.ref_at[0],hist.ref_at[1]);
  endtask
  initial begin
    cfg='{two_channels:1,hashed:0,closed_page:0,bounded:1,half_queue:0,trcd:4,interval:128,banks:8};
    for(int d=0;d<4;d++) for(int p=0;p<2;p++) for(int r=0;r<2;r++) fairness(d,p,r);
    for(int r=0;r<2;r++) for(int w=0;w<2;w++) for(int s=0;s<2;s++) batches(r,w,s);
    for(int busy=0;busy<2;busy++) refresh_case(busy);
    $display("P21_PASS fairness=16 batches=8 refresh=2");
    $finish;
  end
endmodule
