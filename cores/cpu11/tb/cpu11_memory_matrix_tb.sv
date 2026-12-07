`timescale 1ns/1ps
// Byte-address reference model with independent dynamic-age and physical-alias
// rules. Translation/data responders deliberately complete out of order.
module cpu11_memory_matrix_tb #(parameter int ENTRIES=8,SSIT_ENTRIES=8,AGING_INTERVAL=256);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t live[ENTRIES];memory_policy_t policy;
  logic snoop,tx_valid,tx_ready,tx_rsp_valid,tx_rsp_ready,data_valid,data_ready,data_rsp_valid,data_rsp_ready;
  logic[63:0] snoop_addr,issue_token,replay_token,replay_pc;logic issue,replay;
  translate_req_t tx;translate_rsp_t tx_rsp;data_req_t data;data_rsp_t data_rsp;
  result_t result;logic result_ready;
  memory_event_t event_record,completion,replay_event,translation;
  memory_debug_t debug_state;
  logic cache_req_ready,cache_mem_valid,cache_mem_ready,cache_mem_rsp_valid,cache_mem_rsp_ready;
  data_req_t cache_mem_req;data_rsp_t cache_mem_rsp;
  logic[63:0] cache_hits,cache_misses,cache_merges,cache_stale;
  logic[15:0] cache_occupancy,cache_max;
  logic cache_invalidate;
  bit lower_pending,lower_block;int lower_delay,memory_latency=4;
  data_rsp_t lower_response;
  assign data_ready=cache_req_ready&&!data_block;
  cpu11_dcache #(.ENTRIES(ENTRIES),.LINES(4),.MSHRS(2)) cache(
    .clk_i(clk),.rst_ni(rst_n),.live_i(live),.invalidate_i(cache_invalidate),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_i(data_valid&&!data_block),.req_ready_o(cache_req_ready),.req_i(data),
    .rsp_valid_o(data_rsp_valid),.rsp_ready_i(data_rsp_ready),.rsp_o(data_rsp),
    .mem_valid_o(cache_mem_valid),.mem_ready_i(cache_mem_ready),.mem_req_o(cache_mem_req),
    .mem_rsp_valid_i(cache_mem_rsp_valid),.mem_rsp_ready_o(cache_mem_rsp_ready),.mem_rsp_i(cache_mem_rsp),
    .hits_o(cache_hits),.misses_o(cache_misses),.merges_o(cache_merges),.stale_o(cache_stale),.occupancy_o(cache_occupancy),.max_occupancy_o(cache_max));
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
    cache_mem_ready=!lower_pending&&!lower_block;
    cache_mem_rsp_valid=lower_pending&&lower_delay==0;cache_mem_rsp=lower_response;
    result_ready=!result_block&&(!random_timing||random_word()%3!=0);
    xi=-1;di=-1;
    foreach(xjobs[i])if(xjobs[i].left==0)xi=i;
    foreach(djobs[i])if(djobs[i].left==0)di=i;
    tx_rsp_valid=xi>=0;tx_rsp=xi>=0?xjobs[xi].response:'0;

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
    if(cache_mem_rsp_valid&&cache_mem_rsp_ready)lower_pending=0;
    if(lower_pending&&lower_delay>0)lower_delay--;
    if(cache_mem_valid&&cache_mem_ready)begin
      require(!lower_pending,"CPU11_MATRIX_LOWER_OWNER","one accepted physical transport");
      lower_pending=1;lower_delay=memory_latency;lower_response='0;lower_response.token=cache_mem_req.token;
      if(cache_mem_req.request.kind==MEM_READ)lower_response.response.rdata=backing_word(cache_mem_req.request.addr);
      else begin
        require(cache_mem_req.request.kind==MEM_WRITE,"CPU11_MATRIX_LOWER_KIND","physical ordinary access");
        for(int by=0;by<8;by++)if(cache_mem_req.request.wstrb[by])
          memory[(cache_mem_req.request.addr&~64'd7)+64'(by)]=cache_mem_req.request.wdata[by*8+:8];
      end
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
    require(cycles<1000000,"CPU11_LSQ_TIMEOUT","campaign bound");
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
    while(xjobs.size()!=0||tx_valid||data_valid||result.valid||cache_occupancy!=0||lower_pending||cache_mem_valid)tick();
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;tx_block=0;data_block=0;result_block=0;snoop=0;snoop_addr=0;
    tx_ready=0;result_ready=0;tx_rsp_valid=0;tx_rsp='0;
    cache_invalidate=0;lower_pending=0;lower_block=0;lower_delay=0;lower_response='0;cache_mem_rsp_valid=0;cache_mem_rsp='0;cache_mem_ready=0;
    for(int i=0;i<ENTRIES;i++)live[i]='0;
    xjobs.delete();djobs.delete();ledger.delete();repeat(2)@(posedge clk);#1;rst_n=1;reset_cases++;tick();
  endtask
  task automatic train_pair(input logic[63:0] store_pc,load_pc,output logic[63:0] st,ld);
    memory_policy_t saved_policy;saved_policy=policy;policy=MEM_BLIND;
    add(0,1,3,store_pc,64'h1000,64'h80000200,64'h1122334455667788,0,1,0,0,0,st);
    add(1,0,3,load_pc,64'h2000,64'h80000200,0,1,1,0,0,0,ld);
    await_done(ld);live[0].source_ready[0]=1;
    while(ledger[ld].alive)tick();require(last_cutoff==ld&&last_violation_store==st,"CPU11_LSQ_TRAIN","late exact alias triggers oldest replay");
    clear_live();policy=saved_policy;
  endtask
  int matrix_cells;
  task automatic witness(input string id,group_name,key,input logic[63:0] before_checks);
    require(checks>before_checks,"CPU11_MATRIX_NONVACUOUS","cell has executed checker work");
    $display("CPU11_MATRIX id=%s group=%s cell=%s checks=%0d",id,group_name,key,checks-before_checks);matrix_cells++;
  endtask
  task automatic forget(input logic[63:0] token);
    for(int i=0;i<ENTRIES;i++)if(live[i].valid&&live[i].token==token)live[i]='0;
    ledger[token].alive=0;
  endtask
  task automatic prepare_case();
    reset_machine();random_timing=0;policy=MEM_BLIND;memory_latency=5;
    put_word(64'h80000100,64'hfedcba9876543210);put_word(64'h80000108,64'h8877665544332211);
    put_word(64'h80000200,64'h1111222233334444);put_word(64'h80002100,64'h5555666677778888);
  endtask
  task automatic policy_matrix();
    logic[63:0] st[2],ld,warm,start,h0,m0,oldv,expected_word;
    for(int p=0;p<3;p++)for(int unresolved=1;unresolved<=2;unresolved++)for(int warm_hit=0;warm_hit<2;warm_hit++)for(int relation=0;relation<3;relation++)begin
      prepare_case();policy=memory_policy_t'(p);start=checks;
      if(warm_hit!=0)begin add(0,0,3,64'h80001000,64'h2000,64'h80000100,0,1,1,0,0,0,warm);await_done(warm);clear_live();end
      for(int k=0;k<unresolved;k++)add(k,1,relation==0?0:3,64'h80001010+64'(k*4),64'h3000+64'(relation==0?k:k*8),
        (relation==0?64'h80000100:(relation==1?64'h80000200:64'h80002100))+64'(relation==0?k:k*8),64'(k+33),0,1,0,0,0,st[k]);
      h0=cache_hits;m0=cache_misses;
      add(unresolved,0,3,64'h80001030,64'h2000,64'h80000100,0,1,1,0,0,0,ld);idle(20);
      require(p==0?!ledger[ld].issued:ledger[ld].done,"CPU11_MATRIX_POLICY","policy controls unresolved older-store bypass");
      if(p!=0)require((warm_hit!=0)?(cache_hits==h0+1&&cache_misses==m0):(cache_hits==h0&&cache_misses==m0+1),"CPU11_MATRIX_CACHE_CLASS","speculative access has actual requested cache outcome");
      oldv=violations;for(int k=0;k<unresolved;k++)live[k].source_ready[0]=1;
      idle(12);
      if(relation==0&&p!=0)begin
        require(!ledger[ld].alive&&violations==oldv+1,"CPU11_MATRIX_POLICY_REPLAY","physical alias repairs speculative policy outcome");
        add(unresolved,0,3,64'h80001030,64'h2000,64'h80000100,0,1,1,0,0,0,ld);
      end
      await_done(ld);expected_word=64'hfedcba9876543210;
      if(relation==0)for(int k=0;k<unresolved;k++)expected_word[k*8+:8]=8'(k+33);
      require(ledger[ld].done&&ledger[ld].word==expected_word,"CPU11_MATRIX_POLICY_VALUE","all policies produce independently merged physical bytes");
      if(p==0)require((warm_hit!=0)?(cache_hits==h0+1&&cache_misses==m0):(cache_hits==h0&&cache_misses==m0+1),"CPU11_MATRIX_CACHE_CLASS","partial forwarding retains an actual hit/miss access even for exact alias");
      witness("CPU11-V001","policy-cache",$sformatf("policy=%0d,unresolved=%0d,cache=%0d,relation=%0d",p,unresolved,warm_hit,relation),start);clear_live();
    end
  endtask
  task automatic forwarding_matrix();
    logic[63:0] a,b,ld,start;logic[7:0][63:0] owners;logic[63:0] word;logic[7:0] fm;
    for(int sw=0;sw<4;sw++)for(int lf=0;lf<7;lf++)for(int so=0;so<8;so++)if(so%(1<<sw)==0)
      for(int lo=0;lo<8;lo++)if(lo%(1<<(lf%4))==0)for(int age=0;age<3;age++)for(int mode=0;mode<2;mode++)begin
        prepare_case();start=checks;
        if(age==2)begin
          add(0,0,3'(lf),64'h80002000,64'h2000+64'(lo),64'h80000100+64'(lo),0,1,1,0,2,0,ld);
          add(1,1,3'(sw),64'h80002004,64'h3000+64'(so),64'h80000100+64'(so),64'hf123456789abcdef,1,(mode==0),0,0,0,a);
        end else begin
          add(0,1,3'(sw),64'h80002000,64'h3000+64'(so),64'h80000100+64'(so),64'h8123456789abcdef,1,(mode==0),0,0,0,a);
          if(age==1)add(1,1,3'(sw),64'h80002004,64'h4000+64'(so),64'h80000100+64'(so),64'hf0e1d2c3b4a59687,1,(mode==0),0,0,0,b);
          idle(6);add(2,0,3'(lf),64'h80002008,64'h2000+64'(lo),64'h80000100+64'(lo),0,1,1,0,0,0,ld);
        end
        if((mode!=0)&&age!=2)begin idle(12);require(!ledger[ld].issued,"CPU11_MATRIX_FORWARD_STALL","youngest older trace-byte producer lacks data");live[0].source_ready[1]=1;if(age==1)live[1].source_ready[1]=1;end
        await_done(ld);providers_for(ld,owners,word,fm);
        require(ledger[ld].done&&ledger[ld].word==word&&ledger[ld].providers==owners,"CPU11_MATRIX_FORWARD_BYTES","independent youngest-older byte composition");
        if(age==2)require(fm==0,"CPU11_MATRIX_YOUNGER_EXCLUDED","no younger store supplies a byte");
        witness("CPU11-V003","byte-age",$sformatf("geometry=s%0dl%0da%0db%0d,age=%0d,mode=%0d",sw,lf,so,lo,age,mode),start);clear_live();
      end
  endtask
  task automatic readiness_matrix();
    logic[63:0] st,ld,start,oldv;logic[63:0] pa;
    for(int order_kind=0;order_kind<3;order_kind++)for(int aliases=0;aliases<2;aliases++)for(int delay_kind=0;delay_kind<3;delay_kind++)for(int p=0;p<3;p++)begin
      prepare_case();start=checks;policy=memory_policy_t'(p);pa=(aliases!=0)?64'h80000100:64'h80000200;
      add(0,1,3,64'h80003000,64'h1000,pa,64'h8877,order_kind==0,order_kind==1,0,0,0,st);
      if(order_kind==0)idle(6);
      add(1,0,3,64'h80003004,64'h2000,64'h80000100,0,1,1,0,0,0,ld);idle(14+delay_kind*5);
      if(order_kind==0&&(aliases!=0))require(!ledger[ld].issued,"CPU11_MATRIX_ADDRESS_FIRST","matching ready address with absent data stalls");
      if(order_kind==0&&(aliases==0))require(ledger[ld].done,"CPU11_MATRIX_ADDRESS_FIRST","unrelated physical word progresses despite absent store data");
      if(order_kind!=0)require(p==0?!ledger[ld].issued:ledger[ld].done,"CPU11_MATRIX_DATA_FIRST","unknown address obeys selected waiting policy");
      oldv=violations;live[0].source_ready[0]=1;live[0].source_ready[1]=1;idle(12);
      if((aliases!=0)&&order_kind!=0&&p!=0)begin
        require(!ledger[ld].alive&&violations==oldv+1,"CPU11_MATRIX_READY_REPLAY","late true physical alias replays speculative reader");
        add(1,0,3,64'h80003004,64'h2000,64'h80000100,0,1,1,0,0,0,ld);
      end
      await_done(ld);require(ledger[ld].done,"CPU11_MATRIX_READY_RESULT","released/replayed operation completed");
      witness("CPU11-V004","split-ready",$sformatf("order=%0d,alias=%0d,latency=%0d,policy=%0d",order_kind,aliases,delay_kind,p),start);clear_live();
    end
  endtask
  task automatic translation_matrix();
    logic[63:0] st,ld,start,oldv,olds,spa,lva;
    for(int alias_kind=0;alias_kind<3;alias_kind++)for(int delay_kind=0;delay_kind<3;delay_kind++)for(int permission=0;permission<4;permission++)begin
      prepare_case();start=checks;spa=alias_kind==1?64'h80002100:64'h80000100;lva=alias_kind==2?64'h1000:64'h2000;
      add(0,1,3,64'h80004000,64'h1000,spa,64'h12345678,0,1,0,delay_kind*3,0,st);
      if(permission==1||permission==3)begin ledger[st].fault=1;ledger[st].cause=15;ledger[st].tval=64'h1000;end
      add(1,0,3,64'h80004004,lva,64'h80000100,0,1,1,0,delay_kind*3,0,ld);
      if(permission>=2)begin ledger[ld].fault=1;ledger[ld].cause=13;ledger[ld].tval=lva;end
      await_done(ld);oldv=violations;olds=snoop_replays;live[0].source_ready[0]=1;idle(15);
      if(alias_kind!=1&&permission==0)begin
        require(!ledger[ld].alive&&violations==oldv+1,"CPU11_MATRIX_TRANSLATION_ALIAS","successful final physical alias requires recovery");
        add(1,0,3,64'h80004004,lva,64'h80000100,0,1,1,0,0,0,ld);await_done(ld);
      end else require(violations==oldv&&ledger[ld].alive,"CPU11_MATRIX_TRANSLATION_PERM","no physical alias from rejected accesses or unrelated physical page");
      if(permission>=2)begin
        snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
        require(ledger[ld].alive&&ledger[ld].done&&snoop_replays==olds,"CPU11_MATRIX_FAULT_READER","precise fault has no cache-read observation");
      end
      witness("CPU11-V005","translation",$sformatf("alias=%0d,timing=%0d,permission=%0d",alias_kind,delay_kind,permission),start);clear_live();
    end
  endtask
  task automatic predictor_matrix();
    logic[63:0] st,ld,tmp,start,oldv,oldwait;bit waits,violation_expected;
    for(int tags=0;tags<4;tags++)for(int occupied=0;occupied<2;occupied++)for(int aliases=0;aliases<2;aliases++)begin
      prepare_case();policy=MEM_STORE_SET;start=checks;
      if(tags!=0)train_pair(64'h80000100,64'h80000104,st,ld);
      if(tags==2)train_pair(64'h80000200,64'h80000204,st,ld);
      if(tags==3)for(int n=0;n<AGING_INTERVAL+2;n++)begin
        add(0,0,3,64'h80006000+64'(n*4),64'h1000,64'h80000100,0,1,1,1,0,0,tmp);await_done(tmp);clear_live();
      end
      if(occupied!=0)add(0,1,3,64'h80000100,64'h1000,(aliases!=0)?64'h80000100:64'h80000200,64'h55,0,1,0,0,0,st);
      add(1,0,3,64'h80000104,64'h2000,64'h80000100,0,1,1,0,0,0,ld);oldwait=debug_state.predicted_waits;oldv=violations;idle(20);
      waits=tags==1&&(occupied!=0);
      require(waits?!ledger[ld].issued:ledger[ld].done,"CPU11_MATRIX_STORE_SET_WAIT","independently known tag and exact live producer control predicted wait");
      if(waits)require(debug_state.predicted_waits>oldwait,"CPU11_MATRIX_STORE_SET_EVENT","actual wait observed");
      if(occupied!=0)live[0].source_ready[0]=1;
      idle(12);violation_expected=(occupied!=0)&&(aliases!=0)&&!waits;
      require(violation_expected?(!ledger[ld].alive&&violations==oldv+1):(ledger[ld].alive&&violations==oldv),"CPU11_MATRIX_STORE_SET_CORRECTNESS","hints never disable exact physical violation checking");
      if(!ledger[ld].alive)add(1,0,3,64'h80000104,64'h2000,64'h80000100,0,1,1,0,0,0,ld);
      await_done(ld);
      witness("CPU11-V006","store-set",$sformatf("tags=%0d,lfst=%0d,dependence=%0d,wait=%0d,violation=%0d",tags,occupied,aliases,waits?((aliases!=0)?1:2):0,violation_expected),start);clear_live();
    end
  endtask
  task automatic lifetime_matrix();
    logic[63:0] st,ld[3],tmp,start,old_token;int slot;
    for(int removal=0;removal<2;removal++)for(int wrap=0;wrap<2;wrap++)for(int generation_kind=0;generation_kind<2;generation_kind++)for(int waiters=1;waiters<=3;waiters++)begin
      prepare_case();policy=MEM_STORE_SET;start=checks;
      train_pair(64'h80000100,64'h80000104,st,tmp);
      if(generation_kind!=0)train_pair(64'h80000100,64'h80000104,st,tmp);
      if(wrap!=0)for(int n=0;n<ENTRIES+1;n++)begin
        slot=n%ENTRIES;add(slot,0,3,64'h80007000+64'(n*4),64'h3000,64'h80000200,0,1,1,1,0,0,tmp);await_done(tmp);clear_live();
      end
      add(0,1,3,64'h80000100,64'h1000,64'h80000200,64'h7777,0,1,0,0,0,st);old_token=st;
      for(int n=0;n<waiters;n++)add(n+1,0,3,64'h80000104,64'h2000,64'h80000100,0,1,1,0,0,0,ld[n]);
      idle(18);for(int n=0;n<waiters;n++)require(!ledger[ld[n]].issued,"CPU11_MATRIX_LFST_WAIT","each load captured the exact live producer");
      if(removal!=0)begin live[0].source_ready[0]=1;live[0].head=1;await_done(st);end
      forget(st);add(0,1,3,64'h80000108,64'h4000,64'h80002100,64'h9999,0,1,0,0,0,st);
      require(st>old_token,"CPU11_MATRIX_LFST_GENERATION","reused slot has fresh dynamic identity");
      for(int n=0;n<waiters;n++)begin await_done(ld[n]);require(ledger[ld[n]].done,"CPU11_MATRIX_LFST_RELEASE","old captured dependency cannot attach to new slot owner");end
      witness("CPU11-V007","producer-lifetime",$sformatf("removal=%0d,wrap=%0d,generation=%0d,waiters=%0d",removal,wrap,generation_kind,waiters),start);clear_live();
    end
  endtask
  task automatic reader_matrix();
    logic[63:0] a,b,start,old_replays,first_issued;int budget;
    for(int ordering=0;ordering<2;ordering++)for(int values=0;values<2;values++)for(int probe=0;probe<3;probe++)for(int fence_kind=0;fence_kind<3;fence_kind++)begin
      prepare_case();start=checks;memory_latency=24;
      put_word(64'h80000108,(values!=0)?64'h8877665544332211:64'hfedcba9876543210);
      if(fence_kind!=0)begin
        live[0]='0;live[0].valid=1;live[0].token=next_token++;live[0].uop.kind=OP_SERIAL;
        live[0].uop.insn=fence_kind==1?32'h0000000f:32'h12000073;
      end
      tx_block=probe==0||fence_kind!=0;
      add(1,0,3,64'h80008000,64'h1000,64'h80000100,0,1,1,0,(ordering!=0)?8:0,0,a);
      add(2,0,3,64'h80008004,64'h1008,64'h80000108,0,1,1,0,(ordering!=0)?0:8,0,b);
      if(fence_kind!=0)begin idle(8);require(!ledger[a].issued&&!ledger[b].issued,"CPU11_MATRIX_READER_FENCE","live fence holds younger memory");live[0]='0;end
      old_replays=snoop_replays;
      if(probe==0)begin
        idle(4);snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
        require(snoop_replays==old_replays&&ledger[a].alive&&ledger[b].alive,"CPU11_MATRIX_READER_PREISSUE","probe before either physical observation needs no repair");
      end
      tx_block=0;first_issued=0;budget=0;
      while(!ledger[a].issued||!ledger[b].issued)begin
        tick();budget++;require(budget<80,"CPU11_MATRIX_READER_ISSUE","both reader orders become physical observations");
        if(first_issued==0)begin if(ledger[a].issued)first_issued=a;else if(ledger[b].issued)first_issued=b;end
      end
      require(first_issued==(ordering==0?a:b),"CPU11_MATRIX_READER_ORDER","requested load execution order is actually observed");
      if(probe==1)require(!ledger[a].done&&!ledger[b].done,"CPU11_MATRIX_READER_OUTSTANDING","probe meets outstanding exact readers");
      else begin await_done(a);await_done(b);end
      if(probe!=0)begin
        snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
        require(snoop_replays==old_replays+1&&last_cutoff==a&&!ledger[a].alive&&!ledger[b].alive,"CPU11_MATRIX_READER_AGE","probe repairs oldest dynamic reader independent of execution/response order");
      end
      witness("CPU11-V010","reader-order",$sformatf("order=%0d,values=%0d,probe=%0d,fence=%0d",ordering,values,probe,fence_kind),start);clear_live();
    end
  endtask
  task automatic irreversible_matrix();
    logic[63:0] st,start,oldstores;int occ,target;
    for(int operation_kind=0;operation_kind<5;operation_kind++)for(int occupancy_kind=0;occupancy_kind<3;occupancy_kind++)
    for(int speculative=0;speculative<2;speculative++)for(int invalidate_kind=0;invalidate_kind<2;invalidate_kind++)begin
      prepare_case();start=checks;occ=occupancy_kind==0?2:(occupancy_kind==1?5:8);target=(speculative!=0)?occ-1:0;
      if(speculative!=0)begin
        for(int n=0;n<occ-1;n++)begin live[n]='0;live[n].valid=1;live[n].token=next_token++;live[n].uop.kind=OP_ALU;end
        if(operation_kind>=2)begin
          live[0].uop.kind=OP_SERIAL;
          case(operation_kind)2:live[0].uop.insn=32'h0000000f;3:live[0].uop.insn=32'h0000302f;default:live[0].uop.insn=32'h30001073;endcase
        end
      end
      if(operation_kind==0)add(target,1,3,64'h80009000,64'h1000,64'h80000100,64'habcd,1,1,(speculative==0),0,0,st);
      else add(target,0,3,64'h80009000,64'h1000,operation_kind==1?64'h1000:64'h80000100,0,1,1,(speculative==0),0,0,st);
      if((speculative==0))for(int n=1;n<occ;n++)begin live[n]='0;live[n].valid=1;live[n].token=next_token++;live[n].uop.kind=OP_ALU;end
      if(invalidate_kind!=0)begin snoop=1;snoop_addr=64'h80002100;tick();snoop=0;end
      idle(12);oldstores=stores;
      if(speculative!=0)require(!ledger[st].issued,"CPU11_MATRIX_SERIAL_HEAD","unauthorized store/device or younger-than-serial operation has no effect");
      if((speculative==0))require(ledger[st].issued,"CPU11_MATRIX_SERIAL_RELEASE","actual oldest access progresses with younger occupied slots");
      if(speculative!=0)for(int n=0;n<occ-1;n++)live[n]='0;
      live[target].head=1;await_done(st);
      require(ledger[st].done,"CPU11_MATRIX_SERIAL_COMPLETE","authorized effect completes exactly once");
      if(operation_kind==0)require(stores==oldstores+((speculative!=0)?1:0),"CPU11_MATRIX_SERIAL_STORE_COUNT","one actual store authorization");
      witness("CPU11-V011","serial-effects",$sformatf("operation=%0d,occupancy=%0d,speculation=%0d,invalidation=%0d",operation_kind,occ,speculative,invalidate_kind),start);clear_live();
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;
    mutate_overlap=$test$plusargs("MUTATE_OVERLAP");mutate_lfst=0;policy=MEM_BLIND;
    policy_matrix();forwarding_matrix();readiness_matrix();translation_matrix();predictor_matrix();lifetime_matrix();reader_matrix();irreversible_matrix();
    if(mutate_overlap)$fatal(1,"CPU11_MATRIX_MUTATION_NOT_REACHED");
    require(matrix_cells==2872,"CPU11_MATRIX_CELLS","complete finite memory products");
    $display("CPU11_MEMORY_MATRIX_PASS cells=%0d checks=%0d cycles=%0d",matrix_cells,checks,cycles);$finish;
  end
endmodule
