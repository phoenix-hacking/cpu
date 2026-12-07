`timescale 1ns/1ps
// Byte-address reference model with independent dynamic-age and physical-alias
// rules. Translation/data responders deliberately complete out of order.
module cpu11_lsq_tb #(parameter int ENTRIES=8,SSIT_ENTRIES=8,AGING_INTERVAL=32);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t live[ENTRIES];memory_policy_t policy;
  logic snoop,tx_valid,tx_ready,tx_rsp_valid,tx_rsp_ready,data_valid,data_ready,data_rsp_valid,data_rsp_ready;
  logic[63:0] snoop_addr,issue_token,replay_token,replay_pc;logic issue,replay;
  translate_req_t tx;translate_rsp_t tx_rsp;data_req_t data;data_rsp_t data_rsp;
  result_t result;logic result_ready;
  memory_event_t event_record,completion,replay_event,translation;
  memory_debug_t debug_state;
  cpu11_lsq #(.ENTRIES(ENTRIES),.SSIT_ENTRIES(SSIT_ENTRIES),.AGING_INTERVAL(AGING_INTERVAL)) dut(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(policy),.live_i(live),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(result),.result_ready_i(result_ready),.issue_o(issue),.issue_token_o(issue_token),.replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_record),.completion_o(completion),.replay_o(replay_event),.translation_o(translation),.debug_o(debug_state));
  typedef struct packed {
    bit alive,store,translated,offered,executed,issued,done,fault,fp;
    logic[63:0] token,pc,va,pa,value,cause,tval,word;
    logic[2:0] f3;logic[7:0] mask;
    logic[7:0][63:0] providers;
    int xdelay,ddelay;
  } record_t;
  typedef struct packed {int left;translate_rsp_t response;} xjob_t;
  typedef struct packed {int left;data_rsp_t response;} djob_t;
  record_t ledger[longint unsigned];xjob_t xjobs[$];djob_t djobs[$];
  logic[7:0] memory[longint unsigned];
  logic[63:0] next_token=1,checks,cycles,issues,results,loads,stores,killed,stale_results,translations,violations,snoop_replays;
  logic[63:0] forwarded,partial,full_forward,unknown_bypass,policy_cases[3],readiness_cases,alias_cases,permission_cases;
  logic[63:0] store_set_waits,stale_lfst,aging_cases,collision_cases,serial_cases,reset_cases,random_cases,held_cases;
  logic[63:0] last_cutoff,last_violation_store,width_cases,return_races;
  logic[27:0] width_cells;logic[2:0] overlap_cells;
  bit tx_block,data_block,result_block,random_timing,auto_recover=1;
  bit mutate_overlap,mutate_lfst,mutated;
  int unsigned seed=1,rng=1;
  function automatic int unsigned random_word();rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;return rng;endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;if(!condition)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);
  endtask
  function automatic logic[7:0] mask_for(input logic[2:0] f3,input logic[63:0] address);
    logic[7:0] m;m=0;for(int b=0;b<8;b++)if(b>=int'(address[2:0])&&b<int'(address[2:0])+(1<<f3[1:0]))m[b]=1;return m;
  endfunction
  function automatic logic[63:0] backing_word(input logic[63:0] address);
    logic[63:0] w;w=0;for(int b=0;b<8;b++)if(memory.exists((address&~64'd7)+64'(b)))w[b*8+:8]=memory[(address&~64'd7)+64'(b)];return w;
  endfunction
  task automatic put_word(input logic[63:0] address,value);
    for(int b=0;b<8;b++)memory[(address&~64'd7)+64'(b)]=value[b*8+:8];
  endtask
  function automatic logic[63:0] extended(input record_t r,input logic[63:0] word);
    logic[63:0] v;int bits;v=word>>(int'(r.pa[2:0])*8);bits=8<<r.f3[1:0];
    if(r.fp)return r.f3==2?{32'hffffffff,v[31:0]}:v;
    if(bits==64)return v;
    v=v&((64'd1<<bits)-1);
    if(!r.f3[2]&&v[bits-1])v|=~((64'd1<<bits)-1);
    return v;
  endfunction
  task automatic providers_for(input logic[63:0] token,output logic[7:0][63:0] owners,output logic[63:0] word,output logic[7:0] forward_mask);
    record_t l,s;logic[63:0] byte_addr;
    l=ledger[token];owners='0;word=backing_word(l.pa);forward_mask=0;
    // This oracle searches byte addresses, not the DUT's aligned-word/mask loop.
    for(int by=0;by<8;by++)begin
      byte_addr=(l.pa&~64'd7)+64'(by);
      foreach(ledger[t])begin
        s=ledger[t];
        if(s.alive&&s.store&&s.translated&&!s.fault&&t<token&&
           byte_addr>=s.pa&&byte_addr<s.pa+(64'd1<<s.f3[1:0])&&t>owners[by])begin
          owners[by]=t;word[by*8+:8]=8'(s.value>>(8*int'(byte_addr-s.pa)));forward_mask[by]=1;
        end
      end
    end
  endtask
  function automatic bit is_live(input logic[63:0] token);
    return ledger.exists(token)&&ledger[token].alive;
  endfunction
  task automatic kill_from(input logic[63:0] cutoff);
    for(int i=0;i<ENTRIES;i++)if(live[i].valid&&live[i].token>=cutoff)begin
      if(ledger.exists(live[i].token))ledger[live[i].token].alive=0;
      live[i]='0;killed++;
    end
  endtask
  task automatic perform_tick();
    int xi,di;logic[63:0] expected_replay,violator,observed_replay,observed_word;
    logic[7:0][63:0] owners;logic[7:0] fm;record_t r,s;
    xjob_t xj;djob_t dj;bit overlap,unknown;logic[63:0] t;
    @(negedge clk);
    tx_ready=!tx_block&&(!random_timing||random_word()%4!=0);
    data_ready=!data_block&&(!random_timing||random_word()%4!=0);
    result_ready=!result_block&&(!random_timing||random_word()%3!=0);
    xi=-1;di=-1;
    foreach(xjobs[i])if(xjobs[i].left==0)xi=i;
    foreach(djobs[i])if(djobs[i].left==0)di=i;
    tx_rsp_valid=xi>=0;tx_rsp=xi>=0?xjobs[xi].response:'0;
    data_rsp_valid=di>=0;data_rsp=di>=0?djobs[di].response:'0;
    #1;
    // A held request is an irrevocable offer. Capture its known providers before
    // allowing a newly resolving older store to change the reference search.
    if(data_valid&&is_live(data.token)&&!ledger[data.token].offered)begin
      providers_for(data.token,owners,observed_word,fm);
      ledger[data.token].offered=1;ledger[data.token].providers=owners;ledger[data.token].word=observed_word;
    end
    expected_replay=0;violator=0;
    if(tx_rsp_valid&&!tx_rsp.fault&&is_live(tx_rsp.token)&&ledger[tx_rsp.token].store)begin
      s=ledger[tx_rsp.token];
      foreach(ledger[lt])if(ledger[lt].alive&&!ledger[lt].store&&!ledger[lt].fault&&(ledger[lt].executed||ledger[lt].offered)&&lt>s.token)begin
        r=ledger[lt];overlap=0;
        for(int by=0;by<8;by++)if((r.pa&~64'd7)+64'(by)>=s.pa&&(r.pa&~64'd7)+64'(by)<s.pa+(64'd1<<s.f3[1:0])&&s.token>r.providers[by])overlap=1;
        if(overlap&&(expected_replay==0||lt<expected_replay))begin expected_replay=lt;violator=s.token;end
      end
    end
    if(snoop)foreach(ledger[lt])if(ledger[lt].alive&&!ledger[lt].store&&!ledger[lt].fault&&(ledger[lt].executed||ledger[lt].offered)&&ledger[lt].pa[63:4]==snoop_addr[63:4])
      if(expected_replay==0||lt<expected_replay)begin expected_replay=lt;violator=0;end
    observed_replay=replay?replay_token:0;
    if(mutate_overlap&&!mutated&&expected_replay!=0)begin observed_replay=0;mutated=1;end
    require(observed_replay==expected_replay,"CPU11_LSQ_OVERLAP",$sformatf("oldest physical violation actual=%0d expected=%0d",observed_replay,expected_replay));
    if(expected_replay!=0)begin
      if(data_rsp_valid&&data_rsp.token==expected_replay)return_races++;
      require(replay_pc==ledger[expected_replay].pc&&replay_event.related_token==violator,"CPU11_LSQ_REPLAY_IDENTITY","dynamic load and causal store");
      last_cutoff=expected_replay;last_violation_store=violator;if(violator!=0)violations++;else snoop_replays++;
    end
    if(tx_rsp_valid)begin
      if(is_live(tx_rsp.token))begin
        ledger[tx_rsp.token].translated=1;ledger[tx_rsp.token].fault|=tx_rsp.fault;
        if(tx_rsp.fault)begin ledger[tx_rsp.token].cause=tx_rsp.cause;ledger[tx_rsp.token].tval=tx_rsp.tval;end
        require(translation.valid&&translation.token==tx_rsp.token&&translation.fault==tx_rsp.fault,"CPU11_LSQ_TRANSLATION_EVENT","exact response owner/fault");
      end
      xjobs.delete(xi);
    end
    if(data_rsp_valid)djobs.delete(di);
    if(tx_valid&&tx_ready)begin
      require(ledger.exists(tx.token),"CPU11_LSQ_TRANSLATE_OWNER","unknown token");r=ledger[tx.token];
      require(tx.va==r.va&&tx.store==r.store&&tx.size=={1'b0,r.f3[1:0]},"CPU11_LSQ_TRANSLATE_FIELDS","address access class or size");
      xj='0;xj.left=r.xdelay;xj.response.token=r.token;xj.response.pa=r.pa;
      xj.response.fault=r.fault;xj.response.cause=r.cause;xj.response.tval=r.tval;xjobs.push_back(xj);translations++;
    end
    if(event_record.valid)begin
      t=event_record.token;require(is_live(t),"CPU11_LSQ_LAUNCH_OWNER","dead speculative instruction launched");r=ledger[t];
      require(!r.fault&&event_record.pa==r.pa&&event_record.mask==r.mask&&event_record.store==r.store,"CPU11_LSQ_LAUNCH_FIELDS","physical bytes/class");
      if(!r.store)begin
        if(r.offered)begin owners=r.providers;observed_word=r.word;fm=0;for(int by=0;by<8;by++)fm[by]=owners[by]!=0;end
        else providers_for(t,owners,observed_word,fm);
        require(event_record.byte_source==owners&&event_record.forward_mask==fm,"CPU11_LSQ_BYTE_AGE","each byte from youngest older physical store");
        require(!event_record.forwarded||fm!=0,"CPU11_LSQ_FORWARD_EVENT","forwarding classification");
        ledger[t].providers=owners;ledger[t].word=observed_word;ledger[t].executed=1;loads++;
        if(fm!=0)forwarded++;if(fm!=0&&fm!=8'hff)partial++;if(fm==8'hff)full_forward++;
        unknown=0;foreach(ledger[st])if(ledger[st].alive&&ledger[st].store&&st<t&&!ledger[st].translated)unknown=1;
        if(unknown)begin require(policy!=MEM_CONSERVATIVE,"CPU11_LSQ_CONSERVATIVE","load passed unknown older store");unknown_bypass++;end
      end else begin
        bit head;head=0;for(int i=0;i<ENTRIES;i++)if(live[i].token==t&&live[i].head)head=1;
        require(head&&event_record.head,"CPU11_LSQ_IRREVERSIBLE_HEAD","store authorization before head");stores++;
      end
    end
    if(data_valid&&data_ready)begin
      require(ledger.exists(data.token),"CPU11_LSQ_DATA_OWNER","unknown transport");r=ledger[data.token];
      dj='0;dj.left=r.ddelay;dj.response.token=data.token;
      dj.response.response.rdata=r.store?0:backing_word(r.pa);
      if(r.store)begin
        require(is_live(r.token),"CPU11_LSQ_KILLED_STORE","killed instruction changed memory");
        for(int by=0;by<8;by++)if(r.mask[by])memory[(r.pa&~64'd7)+64'(by)]=8'(r.value>>(8*(by-int'(r.pa[2:0]))));
      end
      djobs.push_back(dj);
    end
    if(issue)begin
      if(is_live(issue_token))begin require(!ledger[issue_token].issued,"CPU11_LSQ_DUPLICATE_ISSUE","dynamic owner launched twice");ledger[issue_token].issued=1;issues++;end
    end
    if(result.valid&&result_ready)begin
      require(ledger.exists(result.token),"CPU11_LSQ_RESULT_OWNER","unknown result token");r=ledger[result.token];
      if(r.alive)begin
        require(r.issued&&!r.done,"CPU11_LSQ_RESULT_LIFETIME","completion without unique launch");
        require(result.fault==r.fault,"CPU11_LSQ_FAULT","precise fault classification");
        if(r.fault)require(result.cause==r.cause&&result.tval==r.tval&&!result.mem_valid,"CPU11_LSQ_FAULT","fault identity and no effects");
        else begin
          require(result.mem_valid&&result.mem_addr==r.pa&&result.mem_mask==r.mask&&result.mem_write==r.store,"CPU11_LSQ_RESULT_BYTES","memory identity");
          if(!r.store)require(result.value==extended(r,r.word)&&result.mem_rdata==r.word,"CPU11_LSQ_VALUE",$sformatf("token=%0d actual=%h expected=%h full=%h",r.token,result.value,extended(r,r.word),r.word));
          else require(result.mem_wdata==r.value<<(8*int'(r.pa[2:0])),"CPU11_LSQ_STORE_VALUE","lane aligned write data");
        end
        ledger[result.token].done=1;results++;
      end else stale_results++;
    end
    foreach(xjobs[i])if(xjobs[i].left>0)xjobs[i].left--;
    foreach(djobs[i])if(djobs[i].left>0)djobs[i].left--;
    @(posedge clk);#1;cycles++;
    if(expected_replay!=0&&auto_recover)kill_from(expected_replay);
    require(cycles<40000,"CPU11_LSQ_TIMEOUT","campaign bound");
  endtask
  mailbox #(bit) steps=new(1),acks=new(1);
  initial forever begin bit b;steps.get(b);perform_tick();acks.put(b);end
  task automatic tick();bit b;steps.put(1);acks.get(b);endtask
  task automatic idle(input int n);repeat(n)tick();endtask
  task automatic add(input int slot,input bit writing,input logic[2:0] f3,input logic[63:0] pc,va,pa,value,
    input bit address_ready,data_ready_now,head,input int xd,dd,output logic[63:0] token);
    record_t r;uop_t u;
    require(!live[slot].valid,"CPU11_LSQ_DRIVER_SLOT","driver overwrites live owner");
    token=next_token++;r='0;r.alive=1;r.token=token;r.pc=pc;r.va=va;r.pa=pa;r.value=value;r.f3=f3;r.store=writing;r.mask=mask_for(f3,pa);r.xdelay=xd;r.ddelay=dd;
    if((va&((64'd1<<f3[1:0])-1))!=0)begin r.fault=1;r.cause=writing?6:4;r.tval=va;end
    ledger[token]=r;u='0;u.pc=pc;u.length=4;u.insn=(writing?32'h23:32'h03)|(32'(f3)<<12);u.raw=u.insn;u.kind=OP_SERIAL;
    live[slot]='0;live[slot].valid=1;live[slot].token=token;live[slot].uop=u;live[slot].head=head;
    live[slot].source_ready={1'b1,data_ready_now,address_ready};live[slot].operand[0]=va;live[slot].operand[1]=value;
  endtask
  task automatic await_done(input logic[63:0] token);
    int n;n=0;while(!ledger[token].done&&ledger[token].alive)begin tick();n++;require(n<250,"CPU11_LSQ_WAIT",$sformatf("token=%0d",token));end
  endtask
  task automatic clear_live();
    kill_from(0);idle(4);
    while(xjobs.size()!=0||djobs.size()!=0||tx_valid||data_valid||result.valid)tick();
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;tx_block=0;data_block=0;result_block=0;snoop=0;snoop_addr=0;
    tx_ready=0;data_ready=0;result_ready=0;tx_rsp_valid=0;data_rsp_valid=0;tx_rsp='0;data_rsp='0;
    for(int i=0;i<ENTRIES;i++)live[i]='0;
    xjobs.delete();djobs.delete();ledger.delete();repeat(2)@(posedge clk);#1;rst_n=1;reset_cases++;tick();
  endtask
  task automatic train_pair(input logic[63:0] store_pc,load_pc,output logic[63:0] st,ld);
    add(0,1,3,store_pc,64'h1000,64'h80000200,64'h1122334455667788,0,1,0,0,0,st);
    add(1,0,3,load_pc,64'h2000,64'h80000200,0,1,1,0,0,0,ld);
    await_done(ld);live[0].source_ready[0]=1;
    while(ledger[ld].alive)tick();require(last_cutoff==ld&&last_violation_store==st,"CPU11_LSQ_TRAIN","late exact alias triggers oldest replay");
    clear_live();
  endtask
  initial begin : campaign
    logic[63:0] a,b,c,d,e,old_issues,old_waits;bit observed_release;logic[7:0][63:0] own;logic[63:0] word;logic[7:0] fm;
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;
    mutate_overlap=$test$plusargs("MUTATE_OVERLAP");mutate_lfst=$test$plusargs("MUTATE_LFST");
    policy=MEM_BLIND;reset_machine();put_word(64'h80000100,64'h9988776655443322);put_word(64'h80000200,64'hfedcba9876543210);
    // All policies must converge after resolving an independent older store.
    for(int p=0;p<3;p++)begin
      policy=memory_policy_t'(p);
      add(0,1,3,64'h80000000,64'h1000,64'h80000200,64'h99,0,1,0,0,0,a);
      add(1,0,3,64'h80000004,64'h2000,64'h80000100,0,1,1,0,0,0,b);idle(14);
      require(ledger[b].done==(p!=0),"CPU11_LSQ_POLICY_WAIT","independent ready load waiting policy");
      live[0].source_ready[0]=1;await_done(b);policy_cases[p]++;clear_live();
    end
    policy=MEM_BLIND;
    // Word plus newer byte, including a still-younger store that must not supply.
    add(0,1,2,64'h80000010,64'h1000,64'h80000100,64'h44332211,1,1,0,0,0,a);
    add(1,1,0,64'h80000014,64'h1001,64'h80000101,64'haa,1,1,0,0,0,b);idle(6);
    add(2,0,6,64'h80000018,64'h2000,64'h80000100,0,1,1,0,0,0,c);
    add(3,1,2,64'h8000001c,64'h3000,64'h80000100,64'hdeadbeef,1,1,0,0,0,d);await_done(c);
    require(extended(ledger[c],ledger[c].word)==64'h4433aa11,"CPU11_LSQ_MIXED_BYTES","word/byte youngest older merge");clear_live();
    // Fully forwarded doubleword has no lower memory request.
    add(0,1,3,64'h80000020,64'h1000,64'h80000100,64'h8877665544332211,1,1,0,0,0,a);idle(5);
    add(1,0,3,64'h80000024,64'h2000,64'h80000100,0,1,1,0,0,0,b);await_done(b);clear_live();
    // Address-ready/data-late store blocks only its matching load.
    add(0,1,3,64'h80000030,64'h1000,64'h80000100,64'h1234,1,0,0,0,0,a);
    add(1,0,3,64'h80000034,64'h2000,64'h80000100,0,1,1,0,0,0,b);
    add(2,0,3,64'h80000038,64'h3000,64'h80000200,0,1,1,0,0,0,c);await_done(c);
    require(!ledger[b].issued,"CPU11_LSQ_DATA_READY","matching byte provider must have data");live[0].source_ready[1]=1;await_done(b);readiness_cases++;clear_live();
    // Data-ready/address-late alias resolves after the wrong load completed.
    train_pair(64'h80000040,64'h80000044,a,b);readiness_cases++;alias_cases++;
    // Identical offsets in unrelated physical pages never create a violation.
    add(0,1,3,64'h80000050,64'h1000,64'h80002100,64'h5678,0,1,0,0,0,a);
    add(1,0,3,64'h80000054,64'h2000,64'h80003100,0,1,1,0,0,0,b);await_done(b);
    old_issues=violations;live[0].source_ready[0]=1;idle(8);require(violations==old_issues,"CPU11_LSQ_FALSE_ALIAS","same page offset/different physical frame");alias_cases++;clear_live();
    // A store translation fault cannot trigger forwarding or a violation.
    add(0,1,3,64'h80000060,64'h1000,64'h80000100,64'h5678,0,1,0,0,0,a);
    ledger[a].fault=1;ledger[a].cause=15;ledger[a].tval=64'h1000;
    add(1,0,3,64'h80000064,64'h2000,64'h80000100,0,1,1,0,0,0,b);await_done(b);
    old_issues=violations;live[0].source_ready[0]=1;await_done(a);
    require(violations==old_issues,"CPU11_LSQ_FAULT_ALIAS","permission failure has no physical store");permission_cases++;clear_live();
    add(0,0,3,64'h80000068,64'h2000,64'h80000100,0,1,1,0,2,0,a);ledger[a].fault=1;ledger[a].cause=13;ledger[a].tval=64'h2000;await_done(a);permission_cases++;clear_live();
    // A permission-faulted younger load has no physical observation. Retain its
    // precise fault while an older physical alias resolves and a snoop arrives.
    add(0,1,3,64'h8000006c,64'h1000,64'h80000100,64'h5678,0,1,0,0,0,a);
    add(1,0,3,64'h80000070,64'h2000,64'h80000100,0,1,1,0,0,0,b);
    ledger[b].fault=1;ledger[b].cause=13;ledger[b].tval=64'h2000;
    await_done(b);old_issues=violations;old_waits=snoop_replays;
    live[0].source_ready[0]=1;idle(8);snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
    require(ledger[b].alive&&ledger[b].done&&violations==old_issues&&snoop_replays==old_waits,
      "CPU11_LSQ_FAULTED_READER","faulted instruction never read memory; its exception survives store/snoop");
    clear_live();
    // Store resolution and an already accepted wrong load return on one edge.
    add(0,1,3,64'h80000070,64'h1000,64'h80000200,64'h7788,0,1,0,0,0,a);
    add(1,0,3,64'h80000074,64'h2000,64'h80000200,0,1,1,0,0,12,b);
    while(djobs.size()==0)tick();
    while(djobs[0].left>2)tick();live[0].source_ready[0]=1;
    while(ledger[b].alive)tick();require(return_races>0,"CPU11_LSQ_RESOLVE_RETURN_RACE","late store address coincides with load return");clear_live();
    // Train, learn, kill the exact LFST producer, then recycle its queue slot.
    policy=MEM_STORE_SET;reset_machine();train_pair(64'h80000100,64'h80000104,a,b);
    add(0,1,3,64'h80000100,64'h1000,64'h80000200,64'h55,0,1,0,0,0,a);
    add(1,0,3,64'h80000104,64'h2000,64'h80000200,0,1,1,0,0,0,b);old_waits=debug_state.predicted_waits;idle(14);
    require(!ledger[b].issued&&debug_state.predicted_waits>old_waits,"CPU11_LSQ_STORE_SET_LEARNING","learned unknown-address producer waits");store_set_waits++;
    ledger[a].alive=0;live[0]='0;
    add(0,1,3,64'h80000108,64'h3000,64'h80000300,64'h66,0,1,0,0,0,c);
    await_done(b);observed_release=ledger[b].done;
    if(mutate_lfst&&!mutated)begin mutated=1;observed_release=0;end
    require(observed_release&&debug_state.stale_predictions>0,"CPU11_LSQ_LFST_LIFETIME","dead producer releases captured exact-token dependency; recycled slot cannot keep the old load waiting");stale_lfst++;clear_live();
    // Alternating producer PCs merge into the trained load's set.
    train_pair(64'h80000108,64'h80000104,a,b);
    require(debug_state.predictor_merges>0,"CPU11_LSQ_SET_MERGE","multiple static stores associated with load");
    // Direct mapped PC collisions remain conservative hints; exact checker wins.
    train_pair(64'h80000200,64'h80000204,a,b);collision_cases++;
    // Age beyond the complete table interval, then the old pair may speculate.
    for(int n=0;n<AGING_INTERVAL+2;n++)begin
      add(0,0,3,64'h80000400+64'(n*4),64'h1000,64'h80000100,0,1,1,1,0,0,a);await_done(a);clear_live();
    end
    add(0,1,3,64'h80000200,64'h1000,64'h80000200,64'h55,0,1,0,0,0,a);
    add(1,0,3,64'h80000204,64'h2000,64'h80000100,0,1,1,0,0,0,b);await_done(b);aging_cases++;clear_live();
    // Remote coherence event replays oldest same-line reader, including a read
    // with a completed dependent (the backend unit checks descendant squash).
    policy=MEM_BLIND;add(0,0,3,64'h80000500,64'h1000,64'h80000100,0,1,1,0,0,0,a);
    add(1,0,3,64'h80000504,64'h1008,64'h80000108,0,1,1,0,0,0,b);await_done(a);await_done(b);
    snoop=1;snoop_addr=64'h80000100;tick();snoop=0;require(last_cutoff==a,"CPU11_LSQ_RAR_ORDER","oldest physical line reader is recovery cutoff");clear_live();
    // Serial boundary and uncached/device side effects require head ownership.
    live[0]='0;live[0].valid=1;live[0].token=next_token++;live[0].uop.kind=OP_SERIAL;live[0].uop.insn=32'h0000000f;
    add(1,0,3,64'h80000600,64'h1000,64'h80000100,0,1,1,0,0,0,a);idle(12);require(!ledger[a].issued,"CPU11_LSQ_SERIAL_BARRIER","younger memory passed fence/atomic/CSR boundary");
    live[0]='0;await_done(a);serial_cases++;clear_live();
    add(0,0,3,64'h80000604,64'h1000,64'h1000,0,1,1,0,0,0,a);idle(10);require(!ledger[a].issued,"CPU11_LSQ_DEVICE_HEAD","MMIO load speculative effect");live[0].head=1;await_done(a);serial_cases++;clear_live();
    add(0,1,3,64'h80000608,64'h1000,64'h80000100,64'habc,1,1,0,0,0,a);idle(10);require(!ledger[a].issued,"CPU11_LSQ_STORE_HEAD","store before authorization");live[0].head=1;await_done(a);serial_cases++;clear_live();
    // Held read is drained under squash; late returned old token cannot complete
    // the new lifetime reusing the same entry.
    data_block=1;add(0,0,3,64'h80000700,64'h1000,64'h80000100,0,1,1,0,0,12,a);while(!data_valid)tick();
    kill_from(0);idle(4);require(data_valid&&data.token==a,"CPU11_LSQ_HELD_OWNER","transport offer retained after squash");
    add(0,0,3,64'h80000704,64'h2000,64'h80000200,0,1,1,0,0,0,b);data_block=0;await_done(b);clear_live();held_cases++;
    // Exhaust every legal integer store-width/load-type/aligned byte-offset
    // combination inside one word. Signed/unsigned extensions and nonoverlap,
    // partial coverage and complete requested-byte coverage all use one oracle.
    for(int sw=0;sw<4;sw++)for(int lf=0;lf<7;lf++)
      for(int so=0;so<8;so++)if(so%(1<<sw)==0)
        for(int lo=0;lo<8;lo++)if(lo%(1<<(lf%4))==0)begin
          logic[7:0] intersection;
          put_word(64'h80001000,{random_word(),random_word()});
          add(0,1,3'(sw),64'h80000a00,64'h1000+64'(so),64'h80001000+64'(so),{random_word(),random_word()},1,1,0,0,0,a);
          idle(5);
          add(1,0,3'(lf),64'h80000a04,64'h2000+64'(lo),64'h80001000+64'(lo),0,1,1,0,0,0,b);
          await_done(b);intersection=ledger[a].mask&ledger[b].mask;
          overlap_cells[intersection==0?0:(intersection==ledger[b].mask?2:1)]=1;
          width_cells[sw*7+lf]=1;width_cases++;clear_live();
        end
    // Random byte overlays, alternating readiness orders and random response
    // stalls repeatedly recycle a small queue with independently computed bytes.
    random_timing=1;
    for(int n=0;n<80;n++)begin
      policy=memory_policy_t'(n%3);put_word(64'h80000800,{random_word(),random_word()});
      add(0,1,2,64'h80000800,64'h1000,64'h80000800,{32'b0,random_word()},1,0,0,int'(random_word()%5),0,a);
      add(1,1,0,64'h80000804,64'h1000+64'(n%4),64'h80000800+64'(n%4),64'(random_word()%256),1,1,0,int'(random_word()%5),0,b);
      idle(10);live[0].source_ready[1]=1;
      add(2,0,6,64'h80000808,64'h2000,64'h80000800,0,1,1,0,int'(random_word()%5),int'(random_word()%8),c);
      result_block=1;idle(5);result_block=0;await_done(c);providers_for(c,own,word,fm);require(ledger[c].word==word,"CPU11_LSQ_RANDOM_BYTES","independent whole word overlay");
      clear_live();random_cases++;
    end
    random_timing=0;data_block=1;add(0,0,3,64'h80000900,64'h1000,64'h80000100,0,1,1,0,0,0,e);idle(6);reset_machine();
    require(policy_cases[0]>0&&policy_cases[1]>0&&policy_cases[2]>0&&readiness_cases==2&&alias_cases==2&&permission_cases==2&&store_set_waits>0&&stale_lfst>0&&aging_cases>0&&collision_cases>0&&serial_cases==3&&held_cases>0&&random_cases==80,"CPU11_LSQ_NONVACUOUS","all mandatory cases executed");
    require(width_cells==28'hfffffff&&overlap_cells==3'b111&&width_cases==435&&return_races>0,"CPU11_LSQ_WIDTH_CLOSURE","all legal widths/offsets and resolving-return race");
    require(violations>=4&&snoop_replays>=1&&partial>=1&&full_forward>=1&&unknown_bypass>=1,"CPU11_LSQ_NONVACUOUS","required memory behaviors observed");
    if(mutate_overlap||mutate_lfst)$fatal(1,"CPU11_LSQ_MUTATION_NOT_REACHED");
    $display("CPU11_LSQ_PASS seed=%0d checks=%0d cycles=%0d issues=%0d results=%0d loads=%0d stores=%0d violations=%0d snoop_replays=%0d forwarded=%0d partial=%0d full_forward=%0d unknown=%0d policies=%0d readiness=%0d aliases=%0d permissions=%0d learned_wait=%0d stale_lfst=%0d aging=%0d collisions=%0d serial=%0d held=%0d random=%0d widths=%0d width_cells=%0d width_mask=%0d overlaps=%0d overlap_mask=%0d return_races=%0d resets=%0d",seed,checks,cycles,issues,results,loads,stores,violations,snoop_replays,forwarded,partial,full_forward,unknown_bypass,policy_cases[0]+policy_cases[1]+policy_cases[2],readiness_cases,alias_cases,permission_cases,store_set_waits,stale_lfst,aging_cases,collision_cases,serial_cases,held_cases,random_cases,width_cases,$countones(width_cells),width_cells,$countones(overlap_cells),overlap_cells,return_races,reset_cases);
    $finish;
  end
endmodule
