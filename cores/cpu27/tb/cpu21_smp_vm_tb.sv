`timescale 1ns/1ps
module cpu21_smp_vm_tb;
  import cpu21_smp_vm_pkg::*;
  bit clk,rst_n,warm;
  always #5 clk=~clk;
  logic [1:0] cancel,canceled;
  port_in_t [1:0] bus;
  port_out_t [1:0] ret;
  logic idle;
  int cycles,queries,completions,kills,reads,seed,rng,stalls;
  bit [1:0] outstanding,physical;
  query_t saved[2];
  cpu21_smp_ptw_cluster dut(.clk_i(clk),.rst_ni(rst_n),.warm_i(warm),.cancel_i(cancel),
    .in_i(bus),.out_o(ret),.canceled_o(canceled),.idle_o(idle));
  always @(posedge clk) if(rst_n) begin
    cycles++;
    if(cycles>200000) $fatal(1,"VM_TIMEOUT");
    for(int h=0;h<2;h++) begin
      if(bus[h].valid && ret[h].ready) begin
        if(outstanding[h]) $fatal(1,"VM_REUSE");
        queries++;outstanding[h]=1;saved[h]=bus[h].q;
      end
      if(ret[h].issue && bus[h].accepted) begin
        if(physical[h] || saved[h].hint) $fatal(1,"VM_ILLEGAL_PTE");
        physical[h]=1;reads++;
      end
      if(bus[h].returned && ret[h].receive) begin
        if(!physical[h]) $fatal(1,"VM_SURPLUS");
        physical[h]=0;
      end
      if(canceled[h] || ret[h].valid) begin
        if(!outstanding[h] || (canceled[h] && ret[h].valid)) $fatal(1,"VM_NO_OWNER");
        if(canceled[h]) begin outstanding[h]=0;kills++;end
        else begin
          if(ret[h].result.tag!=saved[h].tag || ret[h].result.tval!=saved[h].va)
            $fatal(1,"VM_IDENTITY");
          if(bus[h].take) begin outstanding[h]=0;completions++;end
        end
      end
    end
  end
  function automatic query_t query(int h);
    query_t q;
    q='0;q.va=64'h40203018+64'(h)*64'h50;q.priv=1;
    q.satp=64'h8000500000080010;q.domain=7;q.tag=16'(queries+17*h);
    return q;
  endfunction
  function automatic logic [63:0] pte(int ppn,int flags);
    return (64'(ppn)<<10) | 64'(flags);
  endfunction
  function automatic logic [63:0] location(query_t q,int level);
    return ((q.satp & 64'hfffffffffff)+64'(2-level))*4096 + ((q.va>>(12+9*level)) & 511)*8;
  endfunction
  function automatic logic [63:0] expected(query_t q,int ppn,int level);
    return 64'(ppn)*4096+(q.va% (64'd1<<(12+9*level)));
  endfunction
  task automatic step();
    @(negedge clk);
  endtask
  task automatic fence(logic [1:0] who);
    {bus[1].fence,bus[0].fence}=who;step();
    bus[1].fence=0;bus[0].fence=0;
  endtask
  task automatic send(int h,query_t q);
    bus[h].q=q;bus[h].valid=1;
    #1;
    if(!ret[h].ready) $fatal(1,"VM_ACCEPT h=%0d",h);
    step();bus[h].valid=0;
  endtask
  task automatic offer(int h,int level);
    logic [63:0] addr;
    addr=location(saved[h],level);
    rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;
    repeat(int'(rng[1:0])) begin
      if(!ret[h].issue || ret[h].address!=addr) $fatal(1,"VM_STABLE_REQ");
      stalls++;step();
    end
    if(!ret[h].issue || ret[h].address!=addr)
      $fatal(1,"VM_GENERATION h=%0d level=%0d wanted=%h got=%h issue=%0d",h,level,addr,ret[h].address,ret[h].issue);
    bus[h].accepted=1;step();bus[h].accepted=0;
  endtask
  task automatic answer(int h,logic [63:0] data);
    if(!ret[h].receive) $fatal(1,"VM_NOT_WAITING");
    bus[h].pte=data;bus[h].returned=1;step();bus[h].returned=0;
  endtask
  task automatic descend(int h,int start,int leaf,int ppn,int flags);
    for(int i=start;i>=leaf;i--) begin
      offer(h,i);
      answer(h,i==leaf ? pte(ppn,flags) : pte(32'(saved[h].satp[31:0])+3-i,1));
    end
  endtask
  task automatic check(int h,logic [63:0] pa,int cause,bit drop);
    result_t value;
    value=ret[h].result;
    if(!ret[h].valid || value.fault!=(cause!=0) || int'(value.cause)!=cause ||
       value.drop!=drop || value.pa!=pa)
      $fatal(1,"VM_RESULT h=%0d va=%h pa=%h/%h cause=%d/%d drop=%d/%d valid=%d",
             h,saved[h].va,value.pa,pa,value.cause,cause,value.drop,drop,ret[h].valid);
    repeat(int'(rng[3:2])) begin
      step();stalls++;
      if(!ret[h].valid || ret[h].result!=value) $fatal(1,"VM_STABLE_RESULT");
    end
    bus[h].take=1;step();bus[h].take=0;
  endtask
  task automatic cell_hit(string name,int n);
    if(!idle || physical!=0 || outstanding!=0) $fatal(1,"VM_DRAIN %s %0d",name,n);
    $display("W20_CELL %s_%0d",name,n);
  endtask
  task automatic stale_walks();
    query_t q;
    int cells,old;
    for(int scope=1;scope<=3;scope++) for(int leaf=0;leaf<3;leaf++)
      for(int level=leaf;level<=2;level++) for(int same=0;same<2;same++) begin
        fence(3);q=query(0);send(0,q);
        for(int k=2;k>level;k--) begin offer(0,k);answer(0,pte('h80013-k,1));end
        offer(0,level);
        old=int'(ret[0].counts.restarts);
        if(same==0) begin fence(2'(scope));repeat(3) step();end
        else {bus[1].fence,bus[0].fence}=2'(scope);
        answer(0,level==leaf ? pte('h80000,'hcf) : pte('h90000,1));
        bus[0].fence=0;bus[1].fence=0;
        if(ret[0].valid && !ret[0].result.fault) $fatal(1,"VM_REVOKED_READ");
        if(!ret[0].issue || int'(ret[0].counts.restarts)!=old+1) $fatal(1,"VM_GENERATION");
        // The new mapping is execute-only. A stale leaf would grant a read.
        descend(0,2,leaf,'hc0000,'hc9);check(0,0,13,0);
        q.execute=1;send(0,q);check(0,expected(q,'hc0000,leaf),0,0);
        cell_hit("fence",cells);cells++;
      end
    // A previously offered result cannot escape a later fence while stalled.
    fence(3);q=query(0);send(0,q);descend(0,2,1,'h80000,'hcf);
    fence(1);descend(0,2,0,'h80203,'hc3);check(0,expected(q,'h80203,0),0,0);
    q.va+=4096;send(0,q);descend(0,0,0,'h80204,'hc3);check(0,expected(q,'h80204,0),0,0);
    q.domain++;send(0,q);descend(0,2,0,'h80001,'hc3);check(0,expected(q,'h80001,0),0,0);
  endtask
  task automatic join_cases();
    query_t a,b;
    int prior;
    for(int c=0;c<36;c++) begin
      int lev,drop,flags;
      lev=(c/3)%3;drop=c%3;
      // Bit groups of nine select global and ASID reuse independently.
      flags=(c/9)%2==1 ? 'he3 : 'hc3;
      fence(3);a=query(0);b=query(1);b.store=1;
      prior=int'(ret[1].counts.merged);
      send(0,a);offer(0,2);send(1,b);
      if(int'(ret[1].counts.merged)!=prior+1 || ret[1].issue) $fatal(1,"VM_MERGE");
      if(drop!=0) begin cancel=2'(drop);step();cancel=0;end
      if(lev==2) answer(0,pte('h80000,flags));
      else begin
        answer(0,pte('h80011,1));descend(0,1,lev,'h80000,flags);
      end
      if(drop!=1) check(0,expected(a,'h80000,lev),0,0);
      if(drop!=2) check(1,0,15,0);
      if(c>=18) begin
        // Identical ASID but different root must miss even for a global entry.
        a.satp+=8;send(1,a);descend(1,2,lev,'hc0000,'hcf);
        check(1,expected(a,'hc0000,lev),0,0);
      end else begin
        a.satp+=64'h100000000000;send(1,a);
        if((c/9)%2==0) descend(1,2,lev,'h80000,'hc3);
        check(1,expected(a,'h80000,lev),0,0);
      end
      cell_hit("join",c);
    end
    fence(3);a=query(0);b=query(1);b.va+=64'h40000000;
    send(0,a);send(1,b);offer(0,2);offer(1,2);
    if(physical!=3) $fatal(1,"VM_OVERLAP");
    answer(1,pte('hc0000,'hcf));check(1,expected(b,'hc0000,2),0,0);
    answer(0,pte('h80000,'hcf));check(0,expected(a,'h80000,2),0,0);
    // An old shared key must be invisible to both private PMP contexts.
    fence(3);a=query(0);a.domain=0;send(0,a);offer(0,2);fence(2);
    answer(0,pte('h80000,'hcf));descend(0,2,2,'h80000,'hcf);
    check(0,expected(a,'h80000,2),0,0);
    for(int h=0;h<2;h++) begin
      a.domain=17'h10000+17'(h);send(h,a);
      descend(h,2,2,'hc0000,'hc9);check(h,0,13,0);
    end
    a=query(0);
    // A merged invalid leaf yields per-request causes and tvals.
    fence(3);b=query(1);b.execute=1;send(0,a);send(1,b);
    offer(0,2);answer(0,0);check(1,0,12,0);check(0,0,13,0);
  endtask
  task automatic permissions();
    query_t q,b;
    bit ok,user_page;
    int rights,kind,flags,fault,prior;
    // Independently decode each legal leaf. Prime the cache with a real
    // request before attempting the corresponding speculative operation.
    for(int c=0;c<192;c++) begin
      fence(3);q=query(0);kind=c%3;rights=(c/3)%8;
      q.priv=2'((c/24)%2);user_page=1'((c/48)%2);
      q.store=kind==1;q.execute=kind==2;
      flags=(rights<<1) | 'hc1 | (user_page ? 16 : 0);
      ok=rights[kind] && (!rights[1] || rights[0]) && user_page==(q.priv==0);
      fault=q.execute ? 12 : q.store ? 15 : 13;
      send(0,q);descend(0,2,0,'h80005,flags);
      check(0,ok ? expected(q,'h80005,0) : 0,ok ? 0 : fault,0);
      if(c>=96) begin
        q.hint=1;prior=reads;ok=ok && !q.store;
        send(1,q);check(1,ok ? expected(q,'h80005,0) : 0,0,!ok);
        if(reads!=prior) $fatal(1,"VM_SPEC_PTE");
      end
      cell_hit("perm",c);
    end
    // Physical denial before issue versus an access error after issue.
    // A hint to the same page must neither join nor start a new walk.
    for(int c=0;c<18;c++) begin
      fence(3);q=query(0);q.execute=c%3==2;q.store=c%3==1;
      kind=(c/3)%3;
      send(0,q);
      for(int k=2;k>kind;k--) begin offer(0,k);answer(0,pte('h80013-k,1));end
      b=q;b.hint=1;send(1,b);check(1,0,0,1);
      if(c<9) begin bus[0].denied=1;step();bus[0].denied=0;end
      else begin offer(0,kind);bus[0].error=1;answer(0,0);bus[0].error=0;end
      check(0,0,q.execute ? 1 : q.store ? 7 : 5,0);
      cell_hit("walk",c);
    end
    fence(3);q=query(0);send(0,q);descend(0,2,0,'h10000,'hcf);
    check(0,expected(q,'h10000,0),0,0);
    q.hint=1;send(1,q);check(1,0,0,1);
    fence(3);q=query(0);q.mxr=1;q.sum=1;
    send(0,q);descend(0,2,0,'h80000,'hd9);check(0,expected(q,'h80000,0),0,0);
    q.execute=1;send(1,q);check(1,0,12,0);
    fence(3);q=query(0);send(0,q);descend(0,2,2,'h80001,'hcf);check(0,0,13,0);
    send(0,q);descend(0,2,2,'h80000,'h8f);check(0,0,13,0);
    fence(2);q.store=1;send(0,q);descend(0,2,2,'h80000,'h4f);check(0,0,15,0);
    q.va[63]=1;send(0,q);check(0,0,15,0);
  endtask
  task automatic resets();
    query_t q,b;
    int state_kind;
    for(int c=0;c<8;c++) begin
      state_kind=c%4;
      fence(3);q=query(0);send(0,q);
      if(state_kind!=0) offer(0,2);
      if(state_kind==2) answer(0,pte('h80000,'hcf));
      if(state_kind==3) begin b=query(1);send(1,b);end
      warm=1;
      if(state_kind==0) bus[0].accepted=1;
      if(state_kind==1 || state_kind==3) begin
        bus[0].pte=pte('h80000,'hcf);
        bus[0].returned=c>=4;
      end
      step();warm=0;bus[0].accepted=0;bus[0].returned=0;
      if(physical[0]) begin
        if(c<4) repeat(5) step();
        answer(0,pte('h80000,'hcf));
      end
      // A stray old beat with no new owner must be inert.
      bus[0].returned=1;step();bus[0].returned=0;
      q.tag++;send(0,q);descend(0,2,2,'hc0000,'hc9);check(0,0,13,0);
      cell_hit("warm",c);
    end
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=20;
    rng=seed;bus='0;cancel=0;
    repeat(4) step();rst_n=1;
    stale_walks();join_cases();permissions();resets();
    if(queries!=completions+kills || reads!=ret[0].counts.reads+ret[1].counts.reads ||
       ret[0].counts.prefixes==0 || ret[0].counts.restarts<36 ||
       ret[1].counts.merged<36 || ret[1].counts.blocked==0) $fatal(1,"VM_ACCOUNTING");
    $display("W20_TRANSLATE seed=%0d queries=%0d completions=%0d kills=%0d reads=%0d stalls=%0d restarts=%0d merged=%0d pwc=%0d",
             seed,queries,completions,kills,reads,stalls,ret[0].counts.restarts,
             ret[1].counts.merged,ret[0].counts.prefixes);
    $finish;
  end
endmodule
