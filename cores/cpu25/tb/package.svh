  // Exercise the same paths as the processor. An accepted ACK is never
  // used as a substitute for observing the actual coherence transition.
  bit expect_containment;
  task automatic package_cases();
    int x,base_ops,prior,errors;
    x=32'h6e000;
    randomize_flow=0;ra='1;returns='1;progress='1;
    for(int reorder=0;reorder<2;reorder++) for(int fn=0;fn<2;fn++) for(int n=1;n<=3;n++) for(int stall=0;stall<2;stall++) begin
      op(0,x,MEM_WRITE,10);
      base_ops=int'(pmu[0].atomic_ops);
      prior=int'(health[0].duplicate);
      ctl[0].drop_ack=reorder==0;
      ctl[0].hold_ack=reorder!=0;
      ra[W]=stall==0;
      offer(W,x,MEM_AMO,7,255,0,fn);launch();
      while(int'(health[0].duplicate)-prior<n-1 || health[0].delivered<health[0].admitted ||
            health[0].admitted<32'(accepted)) tick();
      ctl[0].drop_ack=0;ctl[0].hold_ack=0;
      if(stall!=0) repeat(40) tick();
      ra='1;drain();
      if(int'(pmu[0].atomic_ops)!=base_ops+1 || int'(health[0].duplicate)-prior!=n ||
         expected[W].payload.rdata!=10) $fatal(1,"ATOMIC_REDELIVERY");
      op(2*W,x,MEM_READ);
      if(expected[2*W].payload.rdata!=(fn==0 ? 17 : 7)) $fatal(1,"ATOMIC_VALUE");
      if(reorder!=0) begin
        // Return the held AMO ACK after the next read ACK. It must
        // neither rewind the replay window nor execute the AMO again.
        int before_frames;
        before_frames=int'(health[0].frames);
        ctl[0].release_ack=1;tick();ctl[0].release_ack=0;
        repeat(32) tick();
        if(!idle || int'(health[0].frames)!=before_frames ||
            int'(pmu[0].atomic_ops)!=base_ops+1) $fatal(1,"STALE_AMO_ACK");
      end
      $display("CELL V002.%0d.%0d.%0d.%0d",reorder,fn,n,stall);
    end
    // Each path must recover from a real corrupted message while its
    // independent peer paths are serving dirty traffic.
    for(int c=0;c<6;c++) begin
      errors=int'(health[c].crc_errors);
      ctl[c].flip=1;ctl[c].bit_index=10'd18;
      fork
        begin
          while(int'(health[c].crc_errors)==errors) @(negedge clk);
          ctl[c].flip=0;
        end
        begin
          op(0,x+256*(c+1),MEM_WRITE,64'(c+1));
          op(3*W,x+256*(c+1),MEM_READ);
        end
      join
      if(int'(health[c].crc_errors)!=errors+1 || health[c].resent==0 ||
         expected[3*W].payload.rdata!=64'(c+1)) $fatal(1,"PATH_RECOVERY");
      $display("CELL V007.path.%0d",c);
    end
    for(int s=0;s<2;s++) begin
      int src,dst,pre;
      src=s==0 ? 0 : 2;dst=s==0 ? 2 : 0;
      x=(src<<22)+32'h6f000;
      op(W,x,MEM_WRITE,64'hda7acafe);
      pre=int'(tiers.copy_lines);
      fork
        begin
          while(int'(tiers.copy_lines)-pre<16) @(negedge clk);
          ctl[5].reset_rx=1;repeat(3) @(negedge clk);ctl[5].reset_rx=0;
        end
        begin barrier(x/4096,dst,0,1);end
      join
      if(int'(tiers.copy_lines)-pre!=256 || ram[dst][x/8]!=64'hda7acafe) $fatal(1,"MOVED_DATA");
      op(3*W,x,MEM_WRITE,0);
      if(!expected[3*W].payload.error) $fatal(1,"PROTECTION");
      op(0,x,MEM_READ);
      if(expected[0].payload.rdata!=64'hda7acafe) $fatal(1,"MOVED_READ");
      $display("CELL V010.move.%0d",s);
    end
    if(health[5].retrains!=2 || tiers.fast==0 || tiers.slow==0) $fatal(1,"TIER_LEDGER");
    $display("PACKAGE_PASS effects=%0d completions=%0d fast=%0d slow=%0d copies=%0d",total,completed,tiers.fast,tiers.slow,tiers.copy_lines);
    $finish;
  endtask

  task automatic fail_case(int mode);
    int x,begin_cycle;
    randomize_flow=0;ra='1;returns='1;progress='1;
    x=32'h6a000;
    op(3*W,x,MEM_WRITE,64'hcafe);
    expect_containment=1;
    ra=0;
    if(mode==0) begin
      ctl[3].drop=1;
      offer(0,x,MEM_READ);launch();
    end else begin
      page=12'(x/4096);dest=2;manage=1;tick();manage=0;
      while(tiers.copy_lines<5) tick();
      if(mode==1) ctl[4].flip=1;
      else if(mode==2) ctl[5].lost_state=1;
      else pause_io=1;
    end
    begin_cycle=cycle;
    while(!fault) begin
      tick();
      if(cycle-begin_cycle>4300 || done || generation!=0 || rv!=0) $fatal(1,"FAULT_MISSING");
    end
    repeat(48) begin
      tick();
      if(!fault || idle || done || generation!=0 || moves!=0 || rv!=0 || a!=0 || total!=1)
        $fatal(1,"FABRIC_CONTAINMENT");
    end
    if(mode==0 && dut.modified[0]==0) $fatal(1,"LOST_DIRTY");
    $display("CELL V005.phase.%0d",mode);
    $display("CONTAIN_PASS mode=%0d cycles=%0d copies=%0d",mode,cycle-begin_cycle,tiers.copy_lines);
    $finish;
  endtask
