// Additional CPU8 G007 products. The surrounding observer comes verbatim from
// the previously reviewed accepted-program ledger, with renamed diagnostics.
// Expected source identities, values, retirement and occupancy are computed
// from accepted instructions and external responses, never DUT helper functions.
  task automatic store_capture_check(input logic[63:0] token);
    bit found,observed_ready,expected_ready;
    found=0;
    for(int k=0;k<ENTRIES;k++)if(dut.q[k].valid&&dut.q[k].token==token)begin
      require(!found,"B7_ADV_STORE_CAPTURE","one live store owner");found=1;
      for(int s=0;s<2;s++)begin
        expected_ready=ledger[token].sources[s]==0||ledger[ledger[token].sources[s]].done;
        observed_ready=dut.q[k].ready[s];
        if(mutation=="readiness"&&!mutation_used)begin observed_ready=!observed_ready;mutation_used=1;end
        require(observed_ready==expected_ready,"B7_ADV_STORE_CAPTURE","address and data readiness independently match their own accepted producer");
        require(dut.q[k].source_token[s]==ledger[token].sources[s],"B7_ADV_STORE_CAPTURE","address and data retain separate producer identities");
        if(expected_ready)require(dut.q[k].operand[s]==ledger[token].operands[s],"B7_ADV_STORE_CAPTURE","captured store operand matches its independent architectural version");
      end
    end
    require(found,"B7_ADV_STORE_CAPTURE","store readiness was observed on a live entry");
  endtask

  task automatic store_readiness_matrix;
    logic[63:0] branch,producer[2],store_token,old_value[2];
    uop_t u;
    int release_count,source_index,wait_cycles;
    for(int pending=0;pending<4;pending++)
    for(int first=0;first<(pending==3?2:1);first++)
    for(int wait_kind=0;wait_kind<3;wait_kind++)
    for(int squash=0;squash<2;squash++)begin
      current=$sformatf("pending=%0d:first=%0d:wait=%0d:squash=%0d",pending,first,wait_kind,squash);
      reset_core();
      seed_name(0,1,old_value[0]);seed_name(0,2,old_value[1]);
      send_one(op(OP_CONTROL,-1),branch);
      for(int s=0;s<2;s++)begin
        producer[s]=0;
        if((pending&(1<<s))!=0)begin
          send_one(op(s==0?OP_MDU:OP_ALU,s+1),producer[s]);
          require(ledger[producer[s]].value!=old_value[s],"B7_ADV_STORE_CAPTURE","pending address/data values differ from old architectural values");
        end
      end
      u=op(OP_SERIAL,-1);u.source_used=3;u.source_reg[0]=1;u.source_reg[1]=2;
      u.insn=32'h0020b023;u.raw=u.insn; // sd x2,0(x1)
      send_one(u,store_token);store_capture_check(store_token);
      wait_issue(branch);
      wait_cycles=wait_kind==0?0:(wait_kind==1?1:7);
      release_count=pending==3?2:(pending==0?0:1);
      for(int release_no=0;release_no<release_count;release_no++)begin
        source_index=pending==3?(release_no==0?first:1-first):(pending==1?0:1);
        repeat(wait_cycles)begin
          step();store_capture_check(store_token);
          require(!ledger[store_token].issued,"B7_ADV_STORE_ORDER","store cannot issue behind unresolved older branch and producers");
        end
        complete(producer[source_index]);store_capture_check(store_token);
      end
      repeat(wait_cycles+1)begin
        step();store_capture_check(store_token);
        require(!ledger[store_token].issued,"B7_ADV_STORE_ORDER","ready address and data do not authorize a speculative store");
      end
      complete(branch,bit'(squash));commit_ready=1;
      if(squash!=0)begin
        drain();
        require(!ledger[store_token].issued&&!ledger[store_token].retired,"B7_ADV_STORE_ORDER","redirect kills store before any serial request or memory effect");
        require(ax[1]==old_value[0]&&ax[2]==old_value[1],"B7_ADV_STORE_ORDER","completed younger source producers do not change architectural state");
      end else begin
        wait_issue(store_token);
        for(int s=0;s<2;s++)if(producer[s]!=0)
          require(ledger[producer[s]].retired,"B7_ADV_STORE_ORDER","each pending source producer retired before head-only store service");
        ledger[store_token].mem_valid=1;ledger[store_token].mem_write=1;
        ledger[store_token].mem_addr=ledger[store_token].operands[0];
        ledger[store_token].mem_wdata=ledger[store_token].operands[1];
        ledger[store_token].mem_mask=8'hff;
        complete(store_token);drain();
        require(ledger[store_token].retired,"B7_ADV_STORE_ORDER","successful store retires with independently checked address/data metadata");
      end
      cell_done("store",current);
    end
  endtask

  task automatic full_redirect_matrix;
    logic[63:0] owners[ENTRIES],replacement[ENTRIES];
    longint unsigned before_retire;
    int mask_bit,killed_pending;
    uop_t u;
    for(int head=0;head<ENTRIES;head++)
    for(int branch_age=0;branch_age<ENTRIES;branch_age++)
    for(int done_mask=0;done_mask<(1<<(ENTRIES-1));done_mask++)
    for(int offered=0;offered<3;offered++)
    for(int retire_enable=0;retire_enable<2;retire_enable++)begin
      current=$sformatf("head=%0d:branch=%0d:done=%0d:offers=%0d:commit=%0d",head,branch_age,done_mask,offered,retire_enable);
      reset_core();advance_ring(head);
      for(int age=0;age<ENTRIES;age++)begin
        u=op(age==branch_age?OP_CONTROL:OP_ALU,age+1);
        send_one(u,owners[age]);
      end
      for(int age=0;age<ENTRIES;age++)wait_issue(owners[age]);
      mask_bit=0;
      for(int age=0;age<ENTRIES;age++)if(age!=branch_age)begin
        if((done_mask&(1<<mask_bit))!=0)complete(owners[age]);
        mask_bit++;
      end
      require(active.size()==ENTRIES&&int'(dbg.occupancy)==ENTRIES&&int'(dut.head_q)==head,
        "B7_ADV_FULL_REDIRECT","full queue and selected physical head observed before redirect");
      dv=offered==0?0:(offered==1?1:3);di[0]=op(OP_ALU,20);di[1]=op(OP_ALU,21);
      step();require(seen_ready==0&&!sa[0].valid&&!sa[1].valid,"B7_ADV_FULL_REDIRECT","full queue rejects zero/one/two dispatch offers before recovery");
      before_retire=retirements;commit_ready=bit'(retire_enable);
      offer(owners[branch_age],1);
      #1;
      require(int'(dbg.occupancy)==ENTRIES&&redirect,"B7_ADV_FULL_REDIRECT","full registered occupancy and branch redirect coexist on the sampled dispatch edge");
      step();rq[ledger[owners[branch_age]].port_id]='0;dv=0;commit_ready=0;
      require(seen_redirect&&seen_ready==0&&!sa[0].valid&&!sa[1].valid,"B7_ADV_FULL_REDIRECT","redirect suppresses both offered dispatch lanes even if retirement or squash frees entries");
      require(active.size()==branch_age+1-int'(retirements-before_retire),"B7_ADV_FULL_REDIRECT","surviving queue is exactly the independent older prefix plus branch");
      killed_pending=0;
      for(int age=branch_age+1;age<ENTRIES;age++)begin
        require(!ledger[owners[age]].alive&&!ledger[owners[age]].retired,"B7_ADV_FULL_REDIRECT","every younger completed or pending owner is killed without retirement");
        if(!ledger[owners[age]].done)killed_pending++;
      end
      drain();
      // Reuse every queue slot and every architectural name before presenting
      // legitimate late results belonging to killed, previously launched work.
      for(int age=0;age<ENTRIES;age++)send_one(op(OP_ALU,age+1),replacement[age]);
      require(active.size()==ENTRIES,"B7_ADV_FULL_REDIRECT","all killed names and circular slots can be allocated again");
      for(int age=branch_age+1;age<ENTRIES;age++)if(!ledger[owners[age]].done)begin
        int p;
        p=ledger[owners[age]].port_id;offer(owners[age]);step();
        require(seen_rr[p],"B7_ADV_FULL_REDIRECT","late killed response is drained after full slot reuse");rq[p]='0;
      end
      drain();
      for(int age=0;age<ENTRIES;age++)require(ledger[replacement[age]].retired,"B7_ADV_FULL_REDIRECT","each new owner survives old responses and retires exactly once");
      cell_done("full",current);
    end
  endtask

  initial begin
    rst_n=0;dv=0;ir=0;commit_ready=0;flush=0;di[0]='0;di[1]='0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    void'($value$plusargs("MUTATE=%s",mutation));void'($value$plusargs("SUITE=%s",which));
    @(negedge clk);
    require(ENTRIES==4||ENTRIES==8,"B7_ADV_CONFIGURATION","reviewed four/eight-entry geometry");
    require(which=="all"||which=="store"||which=="full","B7_ADV_CONFIGURATION","known campaign selection");
    if(which=="all"||which=="store")store_readiness_matrix();
    if(which=="all"||which=="full")full_redirect_matrix();
    require(cells==((which=="full"?0:30)+(which=="store"?0:ENTRIES*ENTRIES*(1<<(ENTRIES-1))*6)),"B7_ADV_CAMPAIGN","all independently enumerated adversarial cells executed");
    require(mutation=="","B7_ADV_NEGATIVE","requested checker corruption must be caught");
    $display("CPU08_B7_ADV_PASS entries=%0d cells=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d redirects=%0d stale=%0d",ENTRIES,cells,checks,cycles,allocations,issues,completions,retirements,redirects,stale_count);$finish;
  end
  initial begin #1000000000;$fatal(1,"B7_ADV_TIMEOUT");end
endmodule
