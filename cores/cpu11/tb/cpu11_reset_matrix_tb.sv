`timescale 1ns/1ps
// Byte-address reference model with independent dynamic-age and physical-alias
// rules. Translation/data responders deliberately complete out of order.
module cpu11_reset_matrix_tb #(parameter int ENTRIES=8,SSIT_ENTRIES=8,AGING_INTERVAL=256);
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
  logic[63:0] physical_writes;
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
        require(cache_mem_req.request.kind==MEM_WRITE,"CPU11_MATRIX_LOWER_KIND","physical ordinary access");physical_writes++;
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
  bit mutate_obligation;
  task automatic obligation_product();
    logic[63:0] st,ld[2],fresh,start,writes_before,old_replays,wanted;
    int budget;bit outstanding,expect_write;
    for(int store_state=0;store_state<4;store_state++)for(int occupied=0;occupied<3;occupied++)
    for(int replayed=0;replayed<2;replayed++)for(int reset_policy=0;reset_policy<2;reset_policy++)for(int late=0;late<3;late++)begin
      if(replayed!=0&&occupied==0)continue;
      outstanding=occupied!=0||store_state==1||store_state==2;
      if(reset_policy==0&&late!=0)continue;
      if(reset_policy==1&&((outstanding&&late==0)||(!outstanding&&late!=0)))continue;
      reset_machine();random_timing=0;policy=MEM_BLIND;memory_latency=300;lower_block=1;start=checks;writes_before=physical_writes;
      put_word(64'h80000100,64'h1111222233334444);put_word(64'h80000200,64'haaaa);put_word(64'h80000300,64'hbbbb);
      add(0,1,3,64'h8000a000,64'h1000,64'h80000100,64'hcafe1234,1,1,store_state!=0,0,0,st);
      if(store_state!=0)begin
        budget=0;while(!ledger[st].issued)begin tick();budget++;require(budget<60,"CPU11_RESET_STORE_OFFER","head authorisation reached actual cache");end
        if(store_state>=2)begin
          lower_block=0;budget=0;while(!lower_pending)begin tick();budget++;require(budget<30,"CPU11_RESET_STORE_ACCEPT","actual store physical acceptance");end
          lower_block=1;
          if(store_state==3)begin lower_delay=0;await_done(st);end
        end
      end
      for(int n=0;n<occupied;n++)add(n+1,0,3,64'h8000a004+64'(n*4),64'h2000+64'(n*256),64'h80000200+64'(n*256),0,1,1,0,0,0,ld[n]);
      budget=0;while(cache_occupancy!=16'(occupied))begin tick();budget++;require(budget<60,"CPU11_RESET_MSHR_OCCUPANCY","exact real miss occupancy before recovery");end
      for(int n=0;n<occupied;n++)while(!ledger[ld[n]].issued)tick();
      require(cache_occupancy==16'(occupied),"CPU11_RESET_MSHR_ACCEPTED","exact occupancy after actual input handshakes");
      for(int n=0;n<occupied;n++)require(ledger[ld[n]].issued,"CPU11_RESET_LIVE_WAITERS","every counted MSHR belongs to an actually issued load");
      if(store_state==0)require(!ledger[st].issued&&physical_writes==writes_before,"CPU11_RESET_SPECULATIVE_STORE","nonhead store never became an obligation");
      if(store_state==1)require(physical_writes==writes_before,"CPU11_RESET_HELD_STORE","authorised cache-owned write has not crossed lower handshake");
      if(store_state>=2)require(physical_writes==writes_before+1,"CPU11_RESET_ACCEPTED_STORE","irrevocable bytes already committed to physical provider");
      if(replayed!=0)begin
        old_replays=snoop_replays;snoop=1;snoop_addr=64'h80000200;tick();snoop=0;
        require(snoop_replays==old_replays+1&&!ledger[ld[0]].alive,"CPU11_RESET_REPLAY_OCCUPANCY","real invalidation recovers an outstanding observed reader");
      end
      expect_write=store_state>=2||(reset_policy==1&&store_state==1);wanted=expect_write?64'hcafe1234:64'h1111222233334444;
      if(reset_policy==0)begin
        // The cold-reset contract cancels DUT and physical provider together;
        // accepted writes remain in retained backing bytes, unaccepted offers
        // are cancelled and no pre-reset transport is returned afterward.
        reset_machine();
      end else begin
        for(int i=0;i<ENTRIES;i++)if(live[i].valid)begin ledger[live[i].token].alive=0;live[i]='0;end
        cache_invalidate=1;tick();cache_invalidate=0;
        memory_latency=late==1?0:31;if(lower_pending)lower_delay=late==1?0:31;
        lower_block=0;clear_live();
      end
      if(mutate_obligation&&reset_policy==1&&store_state==1)wanted^=1;
      require(physical_writes==writes_before+64'(expect_write)&&backing_word(64'h80000100)==wanted,"CPU11_RESET_COMMITTED_OBLIGATION","authorised flush obligations drain exactly once; speculative and cancelled offers never write");
      lower_block=0;memory_latency=1;
      add(0,0,3,64'h8000aff0,64'h1000,64'h80000100,0,1,1,1,0,0,fresh);await_done(fresh);
      require(ledger[fresh].word==wanted,"CPU11_RESET_FRESH_GENERATION","post-reset/recovery load receives retained committed bytes with a fresh dynamic identity");clear_live();
      $display("CPU11_MATRIX id=CPU11-V014 group=reset-obligations cell=store=%0d,mshrs=%0d,replay=%0d,policy=%0d,late=%0d checks=%0d",store_state,occupied,replayed,reset_policy,late,checks-start);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;mutate_overlap=0;mutate_lfst=0;mutate_obligation=$test$plusargs("MUTATE_OBLIGATION");
    obligation_product();
    if(mutate_obligation)$fatal(1,"CPU11_RESET_MATRIX_MUTATION_NOT_REACHED");
    require(matrix_cells==58,"CPU11_RESET_MATRIX_COUNT","complete legal store/occupancy/replay/reset/late-response product");
    $display("CPU11_RESET_MATRIX_PASS cells=%0d checks=%0d cycles=%0d physical_writes=%0d",matrix_cells,checks,cycles,physical_writes);$finish;
  end
endmodule
