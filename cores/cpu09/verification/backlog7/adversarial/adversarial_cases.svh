// CPU9 G007: simultaneous dispatch, tagged result delivery and selective squash.
// The generated observer derives values and identities from accepted program
// order. It never uses DUT map/operand helper functions as its oracle.
  longint unsigned accepted_concurrent=0,rejected_redirect=0,distinct_versions=0;

  task automatic captured_check(input logic[63:0] token);
    bit found,expected_ready,observed_ready;
    logic[63:0] producer;
    found=0;
    for(int k=0;k<ENTRIES;k++)if(dut.rob_q[k].valid&&dut.rob_q[k].token==token)begin
      require(!found,"B7_ADV_CAPTURE","one durable entry owns each accepted lifetime");found=1;
      for(int src=0;src<3;src++)begin
        producer=ledger[token].sources[src];
        expected_ready=producer==0||(ledger[producer].done&&!ledger[producer].fault);
        observed_ready=dut.rob_q[k].ready[src];
        if(mutation=="readiness"&&!mutation_used&&ledger[token].uop.source_used[src])begin
          observed_ready=!observed_ready;mutation_used=1;
        end
        require(observed_ready==expected_ready,"B7_ADV_CAPTURE","readiness follows this instruction's own dynamic source producer");
        require(dut.rob_q[k].source_token[src]==producer,"B7_ADV_CAPTURE","captured source identity is stable across same-name writers and recovery");
        if(expected_ready)require(dut.rob_q[k].operand[src]==ledger[token].operands[src],
          "B7_ADV_CAPTURE","ready operand bits match independent accepted program values");
      end
    end
    require(found,"B7_ADV_CAPTURE","each surviving accepted instruction has a durable ROB entry");
  endtask

  function automatic bit token_is_live(input logic[63:0] token);
    bit found;
    found=0;
    for(int k=0;k<ENTRIES;k++)if(dut.rob_q[k].valid&&dut.rob_q[k].token==token)found=1;
    return found;
  endfunction

  task automatic check_survivor(input logic[63:0] token,input bit expected_live);
    bit observed_live;
    observed_live=token_is_live(token);
    if(mutation=="survivor"&&!mutation_used)begin observed_live=!observed_live;mutation_used=1;end
    require(observed_live==expected_live,"B7_ADV_SURVIVOR","actual durable lifetime survival equals independent branch age relation");
  endtask

  task automatic recovery_matrix;
    logic[63:0] old_value,older,producer,consumer,branch,prime_branch,prime;
    logic[63:0] extra[$],replacement[ENTRIES];
    int producer_port,branch_port,prime_port,available,accepted;
    uop_t u;
    for(int head=0;head<ENTRIES;head++)
    for(int ns=0;ns<2;ns++)
    for(int relation=0;relation<3;relation++)
    for(int source_slot=0;source_slot<3;source_slot++)
    for(int offered=0;offered<3;offered++)
    for(int retire_old=0;retire_old<2;retire_old++)
    for(int timing=0;timing<4;timing++)begin
      current=$sformatf("head=%0d:ns=%0d:relation=%0d:source=%0d:offers=%0d:retire=%0d:timing=%0d",
        head,ns,relation,source_slot,offered,retire_old,timing);
      trace_enabled=0;reset_core();extra.delete();
      trace_enabled=head==0&&ns==0&&source_slot==0&&offered==2&&retire_old==1&&timing==2;
      if(trace_enabled)$display("CPU09_B7_ADV_TRACE_BEGIN key=%s",current);
      seed_name(bit'(ns),5,old_value);
      producer_port=ns==0?FU_MDU:FU_FP;
      // Retain one genuinely accepted, subsequently squashed request. Its
      // delayed response later rotates the result arbiter without inventing
      // an unissued token or a second response for a completed instruction.
      prime_port=timing==2?producer_port-1:FU_FP;
      send_one(op(OP_CONTROL,-1),prime_branch);wait_issue(prime_branch);
      ir=5'(1<<prime_port);send_one(op(kind_for(prime_port),-1),prime);wait_issue(prime);
      require(ledger[prime].port_id==prime_port,"B7_ADV_SETUP","priming response belongs to its actually accepted endpoint");
      ir='1;complete(prime_branch,1);drain();
      require(!ledger[prime].alive&&!ledger[prime].done&&!ledger[prime].retired,
        "B7_ADV_SETUP","priming lifetime was killed while its accepted endpoint still owes a response");
      // Seed and priming branch advanced the empty ring by exactly two. At
      // least one complete further revolution forces physical slot reuse.
      advance_ring(ENTRIES+((head+ENTRIES-2)%ENTRIES));
      require(int'(dut.head_q)==head,"B7_ADV_SETUP","independently selected wrapped physical head");
      send_one(op(ns==0?OP_MDU:OP_FP,5,bit'(ns)),older);
      if(relation==2)send_one(op(OP_CONTROL,-1),branch);
      send_one(op(ns==0?OP_MDU:OP_FP,5,bit'(ns)),producer);
      if(relation==1)send_one(op(OP_CONTROL,-1),branch);
      send_one(op(OP_ALU,6,0,5,1<<source_slot,bit'(ns)),consumer);
      if(relation==0)send_one(op(OP_CONTROL,-1),branch);
      wait_issue(older);wait_issue(producer);wait_issue(branch);
      branch_port=ledger[branch].port_id;
      require(branch_port==FU_ALU0&&ledger[producer].port_id==producer_port,
        "B7_ADV_SETUP","branch and producer use distinct actual compatible result ports");
      require(ledger[older].value!=old_value&&ledger[producer].value!=old_value&&ledger[producer].value!=ledger[older].value,
        "B7_ADV_DISTINCT","committed, older pending and younger pending versions have distinguishable bits");
      distinct_versions++;
      require(ledger[consumer].sources[source_slot]==producer&&!ledger[consumer].issued,
        "B7_ADV_CAPTURE","consumer names the younger producer and waits for its own result");
      if(retire_old!=0)complete(older);
      offer(prime);step();
      require(seen_rr[prime_port]&&!ledger[prime].retired,"B7_ADV_SETUP","legitimate delayed killed result is drained without architectural effects");
      rq[prime_port]='0;
      require(rr_model==(prime_port+1)%FU_COUNT,"B7_ADV_SETUP","result-grant history sets declared arbitration start");
      repeat(7)begin step();require(!ledger[consumer].issued,"B7_ADV_CAPTURE","waiting consumer cannot use older or committed same-name data");end
      dv=offered==0?0:(offered==1?1:3);
      di[0]=op(OP_ALU,20,0,5,1<<source_slot,bit'(ns));
      di[1]=op(OP_ALU,21,0,5,1<<source_slot,bit'(ns));
      available=ENTRIES-active.size()+retire_old;
      commit_ready=bit'(retire_old);
      if(timing==0||timing==2)begin
        offer(producer);
        if(timing==2)offer(branch,1);
        step();rq[producer_port]='0;commit_ready=0;
        require(seen_rr==5'(1<<producer_port)&&!seen_redirect,"B7_ADV_RECOVERY","producer result wins the dispatch/broadcast edge before branch recovery");
        accepted=(sa[0].valid?1:0)+(sa[1].valid?1:0);
        require(accepted==(offered<available?offered:available),"B7_ADV_PREFIX","coincident retirement/broadcast accepts exactly the available offered prefix");
        accepted_concurrent+=64'(accepted);
        for(int lane=0;lane<2;lane++)if(sa[lane].valid)begin
          extra.push_back(sa[lane].token);
          require(sa[lane].source_token[source_slot]==producer,"B7_ADV_CAPTURE","same-edge new consumer captures broadcast producer identity");
          captured_check(sa[lane].token);
        end
        require(ledger[older].retired==(retire_old!=0),"B7_ADV_MAP","older version retirement coincides with broadcast only when requested");
        if(timing==0)offer(branch,1);
        else require(rq[branch_port].valid&&rq[branch_port].token==branch&&rq[branch_port].next_pc==ledger[branch].next_pc,
          "B7_ADV_HOLD","losing branch response retains identity and redirect target");
        di[0]=op(OP_ALU,22,0,5,1<<source_slot,bit'(ns));
        di[1]=op(OP_ALU,23,0,5,1<<source_slot,bit'(ns));
      end else begin
        offer(branch,1);
        if(timing==1)offer(producer);
      end
      #1;
      require(redirect&&rr[branch_port],"B7_ADV_RECOVERY","branch broadcast, recovery and all offered dispatch lanes coexist on the sampled edge");
      step();rq[branch_port]='0;dv=0;commit_ready=0;
      require(seen_redirect&&seen_rr==5'(1<<branch_port)&&seen_ready==0&&!sa[0].valid&&!sa[1].valid,
        "B7_ADV_RECOVERY","recovery consumes the branch result and suppresses both offered allocations");
      rejected_redirect+=64'(offered);
      check_survivor(older,retire_old==0);
      check_survivor(branch,1);
      check_survivor(producer,relation!=2);
      check_survivor(consumer,relation==0);
      foreach(extra[i])begin
        check_survivor(extra[i],0);
        require(!ledger[extra[i]].issued&&!ledger[extra[i]].retired,"B7_ADV_SURVIVOR","new broadcast-edge consumers were younger than branch and lose all effects");
      end
      require(ledger[consumer].alive==(relation==0)&&!ledger[consumer].retired,
        "B7_ADV_SURVIVOR","consumer is retained only when older than the recovering branch");
      if(relation!=0)require(!ledger[consumer].issued,"B7_ADV_SURVIVOR","kill removes even newly readied held consumer before endpoint acceptance");
      if(timing==1)begin
        require(rq[producer_port].valid&&rq[producer_port].token==producer&&rq[producer_port].value==ledger[producer].value,
          "B7_ADV_HOLD","producer losing to branch keeps exactly its original result");
        step();require(seen_rr[producer_port],"B7_ADV_HOLD","losing live or stale producer result drains once after recovery");rq[producer_port]='0;
      end
      if(timing==3&&relation!=2)begin
        repeat(7)step();complete(producer);
      end
      drain();
      require(ledger[older].retired&&ledger[branch].retired,"B7_ADV_SURVIVOR","older independent work and recovering branch retire exactly once");
      require(ledger[producer].retired==(relation!=2)&&ledger[consumer].retired==(relation==0),
        "B7_ADV_SURVIVOR","precise final retirement follows producer/consumer age relation");
      require((ns==0?ax[5]:af[5])==(relation==2?ledger[older].value:ledger[producer].value),
        "B7_ADV_MAP","same-name map restoration selects older survivor or committed older version");
      for(int i=0;i<ENTRIES;i++)begin
        u=i==0?op(ns==0?OP_MDU:OP_FP,5,bit'(ns)):op(OP_ALU,6+i);
        send_one(u,replacement[i]);
      end
      require(active.size()==ENTRIES,"B7_ADV_REUSE","every physical slot is occupied by a replacement lifetime");
      if(timing==3&&relation==2)begin
        offer(producer);step();require(seen_rr[producer_port],"B7_ADV_REUSE","genuinely issued killed producer drains only after all physical slots were reused");rq[producer_port]='0;
      end
      drain();
      for(int i=0;i<ENTRIES;i++)require(ledger[replacement[i]].retired,"B7_ADV_REUSE","all replacement lifetimes retire with independent exact values");
      if(trace_enabled)$display("CPU09_B7_ADV_TRACE_END key=%s",current);
      trace_enabled=0;cell_done("recovery",current);
    end
  endtask

  initial begin
    rst_n=0;dv=0;ir=0;commit_ready=0;flush=0;di[0]='0;di[1]='0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    void'($value$plusargs("MUTATE=%s",mutation));
    @(negedge clk);
    require(ENTRIES==4||ENTRIES==8,"B7_ADV_CONFIGURATION","reviewed four/eight-entry geometry");
    recovery_matrix();
    require(cells==ENTRIES*432,"B7_ADV_CAMPAIGN","all independently enumerated simultaneous recovery cells executed");
    require(mutation=="","B7_ADV_NEGATIVE","requested checker corruption must be caught");
    $display("CPU09_B7_ADV_PASS entries=%0d cells=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d redirects=%0d stale=%0d accepted_concurrent=%0d rejected_redirect=%0d distinct_versions=%0d",
      ENTRIES,cells,checks,cycles,allocations,issues,completions,retirements,redirects,stale_count,accepted_concurrent,rejected_redirect,distinct_versions);$finish;
  end
  initial begin #1000000000;$fatal(1,"B7_ADV_TIMEOUT");end
endmodule
