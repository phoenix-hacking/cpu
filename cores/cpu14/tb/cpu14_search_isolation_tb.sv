`timescale 1ns/1ps
module cpu14_search_isolation_tb #(parameter int SEARCH_PORTS=1);
  /* verilator lint_off BLKSEQ */ // Independent ordered testbench state.
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  localparam int E=8,BOUND=(E+SEARCH_PORTS-1)/SEARCH_PORTS;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  live_t raw_live[E],live[E];logic[E-1:0] address_valid,store_data_valid;
  logic[63:0] address[E],store_value[E];
  logic tx_valid,tx_ready=1,tx_rsp_valid,tx_rsp_ready;translate_req_t tx;translate_rsp_t tx_rsp;
  logic data_valid,data_ready,data_rsp_valid,data_rsp_ready;data_req_t data;data_rsp_t data_rsp;
  logic memory_issue,replay;logic[63:0] issue_token,replay_token,replay_pc;result_t result;
  memory_event_t event_record,completion,replay_record,translation;memory_debug_t debug;
  logic search_active;logic[E-1:0] search_mask;logic[15:0] search_cursor;logic[63:0] search_cycles,search_candidates,search_limited;
  logic lower_pending;data_req_t lower_owner;int response_delay;
  bit gate,head_enable,armed,mutate_fairness;int cycles,checks,cells,seed=1,period,hold_cycles;
  bit[E-1:0] translated;bit issued[256],done[256],expected_store[256];logic[63:0] expected_address[256],expected_value[256];
  int age_since_visit[E],max_age,accepted_requests,returned_responses,hot_count,iterations;
  always_comb begin
    logic[63:0] oldest;oldest='1;
    for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token<oldest)oldest=raw_live[i].token;
    for(int i=0;i<E;i++)begin live[i]=raw_live[i];live[i].head=head_enable&&raw_live[i].valid&&raw_live[i].token==oldest;end
  end
  assign data_ready=gate&&!lower_pending;
  assign data_rsp_valid=lower_pending&&response_delay==0;
  always_comb begin
    data_rsp='0;data_rsp.token=lower_owner.token;data_rsp.response.rdata=0;
  end
  cpu14_lsq_bounded #(.ENTRIES(E),.SEARCH_PORTS(SEARCH_PORTS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_BLIND),.live_i(live),.address_valid_i(address_valid),.store_data_valid_i(store_data_valid),.address_i(address),.store_data_i(store_value),
    .barrier_valid_i(1'b0),.barrier_token_i(64'b0),.snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(result),.result_ready_i(1'b1),.issue_o(memory_issue),.issue_token_o(issue_token),.replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_record),.completion_o(completion),.replay_o(replay_record),.translation_o(translation),.debug_o(debug),
    .search_active_o(search_active),.search_mask_o(search_mask),.search_cursor_o(search_cursor),.search_cycles_o(search_cycles),.search_candidates_o(search_candidates),.search_limited_cycles_o(search_limited));
  always @(posedge clk)begin
    if(!rst_n)begin tx_rsp_valid<=0;tx_rsp<='0;lower_pending<=0;lower_owner<='0;response_delay<=0;end
    else begin
      tx_rsp_valid<=tx_valid&&tx_ready;
      if(tx_valid&&tx_ready)begin tx_rsp<='0;tx_rsp.token<=tx.token;tx_rsp.pa<=tx.va;end
      if(lower_pending&&response_delay>0)response_delay<=response_delay-1;
      if(data_rsp_valid&&data_rsp_ready)lower_pending<=0;
      if(data_valid&&data_ready)begin lower_pending<=1;lower_owner<=data;response_delay<=hold_cycles;end
    end
  end
  task automatic require(input bit ok,input string id);checks++;if(!ok)$fatal(1,"%s cycles=%0d ports=%0d",id,cycles,SEARCH_PORTS);endtask
  task automatic tick;
    logic[E-1:0] observed;logic[63:0] returning;bit consume_result;
    #1;returning=result.token;consume_result=result.valid;
    if(rst_n)begin
      require(!replay,"CPU14_SEARCH_UNEXPECTED_REPLAY");
      if(translation.valid)for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token==translation.token)translated[i]=1;
      if(search_active)begin
        observed=search_mask;if(mutate_fairness&&armed)observed=0;
        require($countones(observed)<=SEARCH_PORTS,"CPU14_SEARCH_QUOTA_ORACLE");
        if(armed)for(int i=0;i<E;i++)if(raw_live[i].valid&&translated[i]&&!issued[int'(raw_live[i].token)])begin
          if(observed[i])age_since_visit[i]=0;else age_since_visit[i]++;
          if(age_since_visit[i]>max_age)max_age=age_since_visit[i];
          require(age_since_visit[i]<BOUND,"CPU14_SEARCH_FAIRNESS_ORACLE");
        end
      end
      if(memory_issue)begin
        require(!issued[int'(issue_token)],"CPU14_SEARCH_DUPLICATE_ISSUE");issued[int'(issue_token)]=1;
      end
      if(data_valid&&data_ready)begin
        require(data.request.addr==expected_address[int'(data.token)]&&data.request.size==3&&
          (data.request.kind==MEM_WRITE)==expected_store[int'(data.token)],"CPU14_SEARCH_REQUEST_ORACLE");
        if(expected_store[int'(data.token)])require(head_enable&&data.request.wdata==64'hbeef&&data.request.wstrb==8'hff,"CPU14_SEARCH_STORE_AUTHORIZATION");
        accepted_requests++;
      end
      if(data_rsp_valid&&data_rsp_ready)returned_responses++;
      if(result.valid)begin
        require(!done[int'(result.token)]&&!result.fault&&result.mem_valid,"CPU14_SEARCH_RESULT_OWNER");
        require(result.value==expected_value[int'(result.token)]&&result.mem_addr==expected_address[int'(result.token)],"CPU14_SEARCH_VALUE_ORACLE");
        done[int'(result.token)]=1;
      end
    end
    @(posedge clk);#1;cycles++;
    @(negedge clk);
    if(rst_n&&consume_result)for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token==returning)begin raw_live[i]='0;translated[i]=0;age_since_visit[i]=0;end
  endtask
  task automatic insert(input int slot,token,input bit store,input logic[63:0] va);
    raw_live[slot]='0;raw_live[slot].valid=1;raw_live[slot].token=64'(token);raw_live[slot].uop.pc=64'h80001000+64'(token*4);
    raw_live[slot].uop.length=4;raw_live[slot].uop.kind=OP_SERIAL;raw_live[slot].uop.insn=store?32'h3023:32'h3003;
    raw_live[slot].uop.raw=raw_live[slot].uop.insn;address[slot]=va;store_value[slot]=64'hbeef;
    expected_address[token]=va;expected_store[token]=store;expected_value[token]=0;translated[slot]=0;age_since_visit[slot]=0;
  endtask
  task automatic scenario(input int population,retry,hold_value);
    int n,before_checks;bit initial_complete,others_complete;logic[63:0] before_candidates;
    before_checks=checks;@(negedge clk);rst_n=0;gate=0;head_enable=0;armed=0;period=retry;hold_cycles=hold_value;
    address_valid='1;store_data_valid=0;accepted_requests=0;returned_responses=0;max_age=0;hot_count=0;
    for(int i=0;i<E;i++)begin raw_live[i]='0;address[i]=0;store_value[i]=0;translated[i]=0;age_since_visit[i]=0;end
    for(int i=0;i<256;i++)begin issued[i]=0;done[i]=0;expected_store[i]=0;expected_address[i]=0;expected_value[i]=0;end
    repeat(3)tick();rst_n=1;tick();
    for(int i=0;i<E;i++)insert(i,i+1,population==2&&i==0,64'h80000100+64'(population==2&&i==1?0:i*8));
    if(population==2)expected_value[2]=64'hbeef;
    n=0;while(!( &translated ))begin tick();n++;require(n<80,"CPU14_SEARCH_TRANSLATION_SETUP");end
    armed=1;before_candidates=search_candidates;iterations=0;
    while(debug.occupancy!=0||lower_pending||data_valid||result.valid)begin
      gate=(iterations+seed)%period==0;
      if(population==1&&!raw_live[0].valid&&hot_count<3)begin
        hot_count++;insert(0,16+hot_count,0,64'h80000100);
      end
      if(population==2)begin
        others_complete=1;for(int t=3;t<=E;t++)others_complete&=done[t];
        if(others_complete)store_data_valid[0]=1;
        if(done[2])head_enable=1;
      end
      tick();iterations++;require(iterations<1000,"CPU14_SEARCH_RELEASE_PROGRESS");
    end
    initial_complete=1;for(int t=1;t<=E;t++)initial_complete&=done[t];
    require(initial_complete&&accepted_requests==returned_responses&&search_candidates>before_candidates,"CPU14_SEARCH_FINAL_OWNER_LEDGER");
    if(population==1)require(hot_count==3&&done[17]&&done[18]&&done[19],"CPU14_SEARCH_REPLACEMENT_GENERATIONS");
    if(population==2)require(debug.forwarded==1&&debug.store_services==1,"CPU14_SEARCH_BLOCKED_STORE_ISOLATION");
    $display("CPU14_SEARCH_CELL population=%0d period=%0d hold=%0d ports=%0d checks=%0d max_age=%0d accepted=%0d",population,retry,hold_value,SEARCH_PORTS,checks-before_checks,max_age,accepted_requests);cells++;
  endtask
  initial begin
    checks=0;cycles=0;cells=0;void'($value$plusargs("SEED=%d",seed));mutate_fairness=$test$plusargs("MUTATE_FAIRNESS");
    for(int population=0;population<3;population++)for(int retry=0;retry<2;retry++)for(int held=0;held<2;held++)scenario(population,retry==0?2:8,held==0?2:7);
    require(cells==12,"CPU14_SEARCH_INVENTORY");$display("CPU14_SEARCH_ISOLATION_PASS seed=%0d ports=%0d cells=%0d checks=%0d cycles=%0d",seed,SEARCH_PORTS,cells,checks,cycles);$finish;
  end
endmodule
