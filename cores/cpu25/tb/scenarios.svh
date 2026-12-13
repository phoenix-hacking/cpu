  task automatic coherence();
    for(int h=0;h<4;h++) for(int src=0;src<4;src++) for(int owner=0;owner<4;owner++)
      for(int pattern=0;pattern<3;pattern++) begin
        int x;
        x=(h<<22)+256*(owner*4+src)+8*(pattern%2);
        op(owner*W,x,MEM_WRITE,64'hfeed1234f00dcafe ^ 64'(seq),pattern==0 ? 255 : pattern==1 ? 85 : 170);
        op(src*W,x,MEM_READ);
        $display("CELL V002.%0d.%0d.%0d.%0d",h,src,owner,pattern);
      end
    for(int k=0;k<8;k++) begin
      int x;
      x=(k<<8)+4096;
      op(0,x,MEM_READ);
      if(k[0]) op(1,x,MEM_READ);
      if(k[1]) begin op(W,x,MEM_READ);op(2*W,x,MEM_READ);end
      op(k[2] ? 3*W : 0,x,MEM_WRITE,64'(k));
      $display("CELL V001.%0d",k);
    end
    for(int i=0;i<12;i++) begin
      int x;
      x=((i/3)<<22)+8192+256*i;
      op(0,x,MEM_WRITE,64'(i+100));
      returns=0;randomize_flow=0;ra='1;progress='1;
      offer(1,x,MEM_READ);launch();
      while(!dut.probing[i/3]) tick();
      repeat(i%3) tick();
      offer(((i/3+1)%4)*W,x,MEM_WRITE,64'(i));
      offer(((i/3+2)%4)*W,x,MEM_WRITE,~64'(i));
      launch();repeat(2) tick();returns='1;randomize_flow=1;drain();
      op(T-1,x,MEM_READ);
      $display("CELL V003.%0d",i);
    end
    for(int k=0;k<8;k++) begin
      for(int j=0;j<8;j++) begin
        int x;
        x=(k+4)*4096+256*j;
        op((k*W+j)%T,x,k[0] ? MEM_WRITE : MEM_READ,64'(seq));
        if(k[1]) op(T-1,x,MEM_READ);
      end
      if(k[2]) barrier(0,0,1);
      $display("CELL V004.%0d",k);
    end
  endtask
  task automatic boundaries();
    // Drive the two boundary cache regions with all low line hashes.
    for(int n=0;n<4;n++) for(int edge_id=0;edge_id<2;edge_id++)
      for(int way=0;way<4;way++) begin
        int x;
        x=(n<<22)+(edge_id==0 ? 0 : 4194240)+16*way;
        op(n*W,x,MEM_WRITE,64'(x+17));
        op(((n+1)%4)*W,x,MEM_READ);
        if(HASH) $display("CELL V005.edge.%0d.%0d.%0d",n,edge_id,home(x));
      end
  endtask
  task automatic migrate_cases();
    for(int src=0;src<4;src++) begin
      int x;
      x=(src<<22)+65536;
      for(int line=0;line<256;line++) begin
        op((line*W+src)%T,x+16*line,MEM_WRITE,64'hba5eba1100000000+64'(line));
        op((line*W+src)%T,x+16*line+8,MEM_WRITE,~64'(line));
      end
      for(int d=0;d<4;d++) begin
        int target;
        target=(d+1+src)%4;
        offer(src*W,x+16,MEM_WRITE,64'(d+1));
        offer(((src+1)%4)*W,x+4096-8,MEM_READ,0,0,0,31);
        offer(((src+2)%4)*W,x+32,MEM_READ);
        launch();
        barrier(x/4096,target,0,0);
        for(int j=0;j<256;j++) begin
          op((src*W+j)%T,x+16*j,MEM_READ);
          if(ram[target][x/8+2*j]!==model[20'(x/16+j)][63:0] ||
             ram[target][x/8+2*j+1]!==model[20'(x/16+j)][127:64]) $fatal(1,"COPY_BYTES");
        end
        for(int b=0;b<4;b++) op(src*W,x+(b==0 ? -8 : b==1 ? 0 : b==2 ? 4088 : 4096),MEM_READ);
        $display("CELL V005.%0d.%0d",src,target);
        barrier(x/4096,target,0,1);
        op(W,x,MEM_WRITE,64'hdead);
        if(!expected[W].payload.error) $fatal(1,"REVOKE");
        barrier(x/4096,target,0,0);
        op(W,x,MEM_READ);
        $display("CELL V006.%0d.%0d",src,target);
      end
    end
  endtask
  task automatic atomics();
    for(int d=0;d<4;d++) for(int k=0;k<4;k++) begin
      int x,t;
      x=(d<<22)+32'h30000+256*k;t=(d*W+W)%T;
      op(t,x,MEM_LR);
      if(k==1) op(t,x+8,MEM_WRITE,7,255,1);
      if(k==2) op(d*W,x,MEM_AMO,1);
      if(k==3) begin cancel[2*t]=1;tick();cancel=0;end
      op(t,x,MEM_SC,33);
      if(expected[t].payload.sc_success!=(k==0)) $fatal(1,"SC_OUTCOME");
      op(t,x,MEM_SC,43);
      if(expected[t].payload.sc_success) $fatal(1,"REPEATED_SC");
      op(t,x,MEM_WRITE,0);
      // Atomic exchange as a lock. Exactly one contender gets zero.
      for(int i=0;i<T;i++) offer(i,x,MEM_AMO,1,255,i%2,1);
      launch();drain();
      begin
        int acquired;
        acquired=0;
        for(int i=0;i<T;i++) if(expected[i].payload.rdata==0) acquired++;
        if(acquired!=1) $fatal(1,"LOCK");
      end
      // Message passing with the producer and consumer each draining
      // their port at the fence. Once flag=1, payload=0 is forbidden.
      op(t,x,MEM_WRITE,64'hbbcc);op(t,x+32,MEM_WRITE,1);
      op(d*W,x+32,MEM_READ);op(d*W,x,MEM_READ);
      if(expected[d*W].payload.rdata!=64'hbbcc) $fatal(1,"MP");
      // Fenced store buffering on two different homes.
      op(0,x,MEM_WRITE,0);op(W,x+4194304-(d==3 ? 16777216 : 0),MEM_WRITE,0);
      offer(0,x,MEM_WRITE,1);offer(W,x+4194304-(d==3 ? 16777216 : 0),MEM_WRITE,1);
      launch();drain();
      offer(W,x,MEM_READ);offer(0,x+4194304-(d==3 ? 16777216 : 0),MEM_READ);
      launch();drain();
      if(expected[0].payload.rdata!=1 || expected[W].payload.rdata!=1) $fatal(1,"SB_FENCE");
      $display("CELL V007.%0d.%0d",d,k);
    end
    for(int j=0;j<9;j++) begin
      int fn;
      case(j)
        0:fn=0;1:fn=1;2:fn=4;3:fn=8;4:fn=12;5:fn=16;6:fn=20;7:fn=24;default:fn=28;
      endcase
      for(int lane=0;lane<3;lane++) for(int sign_case=0;sign_case<2;sign_case++) begin
        int a0,mask;
        logic [63:0] data;
        a0=64+(lane==1 ? 4 : 0);
        mask=lane==2 ? 255 : lane==1 ? 240 : 15;
        data=sign_case==0 ? 64'h0000001100000011 : 64'hffffffffffffffff;
        op(1,64,MEM_WRITE,64'h8000000580000005);
        offer(W,a0,MEM_AMO,data,mask,1,fn);
        if(lane!=2) req[W].payload.size=2;
        launch();drain();
        op(3*W,64,MEM_READ);
        $display("CELL V007.amo.%0d.%0d.%0d",fn,lane,sign_case);
      end
    end
    for(int lane=0;lane<2;lane++) for(int mismatch=0;mismatch<3;mismatch++) begin
      int x;
      x=128+4*lane;
      offer(2*W,x,MEM_LR);req[2*W].payload.size=2;launch();drain();
      if(mismatch==1) offer(2*W,128,MEM_SC,1);
      else begin
        offer(2*W,x^(mismatch==2 ? 4 : 0),MEM_SC,64'h1100000011,lane==0 ? 15 : 240);
        req[2*W].payload.size=2;
      end
      launch();drain();
      if(expected[2*W].payload.sc_success!=(mismatch==0)) $fatal(1,"SC_WORD");
      $display("CELL V007.sc.%0d.%0d",lane,mismatch);
    end
  endtask
  task automatic reset_cases();
    int x;
    x=32'h25000;
    for(int k=0;k<4;k++) begin
      op(3*W,x,MEM_WRITE,64'h5500+64'(k));
      if(k[0]) begin op(W,x,MEM_READ);op(W+1,x,MEM_READ);op(0,x,MEM_READ);end
      randomize_flow=0;ra=0;returns=4'b0001;progress='1;
      offer(2*W,x,MEM_WRITE,64'h1230+64'(k));launch();
      while(!dut.probing[0]) tick();
      if(k[1]) repeat(10) tick();
      randomize_flow=1;
      barrier(0,0,1);
      op(1,x,MEM_READ);
      if(expected[1].payload.rdata!=64'h1230+64'(k)) $fatal(1,"RESET_DIRTY");
      $display("CELL V010.%0d",k);
    end
    manage=1;remove_node=1;tick();manage=0;remove_node=0;#1;
    if(!rejected || stopped) $fatal(1,"LIVE_REMOVE");
  endtask
  task automatic pressure();
    for(int round=0;round<48;round++) begin
      for(int i=0;i<T;i++) offer(i,((i%4)<<22)+32'h20000+256*(round%9),
        round%3==0 ? MEM_READ : MEM_AMO,1,255,i%2);
      launch();drain();
    end
    if(peak!=T || filled==0 || stalled==0 || ack_stalls==0 || dirty_returns==0 || partial_acks==0)
      $fatal(1,"PRESSURE peak=%0d full=%0d partial=%0d",peak,filled,partial_acks);
    $display("CELL V009.%0d",T);
  endtask
  task automatic benchmark();
    int begin_cycle,begin_local,begin_remote,begin_moves,x,client,checks;
    randomize_flow=0;ra='1;progress='1;returns='1;
    for(int k=0;k<6;k++) begin
      x=32'h50000+4096*k;
      op(0,x,MEM_WRITE,64'h5678);
      barrier(0,0,1);
      begin_cycle=cycle;begin_local=nearby;begin_remote=remote;begin_moves=int'(moves);checks=0;
      latencies.delete();
      for(int p=0;p<4;p++) begin
        client=k<3 ? 1 : 1+p%2;
        if(k%3==1 || (k%3==2 && k<3 && p==1))
          if(int'(mc[x/4096])!=client) barrier(x/4096,client);
        for(int j=0;j<32;j++) begin
          op(client*W,x,MEM_READ);
          if(expected[client*W].payload.rdata!=64'h5678) $fatal(1,"BENCHMARK");
          checks++;
        end
      end
      latencies.sort();
      $display("BENCH mode=%0d cycles=%0d local=%0d remote=%0d moves=%0d p95=%0d p99=%0d checks=%0d",
        k,cycle-begin_cycle,nearby-begin_local,remote-begin_remote,int'(moves)-begin_moves,latencies[121],latencies[126],checks);
      $display("CELL V011.%0d",k);
    end
    for(int b=0;b<2;b++) begin
      begin_cycle=cycle;
      for(int j=0;j<32;j++) begin
        for(int i=0;i<4;i++) offer(i*W,(b==1 ? (i<<22) : 0)+32'h60000+256*(4*j+i),MEM_READ);
        launch();drain();
      end
      $display("BANDWIDTH striped=%0d cycles=%0d operations=128",b,cycle-begin_cycle);
    end
  endtask
  initial begin
    int probes,bytes_out,nlocal,nremote,recalls,writebacks;
    if(!$value$plusargs("SEED=%d",seed)) seed=22;
    rng=seed;ra='1;progress='1;returns='1;randomize_flow=1;
    for(int i=0;i<4096;i++) mc[i]=2'(i/1024);
    repeat(5) tick();rst_n=1;tick();
    if($test$plusargs("PACKAGE")) package_cases();
    begin int mode;if($value$plusargs("FAIL=%d",mode)) fail_case(mode);end
    for(int i=0;i<H;i++) for(int j=0;j<4;j++) begin
      hart=7'(i);mem_id=2'(j);tick();
      if(!present || int'(core_id)!=i/2 || int'(node_id)!=i/(2*W) || capacity!=4194304 ||
         base!=32'h80000000+j*4194304 || distance!=(j==i/(2*W) ? 10 : 20)) $fatal(1,"TOPOLOGY");
    end
    $display("CELL V008.rom.%0d",T);
    coherence();boundaries();reset_cases();pressure();atomics();migrate_cases();benchmark();
    probes=0;bytes_out=0;nlocal=0;nremote=0;recalls=0;writebacks=0;
    for(int d=0;d<4;d++) begin
      if(wanted_bytes[d]!=pmu[d].bytes_sent || probe_count[d]!=pmu[d].probes)
        $fatal(1,"AFFINITY_BYTES d=%0d want=%0d got=%0d",d,wanted_bytes[d],pmu[d].bytes_sent);
      probes+=pmu[d].probes;bytes_out+=pmu[d].bytes_sent;
      nlocal+=pmu[d].nearby;nremote+=pmu[d].remote;
      recalls+=pmu[d].recalls;writebacks+=pmu[d].writebacks;
    end
    if(total!=accepted || total!=completed || !idle || nearby!=nlocal || remote!=nremote ||
       moves!=migrations || recalls==0 || writebacks==0) $fatal(1,"ACCOUNTING");
    locks.sort();
    if(locks.size()!=16*3*W || occupancy_peak<16) $fatal(1,"MEASUREMENT");
    $display("PROFILE lock_samples=%0d lock_p95=%0d lock_p99=%0d peak_slots=%0d slot_cycles=%0d",
      locks.size(),locks[(95*locks.size()-1)/100],locks[(99*locks.size()-1)/100],occupancy_peak,occupancy_cycles);
    $display("NUMA_PASS tiles=%0d hash=%0d broadcast=%0d seed=%0d cycles=%0d completed=%0d local=%0d remote=%0d probes=%0d bytes=%0d dirty=%0d recalls=%0d wb=%0d moves=%0d max=%0d full=%0d stalled=%0d partial=%0d",
      T,HASH,BROADCAST,seed,cycle,completed,nearby,remote,probes,bytes_out,dirty_returns,recalls,writebacks,moves,max_latency,filled,stalled,partial_acks);
    $finish;
  end
