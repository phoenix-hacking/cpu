`timescale 1ns/1ps
module cpu20_tb;
  import cpu20_pkg::*;
  bit clk,rst_n,flush,service;
  config_t cfg;
  req_t [2:0] requests;
  hint_t hint;
  event_t ev,last;
  pmu_t pmu;
  logic [2:0] valid,grant;
  ages_t ages;
  meta_t [3:0] meta;
  logic [15:0][1:0] counters;
  logic [1:0] pending;
  int seed,wave,rng;
  always #5 clk=~clk;
  always @(posedge clk) last<=ev;
  cpu20_core dut(.clk_i(clk),.rst_ni(rst_n),.home_i(4'd5),.cfg_i(cfg),.flush_i(flush),
    .service_i(service),.valid_i(valid),.grant_o(grant),.req_i(requests),.hint_i(hint),
    .event_o(ev),.pmu_o(pmu),.ages_o(ages),.meta_o(meta),.table_o(counters),.pending_o(pending));
  cpu20_monitor oracle(.*);
  function automatic int draw();
    rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;
    return rng;
  endfunction
  task automatic restart(logic [3:0] mask);
    rst_n=0;valid=0;hint='0;requests='0;cfg='0;service=1;flush=0;
    cfg.normal='1;cfg.readable='1;cfg.engines=mask;
    repeat(2) @(negedge clk);
    rst_n=1;
  endtask
  task automatic read_line(int tag);
    requests='0;requests[0].tag=4'(tag);valid=1;
    @(negedge clk);
    valid=0;
  endtask
  task automatic helper(int tag);
    hint.valid=1;hint.version=cfg.version;
    hint.address=64'h80001050+64'(tag)*256;
    @(negedge clk);hint.valid=0;
  endtask
  task automatic stress(int length,bit speculate);
    int s,t;
    restart(speculate ? 15 : 0);
    cfg.ship=1;
    for(int i=0;i<length;i++) begin
      s=draw();t=draw();
      cfg.partitioned=s[4];
      cfg.quota0=3'(int'(s[7:5])%5);
      valid=speculate && s[2:0]==0 ? 0 : 1;
      requests='0;
      requests[0].domain=s[8];
      requests[0].tag=s[12:9];
      requests[0].signature=s[16:13];
      requests[0].invalidate=s[19:17]==0;
      if(s[19:17]==1) begin
        requests[0].upper=s[20];requests[0].add=1;
        requests[0].mask=s[20] ? 16'hff00 : 16'h00ff;
      end else if(s[19:17]>=5) requests[0].mask=t[15:0];
      requests[0].data={s,t,~s,~t};
      service=s[21];flush=speculate && s[30:22]==0;
      hint.valid=speculate && t[8];hint.domain=t[9];
      hint.address={52'h80001,t[13:10],8'h50};hint.version=cfg.version;
      if(speculate) begin
        cfg.normal[t[4]][t[3:0]]=t[7:6]!=0;
        cfg.readable[t[5]][t[3:0]]=t[9:8]!=0;
        if(s[31:24]==0) cfg.version++;
      end
      @(negedge clk);
    end
    valid=0;hint='0;service=1;flush=0;
    repeat(4) @(negedge clk);
    if(pending!=0 || pmu.issued!=pmu.installed+pmu.late+pmu.canceled) $fatal(1,"A20_DRAIN");
    $display("A20_RANDOM pf=%0d accesses=%0d hits=%0d bypass=%0d dirty=%0d trained=%0d issued=%0d installed=%0d late=%0d canceled=%0d useful=%0d unused=%0d pollution=%0d blocked=%0d",
      speculate,pmu.accesses,pmu.hits,pmu.bypasses,pmu.writebacks,pmu.trained,pmu.issued,pmu.installed,
      pmu.late,pmu.canceled,pmu.useful,pmu.unused,pmu.pollution,pmu.throttled);
  endtask
  task automatic resize_tests();
    // Split with one or three residents for owner zero. Force both
    // extreme quotas and verify retained hits before all four reclaims.
    for(int cell_id=0;cell_id<16;cell_id++) begin
      restart(0);
      cfg.partitioned=1;
      cfg.quota0=cell_id[1] ? 3 : 1;
      valid=1;
      for(int j=0;j<4;j++) begin
        requests[0]='0;
        requests[0].tag=4'(j);
        requests[0].domain=j>=int'(cfg.quota0);
        requests[0].mask={16{cell_id[0]}};
        requests[0].data=128'(j)+1;
        @(negedge clk);
        if(!last.allocate) $fatal(1,"A20_PRIME");
      end
      cfg.quota0=cell_id[3] ? 4 : 0;
      requests[0]='0;
      requests[0].domain=cell_id[2];
      requests[0].tag=cell_id[2] ? 3 : 0;
      @(negedge clk);
      if(!last.hit) $fatal(1,"A20_RETAIN");
      requests[0].tag=9;
      @(negedge clk);
      if(last.allocate!=(cell_id[3]!=cell_id[2]) || last.writeback!=(last.allocate && cell_id[0]))
        $fatal(1,"A20_RESIZE");
      requests[0].domain=!cell_id[3];
      for(int j=4;j<8;j++) begin
        requests[0].tag=4'(j);
        @(negedge clk);
      end
      // A retained hit may outlive the scan. Explicitly drain any
      // surviving original before counting writebacks and re-reading.
      requests[0].invalidate=1;
      for(int j=0;j<4;j++) begin
        requests[0].tag=4'(j);
        @(negedge clk);
      end
      if(pmu.writebacks!=(cell_id[0] ? 4 : 0)) $fatal(1,"A20_DIRTY_RECLAIM");
      for(int j=0;j<4;j++) read_line(j);
      if($test$plusargs("CELLS")) $display("A20_CELL resize_%0d 1",cell_id);
    end
  endtask
  task automatic predictor_tests();
    restart(2);
    read_line(2);read_line(5);read_line(8);
    if(!last.issued || last.candidate!=11 || last.producer!=1) $fatal(1,"A20_POSITIVE");
    read_line(11);
    if(!last.late || last.candidate!=14) $fatal(1,"A20_LATE");
    @(negedge clk);read_line(14);
    if(!last.useful || !last.unsafe_hint) $fatal(1,"A20_USEFUL");
    restart(2);
    read_line(13);read_line(9);read_line(5);
    if(!last.issued || last.candidate!=1) $fatal(1,"A20_NEGATIVE");
    read_line(1);
    if(!last.unsafe_hint || !last.late) $fatal(1,"A20_BELOW");
    read_line(1);read_line(1);
    if(last.issued) $fatal(1,"A20_ZERO");
    restart(4);
    read_line(2);read_line(6);read_line(7);read_line(10);read_line(12);read_line(15);read_line(2);
    if(!last.issued || last.candidate!=6 || last.producer!=2) $fatal(1,"A20_TEMPORAL");
    cfg.version++;
    @(negedge clk);
    if(last.canceled!=1 || last.prefetch) $fatal(1,"A20_VERSION");
    read_line(2);
    if(last.issued || last.duplicate) $fatal(1,"A20_STALE_HISTORY");
    restart(8);
    service=0;
    helper(4);helper(4);
    if(!last.duplicate || pending!=1) $fatal(1,"A20_MERGE");
    helper(8);helper(11);
    if(!last.blocked || pending!=3) $fatal(1,"A20_BUDGET");
    cfg.normal[0][4]=0;cfg.readable[0][8]=0;service=1;
    @(negedge clk);
    if(last.canceled!=2 || last.prefetch) $fatal(1,"A20_REVOKED");
    helper(4);if(!last.unsafe_hint) $fatal(1,"A20_DEVICE");
    helper(8);if(!last.unsafe_hint) $fatal(1,"A20_DENIED");
    helper(16);if(!last.unsafe_hint) $fatal(1,"A20_PAGE");
    hint.valid=1;hint.address=64'h80001040;
    @(negedge clk);if(!last.unsafe_hint) $fatal(1,"A20_HOME");
    hint.address=64'h80001150;hint.version=77;
    @(negedge clk);if(!last.unsafe_hint) $fatal(1,"A20_STALE_HELPER");
    hint.valid=0;helper(5);cfg.engines=0;
    @(negedge clk);if(last.canceled!=1) $fatal(1,"A20_DISABLE");
    cfg.engines=8;helper(3);
    flush=1;@(negedge clk);flush=0;
    if(last.canceled!=1) $fatal(1,"A20_FLUSH");
    helper(9);restart(8);@(negedge clk);
    if(pending!=0 || pmu!='0) $fatal(1,"A20_RESET");
    for(int i=0;i<4;i++) read_line(i);
    helper(12);@(negedge clk);
    if(!last.prefetch || last.victim!=0) $fatal(1,"A20_DISPLACE");
    read_line(0);
    if(!last.pollution || !last.unused) $fatal(1,"A20_POLLUTION");
    restart(15);service=0;
    helper(14);helper(15);
    if(pending!=3) $fatal(1,"A20_PENDING_PAIR");
    valid=7;service=1;hint.valid=1;hint.address=64'h80001b50;
    for(int i=0;i<600;i++) begin
      if(i%3==0) requests[0].tag=4'((i/3)%8);
      @(negedge clk);
      if(pending!=3 || last.prefetch) $fatal(1,"A20_PRIORITY");
    end
    valid=0;hint='0;
    repeat(3) @(negedge clk);
    if(pmu.accesses!=600 || pmu.throttled==0 || pmu.installed!=2) $fatal(1,"A20_SERVICE");
    $display("A20_DIRECTED stride=both temporal=1 revoked=2 mandatory=600 slots=2");
  endtask
  task automatic feedback_order();
    // Every phase starts with an empty bank. A phase change inserts a
    // conflicting scan after the request, before the decisive event.
    for(int c=0;c<16;c++) begin
      restart(8);
      service=0;
      if(c[3:2]==0) read_line(10);
      helper(10);
      if(c[3:2]==0 ? !last.duplicate : !last.issued) $fatal(1,"A20_FIRST_TOUCH");
      if(c[1]) begin
        helper(10);
        if(!last.duplicate) $fatal(1,"A20_REDUNDANT");
      end
      if(c[0]) for(int j=0;j<4;j++) read_line(j);
      if(c[3:2]==1) read_line(10);
      service=1;
      @(negedge clk);
      if(c[3:2]==3) begin
        requests='0;requests[0].tag=10;requests[0].invalidate=1;valid=1;
        @(negedge clk);
      end
      read_line(10);
      @(negedge clk);
      if(pmu.issued!=32'(c[3:2]!=0) || pmu.late!=32'(c[3:2]==1) ||
         pmu.useful!=32'(c[3:2]==2) || pmu.unused!=32'(c[3:2]==3) ||
         pmu.duplicates!=32'(c[1])+32'(c[3:2]==0) || pmu.installed!=32'(c[3]))
        $fatal(1,"A20_ORDER c=%0d",c);
      if($test$plusargs("CELLS")) $display("A20_CELL order_%0d 1",c);
    end
  endtask
  task automatic contention();
    // First train both internal histories while suppressing their fills.
    // At the measurement edge all four producers have a live candidate.
    for(int depth=0;depth<=2;depth++) for(int serve=0;serve<=1;serve++) begin
      restart(15);
      service=0;
      read_line(3);read_line(9);
      read_line(1);read_line(2);
      // A maintenance request cancels the corresponding queued hint
      // without generating a new prediction or changing read history.
      valid=4;
      for(int t=0;t<16;t++) begin
        requests[2].tag=4'(t);requests[2].invalidate=1;
        @(negedge clk);
      end
      valid=0;requests='0;
      for(int i=0;i<depth;i++) helper(13+i);
      if($countones(pending)!=depth) $fatal(1,"A20_DEPTH");
      requests[0].tag=3;requests[1].tag=5;requests[2].tag=7;
      valid=7;service=1'(serve);hint.valid=1;hint.address=64'h80001c50;
      #1;
      if(dut.manager.offer!=15) $fatal(1,"A20_ACTIVE");
      for(int tick=0;tick<9;tick++) begin
        if(tick>0) #1;
        if(grant!=(3'd1<<(tick%3)) || ev.prefetch) $fatal(1,"A20_CLASS");
        if(tick<3 && $test$plusargs("CELLS"))
          $display("A20_CELL progress_%0d 1",depth*6+serve*3+tick);
        @(negedge clk);
      end
      valid=0;hint='0;service=1;
      repeat(3) @(negedge clk);
      if(pending!=0 || pmu.throttled==0) $fatal(1,"A20_BACKLOG");
    end
  endtask
  task automatic experiment(int mask,int workload);
    int addr;
    restart(4'(mask));
    for(int i=0;i<256;i++) begin
      case(workload)
        0: addr=i%16;
        1: addr=(i%3==2) ? (2+(i/3)%14) : (i%3)*7;
        default: addr=i<128 ? i%16 : (i*7)%16;
      endcase
      read_line(addr);
      @(negedge clk);
    end
    @(negedge clk);
    $display("A20_METRIC workload=%0d mask=%0d demands=%0d hits=%0d issued=%0d useful=%0d unused=%0d pollution=%0d",
        workload,mask,pmu.accesses,pmu.hits,pmu.issued,pmu.useful,pmu.unused,pmu.pollution);
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=20;
    if(!$value$plusargs("WAVE=%d",wave)) wave=2;
    rng=seed;
    restart(0);
    for(int i=0;i<4;i++) read_line(i);
    read_line(0);read_line(1);read_line(4);
    if(last.way!=2 || ages!=8'b11100101) $fatal(1,"A20_HAND");
    read_line(5);
    if(last.way!=3) $fatal(1,"A20_TIE");
    restart(0);
    valid=1;requests[0].invalidate=1;
    @(negedge clk);
    resize_tests();
    stress(100000,0);
    if(oracle.cold[0]==0 || oracle.cold[1]==0) $fatal(1,"A20_COLD");
    for(int i=0;i<48;i++) if(oracle.access_cells[i]==0) $fatal(1,"A20_ACCESS_BIN %0d",i);
    for(int i=0;i<32;i++) if(oracle.training_cells[i]==0) $fatal(1,"A20_TRAIN_BIN %0d",i);
    if(oracle.atomics==0 || pmu.bypasses==0 || pmu.trained==0) $fatal(1,"A20_TRAFFIC");
    $display("A20_CROSS access=48 training=32 resize=16");
    if($test$plusargs("CELLS")) begin
      for(int i=0;i<2;i++) $display("A20_CELL cold_%0d %0d",i,oracle.cold[i]);
      for(int i=0;i<48;i++) $display("A20_CELL access_%0d %0d",i,oracle.access_cells[i]);
      for(int i=0;i<32;i++) $display("A20_CELL training_%0d %0d",i,oracle.training_cells[i]);
    end
    if(wave==2) begin
      predictor_tests();
      feedback_order();
      contention();
      stress(50000,1);
      for(int i=0;i<4;i++) if(oracle.engines[i]==0) $fatal(1,"A20_PRODUCER");
      if(pmu.pollution==0 || pmu.unused==0 || pmu.late==0 || pmu.useful==0) $fatal(1,"A20_EVENTS");
      for(int w=0;w<3;w++) begin
        experiment(0,w);experiment(1,w);experiment(2,w);experiment(4,w);experiment(7,w);
      end
    end
    $display("A20_PASS wave=%0d seed=%0d checks=%0d writes=%0d atomics=%0d invalidations=%0d",
      wave,seed,oracle.checks,oracle.writes,oracle.atomics,oracle.invalidations);
    $finish;
  end
endmodule
