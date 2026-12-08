`timescale 1ns/1ps
// Independent byte-address and dynamic-age oracle, adapted from CPU11's memory
// checker. Expected source addresses/data come from the driver recipe; accepted
// RTL events are checked against those values, never used as expected values.
// Translation/data responders deliberately complete out of order.
module cpu14_memory_pipeline_tb #(parameter int ENTRIES=8,LSQ_ENTRIES=4,AGU_PORTS=2,STORE_DATA_PORTS=1,XLATE_DEPTH=2,SSIT_ENTRIES=8,AGING_INTERVAL=32);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu14_memory_pkg::*;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t live[ENTRIES];memory_policy_t policy;
  logic snoop,tx_valid,tx_ready,tx_rsp_valid,tx_rsp_ready,data_valid,data_ready,data_rsp_valid,data_rsp_ready;
  logic[63:0] snoop_addr,issue_token,replay_token,replay_pc;logic issue,replay;
  translate_req_t tx;translate_rsp_t tx_rsp;data_req_t data;data_rsp_t data_rsp;
  result_t result;logic result_ready;
  memory_event_t event_record,completion,replay_event,translation;
  memory_debug_t debug_state;
  stage_event_t agu[AGU_PORTS],store_data[STORE_DATA_PORTS],translation_enqueue,translation_accept,cache_accept;
  capacity_debug_t capacity;
  logic[63:0] accepted_agu,accepted_store_data,enqueued_translation,accepted_translation,accepted_cache,orphan_translation;
  logic[63:0] agu_pressure,store_data_pressure,lsq_pressure,translation_pressure,service_pressure,cache_pressure;
  logic[63:0] resource_cases,split_cases,forward_cases,recovery_cases,reset_drain_cases;
  bit mutate_address,mutate_forward;
  cpu14_memory_pipeline #(.ROB_ENTRIES(ENTRIES),.LSQ_ENTRIES(LSQ_ENTRIES),.AGU_PORTS(AGU_PORTS),
    .STORE_DATA_PORTS(STORE_DATA_PORTS),.XLATE_DEPTH(XLATE_DEPTH),.SSIT_ENTRIES(SSIT_ENTRIES),.AGING_INTERVAL(AGING_INTERVAL)) dut(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(policy),.live_i(live),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(result),.result_ready_i(result_ready),.issue_o(issue),.issue_token_o(issue_token),.replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_record),.completion_o(completion),.replay_o(replay_event),.translation_o(translation),.debug_o(debug_state),.agu_event_o(agu),.store_data_event_o(store_data),.translation_enqueue_o(translation_enqueue),
    .translation_accept_o(translation_accept),.cache_accept_o(cache_accept),.capacity_o(capacity));
  typedef struct packed {
    bit alive,store,translated,offered,executed,issued,done,fault,fp,addressed,data_captured;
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
  logic[63:0] forwarded,partial,full_forward,unknown_bypass,permission_cases;
  logic[63:0] serial_cases,reset_cases,random_cases,held_cases;
  logic[63:0] last_cutoff,last_violation_store,return_races;
  bit tx_block,data_block,result_block,random_timing,auto_recover=1;
  bit mutated;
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
    logic[7:0][63:0] owners;logic[7:0] fm;record_t r,s;logic[63:0] observed_address,observed_result;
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
    for(int p=0;p<AGU_PORTS;p++)if(agu[p].valid)begin
      t=agu[p].token;require(is_live(t)&&!ledger[t].addressed,"CPU14_MEMORY_AGU_OWNER","one accepted address per live dynamic owner");
      observed_address=agu[p].address;
      if(mutate_address&&!mutated)begin observed_address^=64'd8;mutated=1;end
      require(observed_address==ledger[t].va&&agu[p].source_token==t*2&&agu[p].store==ledger[t].store,
        "CPU14_MEMORY_AGU_VALUE","selected base/immediate address and producer identity");
      require(agu[p].owner_live&&agu[p].kind==MEMORY_ADDRESS&&agu[p].lane==16'(p),"CPU14_MEMORY_AGU_EVENT","accepted lane metadata");
      ledger[t].addressed=1;accepted_agu++;
    end
    for(int p=0;p<STORE_DATA_PORTS;p++)if(store_data[p].valid)begin
      t=store_data[p].token;require(is_live(t)&&ledger[t].store&&!ledger[t].data_captured,"CPU14_MEMORY_STORE_CAPTURE_OWNER","one accepted store datum per owner");
      require(store_data[p].value==ledger[t].value&&store_data[p].source_token==t*2+1&&store_data[p].fp==ledger[t].fp,
        "CPU14_MEMORY_STORE_CAPTURE_VALUE","independent store producer namespace and value");
      ledger[t].data_captured=1;accepted_store_data++;
    end
    if(translation_enqueue.valid)begin
      t=translation_enqueue.token;
      require(ledger.exists(t)&&ledger[t].addressed&&translation_enqueue.address==ledger[t].va,
        "CPU14_MEMORY_TRANSLATION_ENQUEUE","queue receives accepted address token");enqueued_translation++;
    end
    require(translation_accept.valid==(tx_valid&&tx_ready),"CPU14_MEMORY_TRANSLATION_ACCEPT","one event per service transfer");
    if(translation_accept.valid)begin
      require(translation_accept.token==tx.token&&translation_accept.address==tx.va&&translation_accept.owner_live==is_live(tx.token),
        "CPU14_MEMORY_TRANSLATION_ACCEPT","queue head owner and VA");accepted_translation++;
      if(!translation_accept.owner_live)orphan_translation++;
    end
    require(cache_accept.valid==(data_valid&&data_ready),"CPU14_MEMORY_CACHE_ACCEPT","one event per cache transfer");
    if(cache_accept.valid)begin
      require(cache_accept.token==data.token&&cache_accept.address==data.request.addr&&cache_accept.store==(data.request.kind==MEM_WRITE),
        "CPU14_MEMORY_CACHE_ACCEPT","cache transfer owner/address/class");accepted_cache++;
    end
    if(capacity.agu_limited)agu_pressure++;
    if(capacity.store_data_limited)store_data_pressure++;
    if(capacity.lsq_full)lsq_pressure++;
    if(capacity.translation_full)translation_pressure++;
    if(capacity.translation_service_stall)service_pressure++;
    if(capacity.cache_stall)cache_pressure++;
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
    require(observed_replay==expected_replay,"CPU14_MEMORY_OVERLAP",$sformatf("oldest physical violation actual=%0d expected=%0d",observed_replay,expected_replay));
    if(expected_replay!=0)begin
      if(data_rsp_valid&&data_rsp.token==expected_replay)return_races++;
      require(replay_pc==ledger[expected_replay].pc&&replay_event.related_token==violator,"CPU14_MEMORY_REPLAY_IDENTITY","dynamic load and causal store");
      last_cutoff=expected_replay;last_violation_store=violator;if(violator!=0)violations++;else snoop_replays++;
    end
    if(tx_rsp_valid)begin
      if(is_live(tx_rsp.token))begin
        ledger[tx_rsp.token].translated=1;ledger[tx_rsp.token].fault|=tx_rsp.fault;
        if(tx_rsp.fault)begin ledger[tx_rsp.token].cause=tx_rsp.cause;ledger[tx_rsp.token].tval=tx_rsp.tval;end
        require(translation.valid&&translation.token==tx_rsp.token&&translation.fault==tx_rsp.fault,"CPU14_MEMORY_TRANSLATION_EVENT","exact response owner/fault");
      end
      xjobs.delete(xi);
    end
    if(data_rsp_valid)djobs.delete(di);
    if(tx_valid&&tx_ready)begin
      require(ledger.exists(tx.token),"CPU14_MEMORY_TRANSLATE_OWNER","unknown token");r=ledger[tx.token];
      require(tx.va==r.va&&tx.store==r.store&&tx.size=={1'b0,r.f3[1:0]},"CPU14_MEMORY_TRANSLATE_FIELDS","address access class or size");
      xj='0;xj.left=r.xdelay;xj.response.token=r.token;xj.response.pa=r.pa;
      xj.response.fault=r.fault;xj.response.cause=r.cause;xj.response.tval=r.tval;xjobs.push_back(xj);translations++;
    end
    if(event_record.valid)begin
      t=event_record.token;require(is_live(t),"CPU14_MEMORY_LAUNCH_OWNER","dead speculative instruction launched");r=ledger[t];
      require(!r.fault&&event_record.pa==r.pa&&event_record.mask==r.mask&&event_record.store==r.store,"CPU14_MEMORY_LAUNCH_FIELDS","physical bytes/class");
      if(!r.store)begin
        if(r.offered)begin owners=r.providers;observed_word=r.word;fm=0;for(int by=0;by<8;by++)fm[by]=owners[by]!=0;end
        else providers_for(t,owners,observed_word,fm);
        require(event_record.byte_source==owners&&event_record.forward_mask==fm,"CPU14_MEMORY_BYTE_AGE","each byte from youngest older physical store");
        require(!event_record.forwarded||fm!=0,"CPU14_MEMORY_FORWARD_EVENT","forwarding classification");
        ledger[t].providers=owners;ledger[t].word=observed_word;ledger[t].executed=1;loads++;
        if(fm!=0)forwarded++;if(fm!=0&&fm!=8'hff)partial++;if(fm==8'hff)full_forward++;
        unknown=0;foreach(ledger[st])if(ledger[st].alive&&ledger[st].store&&st<t&&!ledger[st].translated)unknown=1;
        if(unknown)begin require(policy!=MEM_CONSERVATIVE,"CPU14_MEMORY_CONSERVATIVE","load passed unknown older store");unknown_bypass++;end
      end else begin
        bit head;head=0;for(int i=0;i<ENTRIES;i++)if(live[i].token==t&&live[i].head)head=1;
        require(head&&event_record.head,"CPU14_MEMORY_IRREVERSIBLE_HEAD","store authorization before head");stores++;
      end
    end
    if(data_valid&&data_ready)begin
      require(ledger.exists(data.token),"CPU14_MEMORY_DATA_OWNER","unknown transport");r=ledger[data.token];
      dj='0;dj.left=r.ddelay;dj.response.token=data.token;
      dj.response.response.rdata=r.store?0:backing_word(r.pa);
      if(r.store)begin
        require(is_live(r.token),"CPU14_MEMORY_KILLED_STORE","killed instruction changed memory");
        for(int by=0;by<8;by++)if(r.mask[by])memory[(r.pa&~64'd7)+64'(by)]=8'(r.value>>(8*(by-int'(r.pa[2:0]))));
      end
      djobs.push_back(dj);
    end
    if(issue)begin
      if(is_live(issue_token))begin require(!ledger[issue_token].issued,"CPU14_MEMORY_DUPLICATE_ISSUE","dynamic owner launched twice");ledger[issue_token].issued=1;issues++;end
    end
    if(result.valid&&result_ready)begin
      require(ledger.exists(result.token),"CPU14_MEMORY_RESULT_OWNER","unknown result token");r=ledger[result.token];
      if(r.alive)begin
        require(r.issued&&!r.done,"CPU14_MEMORY_RESULT_LIFETIME","completion without unique launch");
        require(result.fault==r.fault,"CPU14_MEMORY_FAULT","precise fault classification");
        if(r.fault)require(result.cause==r.cause&&result.tval==r.tval&&!result.mem_valid,"CPU14_MEMORY_FAULT","fault identity and no effects");
        else begin
          require(result.mem_valid&&result.mem_addr==r.pa&&result.mem_mask==r.mask&&result.mem_write==r.store,"CPU14_MEMORY_RESULT_BYTES","memory identity");
          if(!r.store)begin
            observed_result=result.value;
            if(mutate_forward&&!mutated&&r.providers!='0)begin observed_result^=64'd1;mutated=1;end
            require(observed_result==extended(r,r.word)&&result.mem_rdata==r.word,"CPU14_MEMORY_VALUE",$sformatf("token=%0d actual=%h expected=%h full=%h",r.token,observed_result,extended(r,r.word),r.word));end
          else require(result.mem_wdata==r.value<<(8*int'(r.pa[2:0])),"CPU14_MEMORY_STORE_VALUE","lane aligned write data");
        end
        ledger[result.token].done=1;results++;
      end else stale_results++;
    end
    foreach(xjobs[i])if(xjobs[i].left>0)xjobs[i].left--;
    foreach(djobs[i])if(djobs[i].left>0)djobs[i].left--;
    @(posedge clk);#1;cycles++;
    require(capacity.agu_accepted==accepted_agu&&capacity.store_data_accepted==accepted_store_data&&
      capacity.translation_enqueued==enqueued_translation&&capacity.translation_accepted==accepted_translation&&
      capacity.cache_accepted==accepted_cache&&capacity.orphan_translations==orphan_translation,
      "CPU14_MEMORY_EVENT_ACCOUNTING","all stage totals equal independently observed accepted events");
    require(capacity.agu_contention_cycles==agu_pressure&&capacity.store_data_contention_cycles==store_data_pressure&&
      capacity.lsq_full_cycles==lsq_pressure&&capacity.translation_full_cycles==translation_pressure&&
      capacity.translation_service_stall_cycles==service_pressure&&capacity.cache_stall_cycles==cache_pressure,
      "CPU14_MEMORY_STALL_ACCOUNTING","resource pressure counts actual stalled cycles");
    require(int'(capacity.lsq_occupancy)<=LSQ_ENTRIES&&int'(capacity.translation_occupancy)<=XLATE_DEPTH&&
      capacity.admitted-capacity.released==64'(capacity.lsq_occupancy),
      "CPU14_MEMORY_CAPACITY_BOUND","bounded owner and translation occupancy");
    if(expected_replay!=0&&auto_recover)kill_from(expected_replay);
    require(cycles<40000,"CPU14_MEMORY_TIMEOUT","campaign bound");
  endtask
  mailbox #(bit) steps=new(1),acks=new(1);
  initial forever begin bit b;steps.get(b);perform_tick();acks.put(b);end
  task automatic tick();bit b;steps.put(1);acks.get(b);endtask
  task automatic idle(input int n);repeat(n)tick();endtask
  task automatic add(input int slot,input bit writing,input logic[2:0] f3,input logic[63:0] pc,va,pa,value,
    input bit address_ready,data_ready_now,head,input int xd,dd,output logic[63:0] token);
    record_t r;uop_t u;logic[11:0] immediate;
    require(!live[slot].valid,"CPU14_MEMORY_DRIVER_SLOT","driver overwrites live owner");
    token=next_token++;r='0;r.alive=1;r.token=token;r.pc=pc;r.va=va;r.pa=pa;r.value=value;r.f3=f3;r.store=writing;r.mask=mask_for(f3,pa);r.xdelay=xd;r.ddelay=dd;
    if((va&((64'd1<<f3[1:0])-1))!=0)begin r.fault=1;r.cause=writing?6:4;r.tval=va;end
    ledger[token]=r;u='0;u.pc=pc;u.length=4;u.insn=(writing?32'h23:32'h03)|(32'(f3)<<12);u.kind=OP_SERIAL;
    immediate=token%3==0?12'hff0:12'd8;
    if(writing)begin u.insn[31:25]=immediate[11:5];u.insn[11:7]=immediate[4:0];end
    else u.insn[31:20]=immediate;
    u.raw=u.insn;u.source_used=writing?3'b011:3'b001;
    live[slot]='0;live[slot].valid=1;live[slot].token=token;live[slot].uop=u;live[slot].head=head;
    live[slot].source_ready={1'b1,data_ready_now,address_ready};live[slot].operand[0]=va-{{52{immediate[11]}},immediate};live[slot].operand[1]=value;
    live[slot].source_token[0]=token*2;live[slot].source_token[1]=token*2+1;
  endtask
  task automatic await_done(input logic[63:0] token);
    int n;n=0;while(!ledger[token].done&&ledger[token].alive)begin tick();n++;require(n<250,"CPU14_MEMORY_WAIT",$sformatf("token=%0d",token));end
  endtask
  task automatic clear_live();
    kill_from(0);idle(4);
    while(xjobs.size()!=0||djobs.size()!=0||tx_valid||data_valid||result.valid)tick();
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;tx_block=0;data_block=0;result_block=0;snoop=0;snoop_addr=0;
    tx_ready=0;data_ready=0;result_ready=0;tx_rsp_valid=0;data_rsp_valid=0;tx_rsp='0;data_rsp='0;
    for(int i=0;i<ENTRIES;i++)live[i]='0;
    xjobs.delete();djobs.delete();ledger.delete();
    accepted_agu=0;accepted_store_data=0;enqueued_translation=0;accepted_translation=0;accepted_cache=0;orphan_translation=0;
    agu_pressure=0;store_data_pressure=0;lsq_pressure=0;translation_pressure=0;service_pressure=0;cache_pressure=0;
    repeat(2)@(posedge clk);#1;rst_n=1;reset_cases++;tick();
  endtask
  initial begin : campaign
    logic[63:0] a,b,c,d,blocked_token,old_value,old_orphans,old_stale;
    logic[63:0] owners_by_age[ENTRIES];
    logic[7:0][63:0] providers;logic[63:0] word;logic[7:0] fm;
    bit found_store_job;
    xjob_t stale_job;
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;
    mutate_address=$test$plusargs("MUTATE_ADDRESS_EVENT");mutate_forward=$test$plusargs("MUTATE_FORWARD_BYTE");
    policy=MEM_BLIND;reset_machine();
    put_word(64'h80000100,64'h9988776655443322);put_word(64'h80000200,64'hfedcba9876543210);

    // Reverse physical ROB slots relative to program age. A compact, full LSQ
    // accepts only the oldest owners. Both source lanes and translation queue
    // independently saturate while the service applies backpressure.
    tx_block=1;
    for(int n=0;n<LSQ_ENTRIES+1;n++)begin
      add(ENTRIES-1-n,1,3,64'h80000000+64'(n*4),64'h1000+64'(n*8),64'h80001000+64'(n*8),
        64'h1020304050607080+64'(n),1,1,0,0,0,owners_by_age[n]);
    end
    idle(LSQ_ENTRIES+XLATE_DEPTH+10);
    require(int'(capacity.lsq_occupancy)==LSQ_ENTRIES&&int'(capacity.translation_occupancy)==XLATE_DEPTH&&
      capacity.agu_contention_cycles>0&&capacity.store_data_contention_cycles>0&&capacity.translation_full_cycles>0&&
      capacity.translation_service_stall_cycles>0&&capacity.lsq_full_cycles>0,
      "CPU14_MEMORY_RESOURCE_PRESSURE","each finite admission resource reaches its real capacity");
    for(int n=0;n<LSQ_ENTRIES;n++)require(ledger[owners_by_age[n]].addressed&&ledger[owners_by_age[n]].data_captured,
      "CPU14_MEMORY_OLDEST_ADMISSION","oldest dynamic owners admitted independently of ROB slot");
    require(!ledger[owners_by_age[LSQ_ENTRIES]].addressed,"CPU14_MEMORY_OLDEST_ADMISSION","youngest owner held outside full LSQ");
    blocked_token=tx.token;old_orphans=orphan_translation;
    kill_from(0);idle(3);
    require(tx_valid&&tx.token==blocked_token,"CPU14_MEMORY_HELD_TRANSLATION","squash preserves blocked translation offer");
    tx_block=0;clear_live();
    require(orphan_translation>old_orphans,"CPU14_MEMORY_TRANSLATION_DRAIN","killed requests drain with old dynamic identity");resource_cases++;

    // Store address arrives first. Only a matching younger load waits for its
    // independently delivered data; a disjoint load completes in the meantime.
    add(0,1,3,64'h80000100,64'h1000,64'h80000100,64'h8877665544332211,1,0,0,0,0,a);
    add(1,0,3,64'h80000104,64'h2000,64'h80000100,0,1,1,0,0,0,b);
    add(2,0,3,64'h80000108,64'h3000,64'h80000200,0,1,1,0,0,0,c);
    await_done(c);
    require(ledger[a].addressed&&!ledger[a].data_captured&&!ledger[b].issued,
      "CPU14_MEMORY_ADDRESS_FIRST","missing store data blocks its exact younger consumer");
    live[0].source_ready[1]=1;await_done(b);
    require(ledger[b].word==64'h8877665544332211,"CPU14_MEMORY_SPLIT_FORWARD","retained address joins late store datum");
    split_cases++;clear_live();

    // Two older stores overlay individual physical bytes. The independently
    // calculated oracle chooses the newest eligible writer for each address.
    add(0,1,2,64'h80000110,64'h1000,64'h80000100,64'h44332211,1,1,0,0,0,a);
    add(1,1,0,64'h80000114,64'h1001,64'h80000101,64'haa,1,1,0,0,0,b);
    idle(12);
    add(2,0,6,64'h80000118,64'h2000,64'h80000100,0,1,1,0,0,0,c);
    add(3,1,2,64'h8000011c,64'h3000,64'h80000100,64'hdeadbeef,1,1,0,0,0,d);
    await_done(c);providers_for(c,providers,word,fm);
    require(extended(ledger[c],word)==64'h4433aa11&&fm==8'h0f,"CPU14_MEMORY_PARTIAL_FORWARD","youngest older byte age excludes younger store");
    forward_cases++;clear_live();

    // An FP store gets an independently named datum before its integer base.
    // A speculative physical alias must replay when that late base resolves.
    add(0,1,3,64'h80000120,64'h1000,64'h80000200,64'h400921fb54442d18,0,1,0,0,0,a);
    live[0].uop.insn[6:0]=7'h27;live[0].uop.raw=live[0].uop.insn;live[0].uop.source_fp[1]=1;ledger[a].fp=1;
    add(1,0,3,64'h80000124,64'h2000,64'h80000200,0,1,1,0,0,0,b);await_done(b);
    require(ledger[a].data_captured&&!ledger[a].addressed,"CPU14_MEMORY_DATA_FIRST","FP datum retained while integer address waits");
    live[0].source_ready[0]=1;
    while(ledger[b].alive)tick();
    require(last_cutoff==b&&last_violation_store==a,"CPU14_MEMORY_ALIAS_REPLAY","late exact physical store/load alias");
    split_cases++;recovery_cases++;clear_live();

    // Force the resolving store translation and an already accepted wrong
    // load response onto the same edge; the oldest replay still wins.
    add(0,1,3,64'h80000130,64'h1000,64'h80000200,64'h7788,0,1,0,0,0,a);
    add(1,0,3,64'h80000134,64'h2000,64'h80000200,0,1,1,0,0,100,b);
    while(djobs.size()==0)tick();live[0].source_ready[0]=1;
    found_store_job=0;
    while(!found_store_job)begin
      tick();foreach(xjobs[j])if(xjobs[j].response.token==a)found_store_job=1;
    end
    foreach(xjobs[j])if(xjobs[j].response.token==a)xjobs[j].left=0;
    foreach(djobs[j])if(djobs[j].response.token==b)djobs[j].left=0;
    tick();require(!ledger[b].alive&&return_races>0,"CPU14_MEMORY_RETURN_REPLAY_RACE","same-edge response cannot defeat replay");
    recovery_cases++;clear_live();

    // The compact LSQ has no serial instruction slots, but an older global
    // fence remains an ordering boundary for all younger admitted memory.
    live[ENTRIES-1]='0;live[ENTRIES-1].valid=1;live[ENTRIES-1].token=next_token++;
    live[ENTRIES-1].uop.kind=OP_SERIAL;live[ENTRIES-1].uop.insn=32'h0000000f;
    add(0,0,3,64'h80000140,64'h1000,64'h80000100,0,1,1,0,0,0,a);
    idle(16);require(!ledger[a].issued,"CPU14_MEMORY_GLOBAL_BARRIER","ordinary memory cannot pass a nonmemory ROB barrier");
    live[ENTRIES-1]='0;await_done(a);serial_cases++;clear_live();

    // A coherence probe names a physical line; its replay cutoff is the oldest
    // surviving reader even when compact LSQ slots differ from ROB indices.
    add(ENTRIES-2,0,3,64'h80000144,64'h1000,64'h80000100,0,1,1,0,0,0,a);
    add(1,0,3,64'h80000148,64'h1008,64'h80000108,0,1,1,0,0,0,b);
    await_done(a);await_done(b);snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
    require(last_cutoff==a&&!ledger[a].alive&&!ledger[b].alive,"CPU14_MEMORY_SNOOP_AGE","oldest line reader cancels itself and younger reader");
    recovery_cases++;clear_live();

    // Commit authorization is separate from capture. No store changes backing
    // bytes while non-head, even though address and data are fully available.
    old_value=backing_word(64'h80000100);
    add(0,1,3,64'h80000150,64'h1000,64'h80000100,64'habcdef0123456789,1,1,0,0,0,a);
    idle(16);require(!ledger[a].issued&&backing_word(64'h80000100)==old_value,
      "CPU14_MEMORY_STORE_AUTHORIZATION","captured speculative store has no visible side effect");
    live[0].head=1;await_done(a);
    require(backing_word(64'h80000100)==64'habcdef0123456789,"CPU14_MEMORY_STORE_VISIBILITY","authorized head store commits exact bytes");
    serial_cases++;clear_live();

    // A held cache offer survives kill. Reusing its ROB/compact slot cannot let
    // either that old offer or its later response complete the new lifetime.
    data_block=1;
    add(0,0,3,64'h80000160,64'h1000,64'h80000100,0,1,1,0,0,12,a);
    while(!data_valid)tick();kill_from(0);idle(4);
    require(data_valid&&data.token==a,"CPU14_MEMORY_HELD_CACHE","killed transport retains immutable owner");
    add(0,0,3,64'h80000164,64'h2000,64'h80000200,0,1,1,0,0,0,b);
    data_block=0;await_done(b);clear_live();held_cases++;recovery_cases++;
    require(capacity.cache_stall_cycles>0,"CPU14_MEMORY_CACHE_PRESSURE","cache backpressure observed");

    // A permission failure has no read observation and does not acquire a
    // later store-alias or coherence replay obligation.
    add(0,1,3,64'h80000170,64'h1000,64'h80000100,64'h1234,0,1,0,0,0,a);
    add(1,0,3,64'h80000174,64'h2000,64'h80000100,0,1,1,0,0,0,b);
    ledger[b].fault=1;ledger[b].cause=13;ledger[b].tval=64'h2000;await_done(b);
    old_value=violations;live[0].source_ready[0]=1;idle(12);
    snoop=1;snoop_addr=64'h80000100;tick();snoop=0;
    require(ledger[b].alive&&ledger[b].done&&violations==old_value,"CPU14_MEMORY_FAULTED_READER","fault remains precise without physical observation");
    permission_cases++;clear_live();

    // Independent byte overlays under randomized source/response timing keep
    // the focused run small while repeatedly recycling owner slots.
    random_timing=1;
    for(int n=0;n<16;n++)begin
      put_word(64'h80000800,{random_word(),random_word()});
      add(0,1,2,64'h80000800,64'h1000,64'h80000800,{32'b0,random_word()},1,0,0,int'(random_word()%4),0,a);
      add(1,1,0,64'h80000804,64'h1000+64'(n%4),64'h80000800+64'(n%4),64'(random_word()%256),1,1,0,int'(random_word()%4),0,b);
      idle(12);live[0].source_ready[1]=1;
      add(2,0,6,64'h80000808,64'h2000,64'h80000800,0,1,1,0,int'(random_word()%4),int'(random_word()%6),c);
      result_block=1;idle(4);result_block=0;await_done(c);
      providers_for(c,providers,word,fm);require(ledger[c].word==word,"CPU14_MEMORY_RANDOM_BYTES","independent byte-address overlay");
      clear_live();random_cases++;
    end
    random_timing=0;

    // Reset discards queued speculation. An old response arriving after reset
    // is stale and cannot target a newly allocated, different token lifetime.
    tx_block=1;add(0,0,3,64'h80000900,64'h1000,64'h80000100,0,1,1,0,0,0,a);
    while(!tx_valid)tick();reset_machine();
    require(!tx_valid&&!data_valid&&!result.valid&&capacity.lsq_occupancy==0&&capacity.translation_occupancy==0,
      "CPU14_MEMORY_RESET_EMPTY","speculative slots and offers reset empty");
    stale_job='0;stale_job.response.token=a;stale_job.response.pa=64'h80000100;xjobs.push_back(stale_job);
    old_stale=debug_state.stale_returns;
    add(0,0,3,64'h80000904,64'h2000,64'h80000200,0,1,1,0,0,0,b);await_done(b);
    require(debug_state.stale_returns>old_stale,"CPU14_MEMORY_RESET_STALE","old response cannot complete reused slot");
    clear_live();reset_drain_cases++;

    require(resource_cases==1&&split_cases==2&&forward_cases==1&&recovery_cases==4&&reset_drain_cases==1&&
      serial_cases==2&&held_cases==1&&permission_cases==1&&random_cases==16&&violations>=2&&
      full_forward>0&&partial>0&&return_races>0&&snoop_replays>0,"CPU14_MEMORY_NONVACUOUS","all finite-resource and ownership cases executed");
    if(mutate_address||mutate_forward)$fatal(1,"CPU14_MEMORY_MUTATION_NOT_REACHED");
    $display("CPU14_MEMORY_PIPELINE_PASS seed=%0d rob=%0d lsq=%0d agus=%0d store_ports=%0d xlate_depth=%0d checks=%0d cycles=%0d issues=%0d results=%0d resources=%0d split=%0d partial=%0d full_forward=%0d recovery=%0d replay=%0d snoop_replays=%0d return_races=%0d serial=%0d held=%0d permissions=%0d random=%0d reset_drain=%0d",
      seed,ENTRIES,LSQ_ENTRIES,AGU_PORTS,STORE_DATA_PORTS,XLATE_DEPTH,checks,cycles,issues,results,resource_cases,split_cases,partial,full_forward,
      recovery_cases,violations,snoop_replays,return_races,serial_cases,held_cases,permission_cases,random_cases,reset_drain_cases);
    $finish;
  end
  initial begin
    assert(LSQ_ENTRIES>=4&&ENTRIES>LSQ_ENTRIES&&AGU_PORTS<LSQ_ENTRIES&&STORE_DATA_PORTS<LSQ_ENTRIES&&XLATE_DEPTH<LSQ_ENTRIES)
      else $fatal(1,"CPU14_MEMORY_TEST_CONFIGURATION");
  end
endmodule
