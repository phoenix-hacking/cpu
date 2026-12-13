  // "Depth" is the number of externally accepted, unanswered requests
  // at the reset boundary. A held offer may also exist. A drained case
  // uses a real replay from an earlier generation for the stale test.
  task automatic cold_boot();
    rst_n=0;
    rv=0;
    epoch++;
    repeat(3) @(negedge clk);
    for(int h=0;h<2;h++) begin
      if (stats[h]!='0 || halted[h] || csr[h].minstret!=0 || csr[h].mcause!=0 ||
          csr[h].mstatus[3] || csr[h].privilege!=PRIV_M || enabled[h] ||
          csr[h].mip[11:0]!=irq[h]) $fatal(1,"CPU17_RESET_CONTEXT");
      for(int l=0;l<WIDTH;l++) if(trace[h][l].valid) $fatal(1,"CPU17_RESET_RETIRE");
    end
    if(valid || rr || stale) $fatal(1,"CPU17_RESET_PORT");
    rst_n=1;
  endtask
  task automatic collect_first(int depth,ref response_t captured[2]);
    int n,elapsed;
    bit [1:0] seen;
    while(n<depth) begin
      @(posedge clk);
      if (valid && ready) begin
        int h;
        h=int'(req.owner.hart);
        if(seen[h] || req.owner.epoch!=epoch || req.owner.ticket!=64'(n) ||
           req.payload.id!=0 || req.owner.local_id!=0 || req.payload.addr!=BASE ||
           req.payload.kind!=MEM_READ) $fatal(1,"CPU17_RESET_FIRST");
        seen[h]=1;
        captured[h]='{owner:req.owner,payload:'{id:req.payload.id,rdata:'0,default:'0}};
        n++;
      end
      @(negedge clk);
      elapsed++;
      if(elapsed>50) $fatal(1,"CPU17_RESET_REQUEST_TIMEOUT");
    end
  endtask
  task automatic resume_both(input response_t before_reset[2],input bit replay);
    response_t current[2];
    bit [1:0] observed;
    int elapsed;
    collect_first(2,current);
    if(replay) for(int h=0;h<2;h++) begin
      memory_id_t id;
      id=before_reset[h].owner;
      if(id.epoch==epoch) $fatal(1,"CPU17_RESET_GENERATION");
      id.epoch=epoch;
      if(id!=current[h].owner) $fatal(1,"CPU17_RESET_ALIAS");
      // The stale fetch contains illegal code. Neither slot may be freed.
      rsp=before_reset[h];
      rv=1;
      @(posedge clk);
      if (!rr || !stale || valid) $fatal(1,"CPU17_RESET_STALE");
      @(negedge clk);
    end
    for(int h=1;h>=0;h--) begin
      rv=1;
      rsp=current[h];
      rsp.payload.rdata={2{32'h10500073}};
      @(posedge clk);
      if(!rr || stale) $fatal(1,"CPU17_RESET_NEW_REPLY");
      @(negedge clk);
    end
    rv=0;
    while(!(&observed)) begin
      @(posedge clk);
      for(int h=0;h<2;h++) for(int l=0;l<WIDTH;l++) if(trace[h][l].valid) begin
        if(observed[h] || trace[h][l].trap || trace[h][l].pc!=BASE ||
           trace[h][l].insn!=32'h10500073 || trace[h][l].order!=0)
          $fatal(1,"CPU17_RESET_PREFIX");
        observed[h]=1;
      end
      @(negedge clk);
      if (++elapsed>80) $fatal(1,"CPU17_RESET_RESUME");
    end
    if(halted!=2'b11 || csr[0].mip!=0 || csr[1].mip!=0) $fatal(1,"CPU17_RESET_HALTED");
  endtask
  task automatic reset_sweep();
    response_t saved[2];
    int trials;
    reset_testing=1;
    rng='1;
    smt=1;
    for(int depth=0;depth<=2;depth++) for(int mask=0;mask<4;mask++) for(int late=0;late<2;late++) begin
      // Prime both old identities, including when the next generation
      // has only one external request outstanding or has not issued yet.
      cold_boot();
      collect_first(2,saved);
      irq[0]=mask[0] ? 12'h080 : 0;
      irq[1]=mask[1] ? 12'h800 : 0;
      cold_boot();
      collect_first(depth,saved);
      if(csr[0].mip[11:0]!=irq[0] || csr[1].mip[11:0]!=irq[1]) $fatal(1,"CPU17_RESET_IRQ");
      // Hold pending levels through the first reset edge, then deassert.
      rst_n=0;
      @(negedge clk);
      irq[0]=0;
      irq[1]=0;
      cold_boot();
      resume_both(saved,bit'(late));
      $display("CPU17_CELL V009.tile.depth%0d.old%0d.irq%0d 1",depth,late,mask);
      trials++;
    end
    $display("CPU17_RESET_PASS seed=%0d trials=%0d",seed,trials);
  endtask
