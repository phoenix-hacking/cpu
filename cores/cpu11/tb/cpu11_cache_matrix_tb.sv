`timescale 1ns/1ps
// Independent transaction ledger. The backing memory captures reads at lower
// acceptance, making delayed old-generation refills distinguishable from new.
module cpu11_cache_matrix_tb #(parameter int ENTRIES=4,LINES=2,MSHRS=2);
  import cpu05_pkg::*;import cpu11_pkg::*;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t live[ENTRIES];
  logic invalidate,snoop;logic[63:0] snoop_addr;
  logic req_valid,req_ready,rsp_valid,rsp_ready,mem_valid,mem_ready,mem_rsp_valid,mem_rsp_ready;
  data_req_t req,mem_req;data_rsp_t rsp,mem_rsp;
  logic[63:0] hits,misses,merges,stale;logic[15:0] occupancy,max_occupancy;
  cpu11_dcache #(.ENTRIES(ENTRIES),.LINES(LINES),.MSHRS(MSHRS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.live_i(live),.invalidate_i(invalidate),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),.rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .mem_valid_o(mem_valid),.mem_ready_i(mem_ready),.mem_req_o(mem_req),.mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .hits_o(hits),.misses_o(misses),.merges_o(merges),.stale_o(stale),.occupancy_o(occupancy),.max_occupancy_o(max_occupancy));
  typedef struct packed {bit accepted,done,alive,error;logic[63:0] value;} expected_t;
  expected_t expected[longint unsigned];
  logic[63:0] memory[longint unsigned];
  logic[63:0] next_token=1,checks,cycles,accepted,responses,lower_reads,lower_writes,killed_responses;
  logic[63:0] merge_cases,hit_under_miss,partial_kills,generation_cases,write_races,held_cases,pressure_cases,error_cases,reset_cases;
  logic[63:0] generation,issue_generation[longint unsigned],transport_seen[longint unsigned];
  bit pending,lower_block,response_block,random_stalls=0;
  int delay,latency=9;data_req_t pending_req;data_rsp_t pending_rsp;
  bit last_accept;int unsigned seed=1,rng=1;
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
    if(last_accept)begin
      require(expected.exists(req.token)&&!expected[req.token].accepted,"CPU11_CACHE_REQUEST_OWNER","request lifetime");
      expected[req.token].accepted=1;accepted++;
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
      require(!transport_seen.exists(observed.token),"CPU11_CACHE_TRANSPORT_REUSE","physical transport lifetime");
      transport_seen[observed.token]=generation;issue_generation[observed.token]=generation;
      pending=1;pending_req=observed;pending_rsp='0;pending_rsp.token=observed.token;pending_rsp.response.id=observed.request.id;
      pending_rsp.response.error=observed.request.addr[11:0]==12'hfe0;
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
    require(cycles<300000,"CPU11_CACHE_TIMEOUT","campaign bound");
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
    @(negedge clk);rst_n=0;req_valid=0;req='0;invalidate=0;snoop=0;snoop_addr=0;lower_block=0;response_block=0;
    pending=0;mem_rsp_valid=0;mem_rsp='0;mem_ready=0;rsp_ready=0;delay=0;
    for(int i=0;i<ENTRIES;i++)live[i]='0;
    expected.delete();transport_seen.delete();issue_generation.delete();generation++;
    repeat(2)@(posedge clk);#1;rst_n=1;reset_cases++;tick();
  endtask
  int matrix_cells;
  bit mutate_waiter;
  task automatic waiter_product();
    logic[63:0] token[3],pressure_token,start,reads_before,misses_before;
    int attempts;
    for(int waiters=1;waiters<=3;waiters++)for(int killed_mask=0;killed_mask<(1<<waiters);killed_mask++)
    for(int refill=0;refill<3;refill++)for(int pressure=1;pressure<=2;pressure++)begin
      reset_machine();start=checks;latency=80;lower_block=refill==0;
      memory[64'h80000100>>3]=64'hfedcba9876543210;memory[64'h80000208>>3]=64'h8877665544332211;
      reads_before=lower_reads;misses_before=misses;
      for(int w=0;w<waiters;w++)send(w,64'h80000100,64'hfedcba9876543210,0,0,token[w]);
      if(pressure==2)send(3,64'h80000208,64'h8877665544332211,0,0,pressure_token);
      require(occupancy==16'(pressure)&&merges==64'(waiters-1),"CPU11_CACHE_MATRIX_PRESSURE","actual allocated MSHRs and merged waiters");
      if(refill==0)begin
        attempts=0;while(!mem_valid)begin tick();attempts++;require(attempts<20,"CPU11_CACHE_MATRIX_OFFER","lower offer exists");end
        require(!pending,"CPU11_CACHE_MATRIX_OFFER","offer has not been accepted");
      end else begin
        attempts=0;while(!pending)begin tick();attempts++;require(attempts<20,"CPU11_CACHE_MATRIX_ACCEPT","lower acceptance");end
        if(refill==2)while(delay!=0)tick();
        else require(delay>0,"CPU11_CACHE_MATRIX_PENDING","response remains outstanding");
      end
      for(int w=0;w<waiters;w++)if((killed_mask&(1<<w))!=0)kill(token[w]);
      // Fault injection changes only the independent observation and is reached
      // by the same campaign/binary as the passing control.
      if(mutate_waiter&&killed_mask!=0)begin
        for(int w=0;w<waiters;w++)if((killed_mask&(1<<w))!=0)expected[token[w]].done=1;
      end
      lower_block=0;
      for(int w=0;w<waiters;w++)if((killed_mask&(1<<w))==0)await_done(token[w]);
      if(pressure==2)await_done(pressure_token);
      drain();
      for(int w=0;w<waiters;w++)begin
        require(expected[token[w]].done==((killed_mask&(1<<w))==0),"CPU11_CACHE_MATRIX_WAITER","only surviving exact consumers complete");
        kill(token[w]);
      end
      if(pressure==2)kill(pressure_token);
      require(lower_reads==reads_before+64'(pressure)&&misses==misses_before+64'(pressure),"CPU11_CACHE_MATRIX_TRANSPORT","one physical read per MSHR despite consumer count/kills");
      $display("CPU11_MATRIX id=CPU11-V008 group=waiter-refill cell=waiters=%0d,killed=%0d,refill=%0d,pressure=%0d checks=%0d",waiters,killed_mask,refill,pressure,checks-start);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));rng=seed==0?1:seed;mutate_waiter=$test$plusargs("MUTATE_WAITER");
    waiter_product();
    if(mutate_waiter)$fatal(1,"CPU11_CACHE_MATRIX_MUTATION_NOT_REACHED");
    require(matrix_cells==84,"CPU11_CACHE_MATRIX_COUNT","all legal waiter subsets, phases and MSHR pressures");
    $display("CPU11_CACHE_MATRIX_PASS cells=%0d checks=%0d cycles=%0d",matrix_cells,checks,cycles);$finish;
  end
endmodule
