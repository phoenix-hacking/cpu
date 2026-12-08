`timescale 1ns/1ps
// Independent transaction ledger. The backing memory captures reads at lower
// acceptance, making delayed old-generation refills distinguishable from new.
module cpu14_banked_cache_tb #(parameter int ENTRIES=4,LINES=8,MSHRS=2,DATA_BANKS=4,DATA_PORTS=1);
  /* verilator lint_off BLKSEQ */ // Ordered independent verification ledgers.
  import cpu05_pkg::*;import cpu11_pkg::*;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t live[ENTRIES];
  logic invalidate,snoop;logic[63:0] snoop_addr;
  logic req_valid,req_ready,rsp_valid,rsp_ready,mem_valid,mem_ready,mem_rsp_valid,mem_rsp_ready;
  data_req_t req,mem_req;data_rsp_t rsp,mem_rsp;
  logic[63:0] hits,misses,merges,stale;logic[15:0] occupancy,max_occupancy;
  logic[DATA_BANKS-1:0] demand_bank,refill_bank,denied_bank;
  logic[63:0] bank_conflicts,bank_reads,bank_writes;
  cpu14_banked_dcache #(.ENTRIES(ENTRIES),.LINES(LINES),.MSHRS(MSHRS),.DATA_BANKS(DATA_BANKS),.DATA_PORTS(DATA_PORTS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.live_i(live),.invalidate_i(invalidate),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),.rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .mem_valid_o(mem_valid),.mem_ready_i(mem_ready),.mem_req_o(mem_req),.mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .hits_o(hits),.misses_o(misses),.merges_o(merges),.stale_o(stale),.occupancy_o(occupancy),.max_occupancy_o(max_occupancy),
    .demand_bank_o(demand_bank),.refill_bank_o(refill_bank),.denied_bank_o(denied_bank),
    .bank_conflicts_o(bank_conflicts),.bank_reads_o(bank_reads),.bank_writes_o(bank_writes));
  typedef struct packed {bit accepted,done,alive,error;logic[63:0] value;} expected_t;
  expected_t expected[longint unsigned];
  logic[63:0] memory[longint unsigned];
  logic[63:0] next_token=1,checks,cycles,accepted,responses,lower_reads,lower_writes,killed_responses;
  logic[63:0] merge_cases,hit_under_miss,partial_kills,generation_cases,write_races,held_cases,pressure_cases,error_cases,reset_cases;
  logic[63:0] generation,issue_generation[longint unsigned],transport_seen[longint unsigned];
  bit pending,lower_block,response_block,random_stalls=0;
  int delay,latency=9;data_req_t pending_req;data_rsp_t pending_rsp;
  bit last_accept;int unsigned seed=1,rng=1;
  bit force_error,check_collision,mutate_port;
  int bank_cells,collision_points,release_points,parallel_points;
  int ordering_cases;
  bit ordering_watch,ordering_store_accepted,ordering_write_seen;
  logic[63:0] ordering_store_token;
  logic[63:0] checked_bank_reads,checked_bank_writes,checked_bank_denials;
  function automatic int unsigned random_word();rng^=rng<<13;rng^=rng>>17;rng^=rng<<5;return rng;endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;if(!condition)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);
  endtask
  function automatic bit alive(input logic[63:0] token);
    for(int i=0;i<ENTRIES;i++)if(live[i].valid&&live[i].token==token)return 1;
    return 0;
  endfunction
  task automatic perform_tick();
    data_req_t observed;
    @(negedge clk);
    mem_ready=!pending&&!lower_block&&(!random_stalls||random_word()%4!=0);
    mem_rsp_valid=pending&&delay==0;mem_rsp=pending_rsp;
    rsp_ready=!response_block&&(!random_stalls||random_word()%3!=0);
    #1;last_accept=req_valid&&req_ready;
    for(int bank=0;bank<DATA_BANKS;bank++)begin
      require(int'(demand_bank[bank])+int'(refill_bank[bank])<=DATA_PORTS,
        "CPU14_CACHE_PORT_ACCOUNTING","accepted bank read/write quota");
      require(!denied_bank[bank]||(!last_accept&&DATA_PORTS==1&&refill_bank[bank]),
        "CPU14_CACHE_PORT_DENIAL","denied request retains original owner");
    end
    if(check_collision)begin
      bit read_access,fill_access,same_bank,expected_deny;
      int requested_bank,filled_bank;
      read_access=req_valid&&req.request.kind==MEM_READ;
      fill_access=mem_rsp_valid&&mem_rsp_ready&&!pending_rsp.response.error&&!invalidate&&!snoop;
      requested_bank=int'((req.request.addr>>3)%64'(DATA_BANKS));
      filled_bank=int'((pending_req.request.addr>>3)%64'(DATA_BANKS));
      same_bank=requested_bank==filled_bank;
      expected_deny=read_access&&fill_access&&same_bank&&DATA_PORTS==1;
      require((|denied_bank)==(mutate_port?!expected_deny:expected_deny),
        "CPU14_CACHE_COLLISION_ORACLE","independent address/port decision");
      require(last_accept!=expected_deny,"CPU14_CACHE_COLLISION_ACCEPT","sufficient non-bank resources");
      if(expected_deny)collision_points++;else parallel_points++;
      require((|refill_bank)==fill_access,"CPU14_CACHE_FILL_PORT","error/invalidation forbids data install");
    end
    checked_bank_reads+=64'(|demand_bank);checked_bank_writes+=64'(|refill_bank);
    checked_bank_denials+=64'(|denied_bank);
    if(last_accept)begin
      require(expected.exists(req.token)&&!expected[req.token].accepted,"CPU11_CACHE_REQUEST_OWNER","request lifetime");
      expected[req.token].accepted=1;accepted++;
      if(ordering_watch&&req.token==ordering_store_token)ordering_store_accepted=1;
    end
    if(rsp_valid&&rsp_ready)begin
      require(expected.exists(rsp.token)&&expected[rsp.token].accepted,"CPU11_CACHE_RESPONSE_OWNER","response to unaccepted token");
      require(!expected[rsp.token].done,"CPU11_CACHE_DUPLICATE","one response per consumer");
      expected[rsp.token].done=1;
      if(alive(rsp.token))begin
        require(rsp.response.error==expected[rsp.token].error,"CPU11_CACHE_ERROR","error fanout");
        if(!rsp.response.error)require(rsp.response.rdata==expected[rsp.token].value,"CPU11_CACHE_GENERATION",$sformatf("token=%0d actual=%h expected=%h",rsp.token,rsp.response.rdata,expected[rsp.token].value));
        responses++;
      end else killed_responses++;
    end
    if(mem_rsp_valid&&mem_rsp_ready)pending=0;
    if(pending&&delay>0)delay--;
    if(mem_valid&&mem_ready)begin
      require(!pending,"CPU11_CACHE_LOWER_OWNER","overlapping lower transactions");
      observed=mem_req;
      if(ordering_watch&&ordering_store_accepted&&!ordering_write_seen)begin
        require(observed.request.kind==MEM_WRITE&&observed.request.addr==64'h80006001&&
                observed.request.size==0&&observed.request.wstrb==8'h02&&observed.request.wdata==64'haa00,
          "CPU14_CACHE_STORE_ORDER","accepted pending byte store must precede its new-generation read");
        ordering_write_seen=1;
      end
      require(!transport_seen.exists(observed.token),"CPU11_CACHE_TRANSPORT_REUSE","physical transport lifetime");
      transport_seen[observed.token]=generation;issue_generation[observed.token]=generation;
      pending=1;pending_req=observed;pending_rsp='0;pending_rsp.token=observed.token;pending_rsp.response.id=observed.request.id;
      pending_rsp.response.error=force_error||observed.request.addr[11:0]==12'hfe0;
      if(observed.request.kind==MEM_READ)begin
        pending_rsp.response.rdata=memory.exists(observed.request.addr>>3)?memory[observed.request.addr>>3]:0;lower_reads++;
      end else begin
        require(observed.request.kind==MEM_WRITE,"CPU11_CACHE_SIDE_EFFECT","supported irrevocable bypass class");
        for(int b=0;b<8;b++)if(observed.request.wstrb[b])memory[observed.request.addr>>3][b*8+:8]=observed.request.wdata[b*8+:8];
        pending_rsp.response.rdata=0;lower_writes++;
      end
      delay=latency;
    end
    @(posedge clk);#1;cycles++;
    require(cycles<30000,"CPU11_CACHE_TIMEOUT","campaign bound");
  endtask
  mailbox #(bit) steps=new(1),acks=new(1);
  initial forever begin bit b;steps.get(b);perform_tick();acks.put(b);end
  task automatic tick();bit b;steps.put(1);acks.get(b);endtask
  task automatic idle(input int n);repeat(n)tick();endtask
  task automatic kill(input logic[63:0] token);
    for(int i=0;i<ENTRIES;i++)if(live[i].token==token)live[i]='0;
    expected[token].alive=0;
  endtask
  task automatic add_request(input int slot,input logic[63:0] address,value,input bit writing,err,output logic[63:0] token);
    token=next_token++;live[slot]='0;live[slot].valid=1;live[slot].head=writing;live[slot].token=token;
    expected[token]='0;expected[token].alive=1;expected[token].value=writing?0:value;expected[token].error=err;
    req='0;req.token=token;req.request.addr=address;req.request.kind=writing?MEM_WRITE:MEM_READ;
    req.request.size=3;req.request.wdata=value;req.request.wstrb=writing?8'hff:0;req.request.id=16'(token);req_valid=1;
  endtask
  task automatic send(input int slot,input logic[63:0] address,value,input bit writing,err,output logic[63:0] token);
    int attempts;add_request(slot,address,value,writing,err,token);attempts=0;
    do begin tick();attempts++;require(attempts<300,"CPU11_CACHE_ACCEPT_TIMEOUT","queued capacity eventually drains");end while(!last_accept);
    req_valid=0;
  endtask
  task automatic await_done(input logic[63:0] token);
    int attempts;attempts=0;
    while(!expected[token].done)begin tick();attempts++;require(attempts<400,"CPU11_CACHE_WAIT_TIMEOUT",$sformatf("token %0d",token));end
  endtask
  task automatic drain();
    int attempts;bit active;attempts=0;req_valid=0;
    do begin tick();active=pending||mem_valid||rsp_valid||occupancy!=0;attempts++;require(attempts<500,"CPU11_CACHE_DRAIN","obligation never released");end while(active);
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;checked_bank_reads=0;checked_bank_writes=0;checked_bank_denials=0;req_valid=0;req='0;invalidate=0;snoop=0;snoop_addr=0;lower_block=0;response_block=0;
    pending=0;mem_rsp_valid=0;mem_rsp='0;mem_ready=0;rsp_ready=0;delay=0;
    for(int i=0;i<ENTRIES;i++)live[i]='0;
    expected.delete();transport_seen.delete();issue_generation.delete();generation++;
    repeat(2)@(posedge clk);#1;rst_n=1;reset_cases++;tick();
  endtask
  task automatic held_response_store_order(input int hold_edges);
    logic[63:0] holder,writer,reader,hit_reader,first_check,first_reads,first_writes,first_hits;
    int attempts;
    // A real older response occupies the output slot. The byte store is
    // accepted and invalidates its line, then a new-generation miss arrives.
    // That miss must not reach the lower provider before the retained store.
    drain();for(int slot=0;slot<ENTRIES;slot++)live[slot]='0;
    invalidate=1;tick();invalidate=0;
    first_check=checks;first_reads=lower_reads;first_writes=lower_writes;first_hits=hits;
    memory[64'h80006000>>3]=64'h8877665544332211;
    memory[64'h80006040>>3]=64'h1020304050607080;
    latency=3;response_block=1;ordering_watch=1;ordering_store_accepted=0;ordering_write_seen=0;ordering_store_token=0;
    send(0,64'h80006040,64'h1020304050607080,0,0,holder);
    attempts=0;
    while(!rsp_valid)begin tick();attempts++;require(attempts<100,"CPU14_CACHE_ORDER_SETUP","older response becomes retained");end
    require(rsp.token==holder&&!pending&&!expected[holder].done,
      "CPU14_CACHE_ORDER_HELD","real older response occupies the only output slot");
    add_request(1,64'h80006001,64'haa00,1,0,writer);
    req.request.size=0;req.request.wstrb=8'h02;ordering_store_token=writer;
    attempts=0;
    do begin tick();attempts++;require(attempts<100,"CPU14_CACHE_ORDER_STORE","retained byte store is admitted");end while(!last_accept);
    req_valid=0;
    send(2,64'h80006000,64'h887766554433aa11,0,0,reader);
    repeat(hold_edges)begin
      tick();
      require(ordering_store_accepted&&!ordering_write_seen&&!pending&&rsp_valid&&rsp.token==holder,
        "CPU14_CACHE_ORDER_HOLD","response pressure retains both the store and the younger read");
    end
    response_block=0;await_done(holder);await_done(writer);await_done(reader);drain();
    require(ordering_write_seen&&memory[64'h80006000>>3]==64'h887766554433aa11,
      "CPU14_CACHE_ORDER_MEMORY","one accepted byte store preserves all unaffected bytes");
    send(3,64'h80006000,64'h887766554433aa11,0,0,hit_reader);await_done(hit_reader);drain();
    require(lower_reads-first_reads==2&&lower_writes-first_writes==1&&hits-first_hits==1,
      "CPU14_CACHE_ORDER_CONSERVATION","two reads, one byte write and one later correct cache hit");
    ordering_watch=0;kill(holder);kill(writer);kill(reader);kill(hit_reader);ordering_cases++;
    $display("CPU14_CACHE_ORDER_CELL hold=%0d writes=%0d reads=%0d hit=%0d checks=%0d",
      hold_edges,lower_writes-first_writes,lower_reads-first_reads,hits-first_hits,checks-first_check);
  endtask
  initial begin : campaign
    logic[63:0] a,b,c,d,old_misses,old_merges,old_reads,address;
    mutate_port=$test$plusargs("MUTATE_PORT");
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;
    reset_machine();memory[64'h80000100>>3]=64'h1122334455667788;memory[64'h80000108>>3]=64'h9999888877776666;
    latency=14;
    send(0,64'h80000100,64'h1122334455667788,0,0,a);
    send(1,64'h80000100,64'h1122334455667788,0,0,b);
    send(2,64'h80000108,64'h9999888877776666,0,0,c);
    await_done(a);await_done(b);await_done(c);drain();
    require(merges==1&&misses==2&&max_occupancy==2,"CPU11_CACHE_MERGE","two misses with one merged consumer");merge_cases++;
    kill(a);kill(b);kill(c);latency=30;
    memory[(64'h80000108+64'(LINES*8))>>3]=64'haaaa;
    send(0,(64'h80000108+64'(LINES*8)),64'haaaa,0,0,a);
    send(1,64'h80000100,64'h1122334455667788,0,0,b);await_done(b);
    require(!expected[a].done,"CPU11_CACHE_HIT_UNDER_MISS","warm independent hit precedes blocked refill");hit_under_miss++;
    await_done(a);drain();kill(a);kill(b);
    // Partial waiter kill and exact slot reuse while one physical read remains.
    invalidate=1;tick();invalidate=0;latency=20;
    send(0,64'h80000100,64'h1122334455667788,0,0,a);
    send(1,64'h80000100,64'h1122334455667788,0,0,b);kill(a);
    send(0,64'h80000108,64'h9999888877776666,0,0,c);await_done(b);await_done(c);drain();
    require(!expected[a].done&&stale>0,"CPU11_CACHE_KILLED_WAITER","dead consumer pruned while survivor receives data");partial_kills++;kill(b);kill(c);
    // An old read captures old data before a snoop. The replaying load must
    // receive a fresh transport even though the old physical response is pending.
    for(int n=0;n<8;n++)begin
      invalidate=1;tick();invalidate=0;latency=25;old_misses=misses;old_merges=merges;
      memory[64'h80000300>>3]=64'(n+100);send(0,64'h80000300,64'(n+100),0,0,a);
      while(!pending)tick();kill(a);memory[64'h80000300>>3]=64'(n+900);
      snoop=1;snoop_addr=64'h80000300;tick();snoop=0;
      send(0,64'h80000300,64'(n+900),0,0,b);await_done(b);drain();
      require(misses==old_misses+2&&merges==old_merges,"CPU11_CACHE_GENERATION","replay consumer never merged with invalidated MSHR");generation_cases++;kill(b);
    end
    // Accepted local write invalidates an older same-word read generation.
    for(int n=0;n<8;n++)begin
      invalidate=1;tick();invalidate=0;latency=25;old_misses=misses;
      memory[64'h80000380>>3]=64'(n+200);send(0,64'h80000380,64'(n+200),0,0,a);
      while(!pending)tick();kill(a);
      send(1,64'h80000380,64'(n+1200),1,0,b);
      send(0,64'h80000380,64'(n+1200),0,0,c);await_done(b);await_done(c);drain();
      require(misses==old_misses+2,"CPU11_CACHE_WRITE_GENERATION","postwrite consumer gets new generation");write_races++;kill(b);kill(c);
    end
    // Held lower request cannot disappear or be repurposed after all waiters die.
    invalidate=1;tick();invalidate=0;lower_block=1;latency=3;
    send(0,64'h80000100,64'h1122334455667788,0,0,a);while(!mem_valid)tick();
    kill(a);idle(8);require(mem_valid,"CPU11_CACHE_HELD_DRAIN","held physical offer survives kill");held_cases++;
    send(0,64'h80000108,64'h9999888877776666,0,0,b);
    add_request(1,64'h80000200,0,0,0,c);idle(5);require(!last_accept,"CPU11_CACHE_FULL","no unsound MSHR reuse");pressure_cases++;
    lower_block=0;while(!last_accept)tick();req_valid=0;await_done(b);await_done(c);drain();kill(b);kill(c);
    // Error fanout does not install a cache line and reaches every live waiter.
    latency=9;old_reads=lower_reads;
    send(0,64'h80000fe0,0,0,1,a);send(1,64'h80000fe0,0,0,1,b);await_done(a);await_done(b);drain();kill(a);kill(b);
    send(0,64'h80000fe0,0,0,1,c);await_done(c);drain();kill(c);
    require(lower_reads==old_reads+2,"CPU11_CACHE_ERROR_INSTALL","failed fill never becomes a hit");error_cases++;
    // Independent random addresses, values, generation bumps and consumer kills.
    random_stalls=1;
    for(int n=0;n<80;n++)begin
      address=64'h80001000+64'(int'((random_word()%8)*8));latency=2+int'(random_word()%15);
      invalidate=1;tick();invalidate=0;memory[address>>3]={random_word(),random_word()};
      send(0,address,memory[address>>3],0,0,a);send(1,address,memory[address>>3],0,0,b);
      if(n%3==0)kill(a);else await_done(a);
      response_block=1;idle(4);response_block=0;await_done(b);drain();kill(a);kill(b);
    end
    random_stalls=0;lower_block=1;send(0,64'h80003000,0,0,0,d);idle(3);reset_machine();
    lower_block=0;send(0,64'h80000100,64'h1122334455667788,0,0,a);await_done(a);drain();
    require(merge_cases>0&&hit_under_miss>0&&partial_kills>0&&generation_cases==8&&write_races==8&&held_cases>0&&pressure_cases>0&&error_cases>0&&reset_cases==2,"CPU11_CACHE_NONVACUOUS","every mandatory case executed");
    held_response_store_order(1);held_response_store_order(8);
    require(ordering_cases==2,"CPU14_CACHE_ORDER_NONVACUOUS","both retained-response intervals executed");
    // Complete bank/port x request-kind x bank-relation x invalidation/error
    // x lower-latency domain. The consumer is offered on the actual refill
    // acceptance edge; only the cache bank can deny it in this preparation.
    for(int bank=0;bank<DATA_BANKS;bank++)for(int relation=0;relation<(DATA_BANKS==1?1:2);relation++)
      for(int writing=0;writing<2;writing++)for(int outcome=0;outcome<3;outcome++)
      for(int wait_profile=0;wait_profile<2;wait_profile++)begin : bank_domain
        logic[63:0] fill_address,demand_address,fill_value,demand_value;
        bit denied,accepted_first;
        drain();for(int slot=0;slot<ENTRIES;slot++)live[slot]='0;
        invalidate=1;tick();invalidate=0;
        fill_address=64'h80004000+64'(bank*8);
        demand_address=64'h80004800+64'(int'(((bank+relation)%DATA_BANKS)*8));
        fill_value=64'h1a20304050607080+64'(bank+bank_cells);
        demand_value=64'hb1c2d3e4f5061728+64'(bank+bank_cells);
        memory[fill_address>>3]=fill_value;memory[demand_address>>3]=demand_value;
        latency=wait_profile==0?3:13;force_error=outcome==2;
        send(0,fill_address,fill_value,0,outcome==2,a);
        while(!pending||delay!=0)tick();
        force_error=0;
        add_request(1,demand_address,demand_value,1'(writing),0,b);
        invalidate=outcome==1;check_collision=1;
        tick();check_collision=0;invalidate=0;accepted_first=last_accept;
        denied=writing==0&&outcome==0&&relation==0&&DATA_PORTS==1;
        require(accepted_first!=denied,"CPU14_CACHE_PRODUCT","collision result matches finite domain");
        if(!accepted_first)begin
          data_req_t held;held=req;
          tick();require(last_accept&&req==held,"CPU14_CACHE_RETRY_RELEASE","unchanged request accepted after fill");release_points++;
        end
        req_valid=0;await_done(a);await_done(b);drain();kill(a);kill(b);
        $display("CPU14_BANK_CELL bank=%0d relation=%0d kind=%0d outcome=%0d wait=%0d denied=%0d checks=%0d",
          bank,relation,writing,outcome,wait_profile,denied,checks);
        bank_cells++;
      end
    require(bank_cells==DATA_BANKS*(DATA_BANKS==1?1:2)*2*3*2,
      "CPU14_CACHE_DOMAIN","every declared legal product cell executed");
    require(collision_points==(DATA_PORTS==1?DATA_BANKS*2:0)&&release_points==collision_points,
      "CPU14_CACHE_RETRY_NONVACUOUS","all bank-denied requests subsequently accepted");
    require(bank_reads==checked_bank_reads&&bank_writes==checked_bank_writes&&bank_conflicts==checked_bank_denials,
      "CPU14_CACHE_COUNTERS","accepted port and denial counters agree with independent monitor");
    $display("CPU14_BANK_PASS seed=%0d banks=%0d ports=%0d cells=%0d conflicts=%0d releases=%0d parallel=%0d checks=%0d",
      seed,DATA_BANKS,DATA_PORTS,bank_cells,collision_points,release_points,parallel_points,checks);
    $display("CPU14_CACHE_PASS seed=%0d checks=%0d cycles=%0d accepted=%0d responses=%0d lower_reads=%0d lower_writes=%0d merge=%0d hit_under_miss=%0d partial_kill=%0d generations=%0d write_races=%0d held=%0d pressure=%0d errors=%0d resets=%0d",seed,checks,cycles,accepted,responses,lower_reads,lower_writes,merge_cases,hit_under_miss,partial_kills,generation_cases,write_races,held_cases,pressure_cases,error_cases,reset_cases);
    $finish;
  end
endmodule
