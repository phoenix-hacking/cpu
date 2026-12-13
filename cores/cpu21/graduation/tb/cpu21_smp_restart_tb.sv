`timescale 1ns/1ps
// Capture a real four-flit packet on every directed edge. Re-present
// those fragments and the old release pulses during asymmetric training
// and again after a new packet with the same low ID has been admitted.
module cpu21_smp_restart_tb;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n,request;
  always #5 clk=~clk;
  logic [15:0] epoch,trained,fault;
  logic idle,freeze,rotate,available,done;
  enable_t flow[16];
  mask_t offer[16],ready[16],eject[16],take[16],reject[16],ones[16];
  msg_t [3:0] tx[16],rx[16];
  tap_t [4:0] taps[16];
  counts_t [4:0] level[16];
  logic [3:0] src;
  logic [1:0] dir,drops;
  logic [15:0] old;
  mask_t refund;
  lane_t late,history[4];
  msg_t expected;
  int cycle,last,received,sent,launched,dropped,rotations,cases;
  for(genvar t=0;t<16;t++) assign ones[t]='1;
  cpu21_smp_retrain control(.clk_i(clk),.rst_ni(rst_n),.request_i(request),.quiet_i(idle),.trained_i(trained),
    .ready_o(available),.freeze_o(freeze),.rotate_o(rotate),.done_o(done),.epoch_o(epoch));
  cpu21_smp_fabric #(.GUARDED(1)) mesh(.clk_i(clk),.rst_ni(rst_n && !rotate),.enable_i(flow),
    .epoch_i(epoch),.late_src_i(src),.late_dir_i(dir),.late_epoch_i(old),.late_i(late),
    .late_release_i(refund),.discarded_o(drops),.valid_i(offer),.ready_o(ready),.message_i(tx),
    .reject_o(reject),.reject_ready_i(ones),.rejected_o(),.valid_o(eject),.ready_i(take),
    .message_o(rx),.taps_o(taps),.level_o(level),.fault_o(fault),.idle_o(idle));
  always @(posedge clk) if(rst_n) begin
    cycle++;
    if(|fault || cycle-last>120) $fatal(1,"R19_WATCHDOG case=%0d sent=%d rx=%d",cases,sent,received);
    if(drops!={|refund,late.valid}) $fatal(1,"R19_FILTER");
    if(&drops) dropped++;
    if(rotate) begin
      if(!idle || sent!=received || launched!=4 || !freeze) $fatal(1,"R19_PREMATURE");
      rotations++;
    end
    if(taps[src][dir].launch.valid) begin
      if(launched>=4 || int'(taps[src][dir].launch.item.idx)!=launched ||
         taps[src][dir].launch.item.hdr!=expected.hdr) $fatal(1,"R19_FLIT");
      if(epoch==old) history[launched]=taps[src][dir].launch;
      launched++;
    end
    for(int t=0;t<16;t++) begin
      if(|reject[t]) $fatal(1,"R19_REJECT");
      for(int c=0;c<4;c++) begin
        if(offer[t][c] && ready[t][c]) begin
          if(freeze || sent!=received || tx[t][c]!=expected) $fatal(1,"R19_INGRESS");
          sent++;
        end
        if(eject[t][c] && take[t][c]) begin
          if(sent!=received+1 || rx[t][c]!=expected || rx[t][c].hdr.epoch!=epoch ||
             int'(expected.hdr.dst)!=t) $fatal(1,"R19_STALE");
          received++;
        end
      end
    end
  end
  task automatic send_packet(int s,dst,c);
    launched=0;
    expected='0;
    expected.hdr.src=4'(s);expected.hdr.dst=5'(dst);expected.hdr.words=4;
    expected.hdr.kind=c==0 ? WRITE : c==1 ? PROBE : c==2 ? DIRTY : GRANT;
    expected.hdr.epoch=epoch;
    for(int i=0;i<4;i++) expected.data[i]={32'(cases),epoch,16'(i)};
    tx[s][c]=expected;offer[s][c]=1;
    @(negedge clk);
    offer[s][c]=0;
    if(received+1!=sent) $fatal(1,"R19_ACCEPT");
  endtask
  task automatic inject(int c);
    for(int i=0;i<4;i++) begin
      late=history[i];refund=4'b1<<c;
      @(negedge clk);
    end
    late='0;refund=0;
  endtask
  task automatic check_empty(int s,d,dst,c);
    if(!idle || level[dst][d^1][c]!=0 || taps[s][d].credits[c]!=4 ||
       taps[s][d].returning[c]!=0 || |taps[s][d].lock || received!=sent)
      $fatal(1,"R19_BALANCE");
  endtask
  task automatic experiment(int s,d,dst,c,phase,side);
    int due;
    src=4'(s);dir=2'(d);old=epoch;last=cycle;
    flow[s].refund[d][c]=0;take[dst][c]=0;
    send_packet(s,dst,c);
    if(phase<4) begin
      while(launched<phase+1) @(negedge clk);
      flow[s].advance[d]=0;
    end else begin
      while(!eject[dst][c]) @(negedge clk);
      if(phase==5) begin
        take[dst][c]=1;
        @(negedge clk);
        if(sent!=received || taps[s][d].returning[c]!=4) $fatal(1,"R19_REFUND_STATE");
      end
    end
    due=phase<4 ? phase+1 : 4;
    if(!available || idle || int'(taps[s][d].credits[c])!=4-due) $fatal(1,"R19_PHASE");
    trained[side==0 ? s : dst]=0;
    request=1;
    @(negedge clk);
    request=0;
    repeat(2) @(negedge clk);
    if(!freeze || epoch!=old || rotate) $fatal(1,"R19_EARLY");
    flow[s]='1;take[dst][c]=1;
    while(epoch==old) @(negedge clk);
    if(epoch!=old+1 || !freeze || done) $fatal(1,"R19_ASYMMETRY");
    inject(c);
    if(!freeze || available || done) $fatal(1,"R19_TRAIN");
    check_empty(s,d,dst,c);
    trained='1;
    @(negedge clk);
    if(!done || freeze || !available) $fatal(1,"R19_READY");
    send_packet(s,dst,c);
    inject(c);
    while(!idle) @(negedge clk);
    check_empty(s,d,dst,c);
    cases++;
  endtask
  initial begin
    trained='1;
    for(int i=0;i<16;i++) begin flow[i]='1;take[i]='1;offer[i]=0;tx[i]='0;end
    repeat(4) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    for(int s=0;s<16;s++) for(int d=0;d<4;d++) begin
      int dst;
      dst=s+(d==0 ? -1 : d==1 ? 1 : d==2 ? -4 : 4);
      if(dst<0 || dst>=16 || (d==0 && s%4==0) || (d==1 && s%4==3)) continue;
      for(int c=0;c<4;c++) for(int p=0;p<6;p++) begin
        int before_cases;
        before_cases=cases;
        for(int side=0;side<2;side++) experiment(s,d,dst,c,p,side);
        $display("R19_PHASE src=%0d dir=%0d vc=%0d phase=%0d sides=%0d",s,d,c,p,cases-before_cases);
      end
    end
    if(cases!=2304 || rotations!=cases || sent!=2*cases || received!=sent || dropped!=8*cases)
      $fatal(1,"R19_COUNT");
    $display("R19_PASS rotations=%0d packets=%0d old_flits=%0d old_credits=%0d cycles=%0d",rotations,sent,dropped,dropped,cycle);
    $finish;
  end
endmodule
