`timescale 1ns/1ps
// Independent protocol/value ledger for the standalone CPU14 delivery leaves.
// No CPU issue/rename state or DUT transition helper is used by this oracle.
module cpu14_operand_delivery_tb #(
  parameter int BANKS=4,READ_PORTS=1,WRITE_PORTS=2
);
  import cpu14_operand_pkg::*;
  localparam int CONSUMERS=6,BYPASS_PORTS=2,PRODUCERS=6,DEPTH=3,REGISTERS=64;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic flush=0;
  logic[CONSUMERS-1:0] allocate_valid,allocate_ready,kill,consume_ready,occupied;
  collector_request_t allocation[CONSUMERS];
  logic[63:0] kill_token[CONSUMERS];
  operand_bypass_t bypass[BYPASS_PORTS];
  bank_request_t read_request[CONSUMERS][OPERANDS];
  bank_response_t response[CONSUMERS][OPERANDS];
  logic[OPERANDS-1:0] read_grant[CONSUMERS],captured[CONSUMERS];
  operand_packet_t operands[CONSUMERS];
  logic[63:0] bank_reads,bank_conflicts,bypass_captures,stale_responses;
  int response_mode[CONSUMERS][OPERANDS];
  logic[63:0] prf_generation[256],prf_value[256];
  logic wb_flush=0,recover=0,inclusive=0;
  logic[63:0] recover_token=0;
  writeback_owner_t write_owner[REGISTERS];
  writeback_result_t results[PRODUCERS],writes[WRITE_PORTS];
  logic[PRODUCERS-1:0] result_ready;
  logic[WRITE_PORTS-1:0] write_ready,durable_write,busy_clear;
  int unsigned occupancy[WRITE_PORTS];
  logic[63:0] enqueued,written,discarded;
  cpu14_operand_collector #(.CONSUMERS(CONSUMERS),.BANKS(BANKS),.READ_PORTS(READ_PORTS),.BYPASS_PORTS(BYPASS_PORTS)) collector(
    .clk_i(clk),.rst_ni(rst_n),.flush_i(flush),.allocate_valid_i(allocate_valid),.allocate_i(allocation),
    .allocate_ready_o(allocate_ready),.kill_i(kill),.kill_token_i(kill_token),.bypass_i(bypass),
    .read_o(read_request),.read_grant_o(read_grant),.response_i(response),.operand_o(operands),
    .consume_ready_i(consume_ready),.occupied_o(occupied),.captured_o(captured),
    .bank_reads_o(bank_reads),.bank_conflicts_o(bank_conflicts),.bypass_captures_o(bypass_captures),.stale_responses_o(stale_responses));
  cpu14_writeback_queue #(.PRODUCERS(PRODUCERS),.WRITE_PORTS(WRITE_PORTS),.DEPTH(DEPTH),.REGISTERS(REGISTERS)) writeback(
    .clk_i(clk),.rst_ni(rst_n),.flush_i(wb_flush),.recover_i(recover),.inclusive_i(inclusive),.recover_token_i(recover_token),
    .owner_i(write_owner),.result_i(results),.result_ready_o(result_ready),.write_o(writes),.write_ready_i(write_ready),
    .durable_write_o(durable_write),.busy_clear_o(busy_clear),.occupancy_o(occupancy),
    .enqueued_o(enqueued),.written_o(written),.discarded_o(discarded));

  logic[CONSUMERS-1:0] model_valid;
  collector_request_t model_owner[CONSUMERS];
  logic[OPERANDS-1:0] model_captured[CONSUMERS];
  logic[OPERANDS-1:0][63:0] expected_value[CONSUMERS];
  int grant_wait[CONSUMERS][OPERANDS];
  writeback_result_t pending[longint unsigned];
  bit already_written[longint unsigned];
  writeback_result_t held_write[WRITE_PORTS];
  logic[WRITE_PORTS-1:0] held_valid;
  logic[CONSUMERS-1:0] accepted_alloc;
  logic[PRODUCERS-1:0] accepted_result;
  writeback_result_t accepted_write[WRITE_PORTS];
  longint unsigned checks=0,cycles=0,cells=0,writeback_cells=0;
  longint unsigned captures_checked=0,packets_checked=0,reads_checked=0,conflicts_checked=0,stale_checked=0;
  longint unsigned partial_checked=0,reuse_checked=0,kills_checked=0,held_checked=0,bypass_checked=0;
  longint unsigned writes_checked=0,pressure_checked=0,duplicate_checked=0,reset_checked=0;
  logic[63:0] next_token=1,wb_next_token=100000;
  int unsigned seed=1,random_state=1;
  bit negative_lost=0,negative_early=0,mutation_fired=0;

  function automatic logic[63:0] producer_value(input logic[7:0] physical,input logic[63:0] generation);
    return (generation*64'h9e37_79b9_7f4a_7c15)^{24'b0,physical,32'hd35a_98b7}^64'(seed);
  endfunction
  function automatic logic[63:0] result_value(input logic[7:0] physical,input logic[63:0] generation,token);
    return producer_value(physical,generation)^(token*64'h1345_798b_d123_765f);
  endfunction
  function automatic int unsigned random_word();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;return random_state;
  endfunction
  task automatic require(input bit okay,input string id,input string detail);
    checks++;if(!okay)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);
  endtask
  function automatic bit active_write(input writeback_result_t value);
    logic unused_payload;unused_payload=^value.value;
    if(!value.valid||wb_flush||int'(value.physical)>=REGISTERS)return 0;
    if(recover&&(value.token>recover_token||(inclusive&&value.token==recover_token)))return 0;
    return write_owner[int'(value.physical)].valid&&write_owner[int'(value.physical)].token==value.token&&
      write_owner[int'(value.physical)].generation==value.generation;
  endfunction
  function automatic bit all_ready();
    for(int c=0;c<CONSUMERS;c++)if(model_valid[c]&&!(&model_captured[c]))return 0;
    return 1;
  endfunction
  function automatic bit wb_empty();
    if(pending.num()!=0)return 0;
    for(int p=0;p<PRODUCERS;p++)if(results[p].valid)return 0;
    for(int p=0;p<WRITE_PORTS;p++)if(occupancy[p]!=0)return 0;
    return 1;
  endfunction
  always_comb begin
    for(int c=0;c<CONSUMERS;c++)for(int s=0;s<OPERANDS;s++)begin
      response[c][s]='0;
      if(read_request[c][s].valid&&response_mode[c][s]!=0)begin
        response[c][s].valid=1;
        response[c][s].consumer_token=model_owner[c].token-(response_mode[c][s]==3?64'd1:64'd0);
        response[c][s].physical=read_request[c][s].physical;
        response[c][s].generation=prf_generation[read_request[c][s].physical]+(response_mode[c][s]==2?64'd1:64'd0);
        response[c][s].value=prf_value[read_request[c][s].physical];
      end
    end
  end

  // This monitor predicts capture from actual granted transfers and an
  // independent producer-value ledger. It does not inspect DUT private state.
  task automatic monitor();
    int bank_count[BANKS];
    bit killed,match_found,should_request,packet_ready;
    logic[63:0] match_value;
    logic[OPERANDS-1:0] prior_capture;
    operand_packet_t observed;
    logic observed_clear;
    longint unsigned remove_tokens[$];
    accepted_alloc='0;accepted_result='0;
    for(int p=0;p<WRITE_PORTS;p++)accepted_write[p]='0;
    if(!rst_n)begin
      model_valid='0;pending.delete();already_written.delete();held_valid='0;
      for(int c=0;c<CONSUMERS;c++)begin model_owner[c]='0;model_captured[c]=0;expected_value[c]='0;for(int s=0;s<OPERANDS;s++)grant_wait[c][s]=0;end
      return;
    end
    for(int b=0;b<BANKS;b++)bank_count[b]=0;
    for(int c=0;c<CONSUMERS;c++)begin
      require(occupied[c]==model_valid[c],"CPU14_COLLECTOR_OWNER","slot occupancy differs");
      killed=flush||(kill[c]&&model_valid[c]&&kill_token[c]==model_owner[c].token);
      require(captured[c]==model_captured[c],"CPU14_CAPTURE_MASK","captured-source ledger differs");
      packet_ready=model_valid[c]&&(&model_captured[c])&&!killed;
      observed=operands[c];
      require(observed.captured==model_captured[c],"CPU14_CAPTURE_MASK","packet capture mask differs");
      if(negative_lost&&!mutation_fired&&packet_ready&&model_owner[c].source[0].used)begin
        observed.value[0]^=64'h0100_0000_0000_0001;mutation_fired=1;
      end
      require(observed.valid==packet_ready,"CPU14_EARLY_OPERAND_READY","output readiness precedes complete delivery or survives kill");
      if(packet_ready)begin
        require(observed.token==model_owner[c].token,"CPU14_COLLECTOR_OWNER","packet consumer changed");
        for(int s=0;s<OPERANDS;s++)begin
          require(observed.value[s]==expected_value[c][s],"CPU14_OPERAND_VALUE",$sformatf("consumer=%0d source=%0d",c,s));
          require(observed.used[s]==model_owner[c].source[s].used&&observed.physical[s]==model_owner[c].source[s].physical&&
            observed.generation[s]==model_owner[c].source[s].generation,"CPU14_OPERAND_IDENTITY","captured producer identity changed");
        end
        packets_checked++;
        if(!consume_ready[c])held_checked++;
      end
      prior_capture=model_captured[c];
      for(int s=0;s<OPERANDS;s++)begin
        match_found=0;match_value=0;
        for(int p=0;p<BYPASS_PORTS;p++)if(bypass[p].valid&&bypass[p].physical==model_owner[c].source[s].physical&&
          bypass[p].generation==model_owner[c].source[s].generation&&!match_found)begin match_found=1;match_value=bypass[p].value;end
        should_request=model_valid[c]&&!killed&&!prior_capture[s]&&model_owner[c].source[s].used&&
          model_owner[c].source[s].kind==SOURCE_PRF&&!match_found;
        require(read_request[c][s].valid==should_request,"CPU14_BANK_REQUEST","physical-read demand differs");
        require(!read_grant[c][s]||should_request,"CPU14_BANK_GRANT","grant without required read");
        if(should_request)begin
          require(read_request[c][s].physical==model_owner[c].source[s].physical&&
            read_request[c][s].generation==model_owner[c].source[s].generation&&
            read_request[c][s].consumer_token==model_owner[c].token,"CPU14_BANK_IDENTITY","requested producer differs");
          if(read_grant[c][s])begin bank_count[int'(model_owner[c].source[s].physical)%BANKS]++;reads_checked++;grant_wait[c][s]=0;end
          else begin conflicts_checked++;grant_wait[c][s]++;end
          require(grant_wait[c][s]<CONSUMERS*OPERANDS+1,"CPU14_BANK_STARVATION","persistent read exceeded round-robin bound");
        end else grant_wait[c][s]=0;
        if(model_valid[c]&&!killed&&!prior_capture[s]&&model_owner[c].source[s].used)begin
          if((model_owner[c].source[s].kind==SOURCE_PRF||model_owner[c].source[s].kind==SOURCE_BYPASS)&&match_found)begin
            require(match_value==expected_value[c][s],"CPU14_TEST_PRODUCER","bypass fixture value differs");
            model_captured[c][s]=1;captures_checked++;bypass_checked++;
          end else if(should_request&&read_grant[c][s]&&response[c][s].valid)begin
            if(response[c][s].consumer_token==model_owner[c].token&&response[c][s].physical==model_owner[c].source[s].physical&&
               response[c][s].generation==model_owner[c].source[s].generation)begin
              require(response[c][s].value==expected_value[c][s],"CPU14_TEST_PRODUCER","PRF fixture value differs");
              model_captured[c][s]=1;captures_checked++;
            end else stale_checked++;
          end
        end
      end
      if(model_valid[c]&&(|prior_capture)&&!(&prior_capture))partial_checked++;
      if(killed)begin if(model_valid[c])kills_checked++;model_valid[c]=0;model_captured[c]=0;end
      else if(packet_ready&&consume_ready[c])begin model_valid[c]=0;model_captured[c]=0;end
      if(allocate_valid[c]&&allocate_ready[c])begin
        require(!model_valid[c],"CPU14_COLLECTOR_OVERWRITE","allocation overwrote a live consumer");
        accepted_alloc[c]=1;model_valid[c]=1;model_owner[c]=allocation[c];model_captured[c]=0;
        for(int s=0;s<OPERANDS;s++)begin
          case(allocation[c].source[s].kind)
            SOURCE_ZERO:expected_value[c][s]=0;
            SOURCE_IMMEDIATE:expected_value[c][s]=allocation[c].source[s].value;
            default:expected_value[c][s]=producer_value(allocation[c].source[s].physical,allocation[c].source[s].generation);
          endcase
          if(!allocation[c].source[s].used)expected_value[c][s]=0;
          if(!allocation[c].source[s].used||allocation[c].source[s].kind inside {SOURCE_ZERO,SOURCE_IMMEDIATE})model_captured[c][s]=1;
        end
      end
    end
    for(int b=0;b<BANKS;b++)require(bank_count[b]<=READ_PORTS,"CPU14_BANK_CAPACITY","too many physical reads");

    foreach(pending[token])if(!active_write(pending[token]))remove_tokens.push_back(token);
    foreach(remove_tokens[i])pending.delete(remove_tokens[i]);
    for(int p=0;p<WRITE_PORTS;p++)begin
      observed_clear=busy_clear[p];
      if(negative_early&&!mutation_fired&&writes[p].valid&&!write_ready[p])begin observed_clear=1;mutation_fired=1;end
      require(observed_clear==(writes[p].valid&&write_ready[p])&&durable_write[p]==observed_clear,
        "CPU14_EARLY_BUSY_CLEAR","busy clear did not coincide with a durable accepted write");
      require(occupancy[p]<=DEPTH,"CPU14_WRITEBACK_CAPACITY","queue exceeded depth");
      if(held_valid[p]&&active_write(held_write[p]))begin
        require(writes[p]===held_write[p],"CPU14_WRITEBACK_HOLD","stalled live result moved or changed");held_checked++;
      end
      if(writes[p].valid)begin
        require(active_write(writes[p]),"CPU14_STALE_WRITEBACK","stale or killed result was exposed");
        require(pending.exists(writes[p].token)!=0,"CPU14_DUPLICATE_WRITEBACK","write has no accepted producer");
        require(writes[p]===pending[writes[p].token],"CPU14_WRITEBACK_VALUE","staged payload or ownership changed");
        if(write_ready[p])begin
          require(already_written.exists(writes[p].token)==0,"CPU14_DUPLICATE_WRITEBACK","owner wrote twice");
          already_written[writes[p].token]=1;pending.delete(writes[p].token);accepted_write[p]=writes[p];writes_checked++;
        end
      end
      held_valid[p]=writes[p].valid&&!write_ready[p];held_write[p]=writes[p];
    end
    for(int p=0;p<PRODUCERS;p++)if(results[p].valid)begin
      if(result_ready[p])begin
        accepted_result[p]=1;
        if(active_write(results[p]))begin
          require(results[p].value==result_value(results[p].physical,results[p].generation,results[p].token),"CPU14_TEST_PRODUCER","WB fixture value differs");
          if(already_written.exists(results[p].token)!=0)duplicate_checked++;
          else if(pending.exists(results[p].token)==0)pending[results[p].token]=results[p];
          else duplicate_checked++;
        end
      end else pressure_checked++;
    end
  endtask
  task automatic step();
    #1;monitor();@(posedge clk);#1;
    for(int c=0;c<CONSUMERS;c++)if(accepted_alloc[c])allocate_valid[c]=0;
    for(int p=0;p<PRODUCERS;p++)if(accepted_result[p])results[p].valid=0;
    for(int p=0;p<WRITE_PORTS;p++)if(accepted_write[p].valid&&
      write_owner[int'(accepted_write[p].physical)].token==accepted_write[p].token&&
      write_owner[int'(accepted_write[p].physical)].generation==accepted_write[p].generation)write_owner[int'(accepted_write[p].physical)].valid=0;
    cycles++;@(negedge clk);
  endtask
  task automatic quiet_collectors();
    flush=1;allocate_valid=0;kill=0;consume_ready=0;for(int p=0;p<BYPASS_PORTS;p++)bypass[p]='0;
    step();flush=0;step();require(model_valid==0,"CPU14_TEST_DRAIN","collector did not drain");
  endtask
  task automatic collector_cell(input int consumers,kind,wait_cycles,kill_mode,reuse_index,spread);
    int watchdog,physical;
    logic[63:0] reads_before;
    quiet_collectors();
    for(int c=0;c<CONSUMERS;c++)begin
      allocation[c]='0;allocation[c].token=next_token;next_token++;
      for(int s=0;s<OPERANDS;s++)begin
        physical=(spread!=0)?c*OPERANDS+s:(c*OPERANDS+s)*BANKS;
        require(physical>=0&&physical<256,"CPU14_TEST_RANGE","PRF index exceeded test table");
        allocation[c].source[s].used=1;allocation[c].source[s].kind=s==1?source_kind_t'(kind):SOURCE_PRF;
        allocation[c].source[s].physical=8'(physical);allocation[c].source[s].generation=next_token+64'(s*97);
        allocation[c].source[s].value=64'hc070_0000_0000_0000+next_token+64'(s);
        prf_generation[physical]=allocation[c].source[s].generation;
        prf_value[physical]=producer_value(8'(physical),allocation[c].source[s].generation);
        response_mode[c][s]=s==0?1:0;
      end
      allocate_valid[c]=c<consumers;
    end
    step();watchdog=0;
    while(!model_captured[0][0])begin step();watchdog++;require(watchdog<40,"CPU14_TEST_TIMEOUT","first source not captured");end
    if(reuse_index!=0)for(int c=0;c<consumers;c++)if(model_captured[c][0])begin
      physical=int'(model_owner[c].source[0].physical);prf_generation[physical]++;
      prf_value[physical]=producer_value(8'(physical),prf_generation[physical]);reuse_checked++;
    end
    // Exercise both mismatched generation and mismatched consumer response
    // identities while another captured source is retained.
    for(int c=0;c<consumers;c++)for(int s=1;s<OPERANDS;s++)response_mode[c][s]=(wait_cycles[0]?3:2);
    repeat(wait_cycles+1)step();
    if(kill_mode==1)begin kill[0]=1;kill_token[0]=model_owner[0].token;step();kill=0;end
    for(int c=0;c<consumers;c++)for(int s=0;s<OPERANDS;s++)response_mode[c][s]=1;
    if(kind==int'(SOURCE_BYPASS))for(int c=0;c<consumers;c++)if(model_valid[c])begin
      bypass[0].valid=1;bypass[0].physical=model_owner[c].source[1].physical;
      bypass[0].generation=model_owner[c].source[1].generation+1;bypass[0].value=64'hbad;
      bypass[1]=bypass[0];bypass[1].generation=model_owner[c].source[1].generation;bypass[1].value=expected_value[c][1];
      step();bypass[0]='0;bypass[1]='0;
    end
    watchdog=0;while(!all_ready())begin step();watchdog++;require(watchdog<60,"CPU14_TEST_TIMEOUT","pending operand failed to complete");end
    step();reads_before=reads_checked;
    for(int c=0;c<consumers;c++)for(int s=0;s<OPERANDS;s++)begin
      physical=int'(model_owner[c].source[s].physical);prf_generation[physical]++;prf_value[physical]^=64'h1bad_0000_0000_0001;
    end
    repeat(wait_cycles+1)step();
    require(reads_checked==reads_before,"CPU14_CAPTURE_REREAD","captured source was reread");
    if(kill_mode==2)begin kill[0]=1;kill_token[0]=model_owner[0].token;step();kill=0;end
    consume_ready='1;step();consume_ready=0;step();
    require(model_valid==0,"CPU14_TEST_DRAIN","completed operands did not drain");
    cells++;
    $display("CPU14_OPERAND_CELL consumers=%0d kind=%0d wait=%0d kill=%0d reuse=%0d spread=%0d",consumers,kind,wait_cycles,kill_mode,reuse_index,spread);
  endtask
  task automatic opportunistic_bypass();
    quiet_collectors();allocation[0]='0;allocation[0].token=next_token;next_token++;
    allocation[0].source[0].used=1;allocation[0].source[0].kind=SOURCE_PRF;
    allocation[0].source[0].physical=9;allocation[0].source[0].generation=next_token;
    prf_generation[9]=next_token;prf_value[9]=producer_value(9,next_token);response_mode[0][0]=1;
    allocate_valid[0]=1;step();
    bypass[0].valid=1;bypass[0].physical=9;bypass[0].generation=next_token;bypass[0].value=producer_value(9,next_token);
    #1;require(!read_request[0][0].valid,"CPU14_BYPASS_READ","matching bypass consumed a PRF read");
    step();bypass[0]='0;step();consume_ready[0]=1;step();consume_ready=0;step();
  endtask
  task automatic consumer_reuse();
    logic[63:0] old_token;
    quiet_collectors();allocation[0]='0;allocation[0].token=next_token;next_token++;
    allocation[0].source[0].used=1;allocation[0].source[0].kind=SOURCE_PRF;
    allocation[0].source[0].physical=7;allocation[0].source[0].generation=47;
    prf_generation[7]=47;prf_value[7]=producer_value(7,47);response_mode[0][0]=0;
    allocate_valid[0]=1;step();old_token=model_owner[0].token;
    kill[0]=1;kill_token[0]=old_token;step();kill=0;
    allocation[0].token=next_token;next_token++;allocate_valid[0]=1;step();
    kill[0]=1;kill_token[0]=old_token;response_mode[0][0]=3;repeat(3)step();
    require(model_valid[0]&&!model_captured[0][0],"CPU14_CONSUMER_REUSE","stale kill/response reached reused slot");
    kill=0;response_mode[0][0]=1;repeat(3)step();consume_ready[0]=1;step();consume_ready=0;step();
    reuse_checked++;
  endtask
  task automatic offer_results(input int count,first_physical);
    require(count<=PRODUCERS,"CPU14_TEST_RANGE","bad producer count");
    for(int p=0;p<count;p++)begin
      require(!results[p].valid,"CPU14_TEST_OVERWRITE","upstream result changed while stalled");
      write_owner[first_physical+p].valid=1;write_owner[first_physical+p].token=wb_next_token;wb_next_token++;
      write_owner[first_physical+p].generation++;
      results[p]='0;results[p].valid=1;results[p].physical=8'(first_physical+p);
      results[p].token=write_owner[first_physical+p].token;results[p].generation=write_owner[first_physical+p].generation;
      results[p].value=result_value(results[p].physical,results[p].generation,results[p].token);
    end
  endtask
  task automatic drain_writes(input int pattern);
    int watchdog;
    watchdog=0;
    while(!wb_empty())begin
      case(pattern)
        0:write_ready='1;
        1:for(int p=0;p<WRITE_PORTS;p++)write_ready[p]=(watchdog%WRITE_PORTS)==p;
        default:begin write_ready=WRITE_PORTS'(random_word());if(watchdog%3==0)write_ready='1;end
      endcase
      step();watchdog++;require(watchdog<200,"CPU14_WRITEBACK_TIMEOUT","live results did not drain");
    end
    write_ready=0;step();
  endtask
  task automatic writeback_cell(input int kill_mode,delay_cycles,pattern);
    int watchdog;
    logic[63:0] cutoff;
    require(wb_empty(),"CPU14_TEST_DRAIN","prior WB cell remains live");
    write_ready=0;offer_results(WRITE_PORTS*DEPTH,0);watchdog=0;
    while(|result_ready || results[0].valid)begin
      step();watchdog++;require(watchdog<20,"CPU14_TEST_TIMEOUT","initial queue fill failed");
      begin bit remaining;remaining=0;for(int p=0;p<PRODUCERS;p++)remaining|=results[p].valid;if(!remaining)break;end
    end
    for(int p=0;p<WRITE_PORTS;p++)require(occupancy[p]==DEPTH,"CPU14_WRITEBACK_CAPACITY","initial queue did not fill");
    cutoff=write_owner[(WRITE_PORTS*DEPTH)/2].token;
    offer_results(PRODUCERS,16);repeat(delay_cycles+2)step();
    if(kill_mode!=0)begin
      recover=1;inclusive=kill_mode==2;recover_token=cutoff;step();
      for(int p=0;p<REGISTERS;p++)if(write_owner[p].valid&&
          (write_owner[p].token>cutoff||(inclusive&&write_owner[p].token==cutoff)))write_owner[p].valid=0;
      recover=0;inclusive=0;
    end
    drain_writes(pattern);writeback_cells++;
    $display("CPU14_WRITEBACK_CELL kill=%0d delay=%0d pattern=%0d",kill_mode,delay_cycles,pattern);
  endtask
  task automatic writeback_reuse_and_duplicate();
    writeback_result_t old;
    write_ready=0;offer_results(1,0);step();old=results[0];old.valid=1;
    results[1]=old;step();
    require(pending.num()==1,"CPU14_DUPLICATE_WRITEBACK","duplicate input expanded live ownership");
    drain_writes(0);
    offer_results(1,0);step();old=results[0];old.valid=1;
    results[1]=old;write_ready='1;step();write_ready=0;
    for(int p=0;p<WRITE_PORTS;p++)require(occupancy[p]==0,"CPU14_DUPLICATE_WRITEBACK","same-edge duplicate was re-enqueued");
    require(wb_empty(),"CPU14_DUPLICATE_WRITEBACK","same-edge duplicate survived its owner's write");
    offer_results(1,0);step();old=results[0];old.valid=1;
    write_owner[0].generation++;write_owner[0].token=wb_next_token;wb_next_token++;step();
    results[0]=old;step();
    require(pending.num()==0,"CPU14_STALE_WRITEBACK","old physical owner survived reuse");
    results[0]='0;results[0].valid=1;results[0].physical=0;results[0].token=write_owner[0].token;
    results[0].generation=write_owner[0].generation;results[0].value=result_value(0,results[0].generation,results[0].token);
    step();drain_writes(0);reuse_checked++;
    offer_results(1,4);step();wb_flush=1;step();wb_flush=0;write_owner[4].valid=0;drain_writes(0);
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));random_state=(seed!=0)?seed:1;
    negative_lost=$test$plusargs("NEG_LOST_SOURCE");negative_early=$test$plusargs("NEG_EARLY_BUSY");
    allocate_valid=0;kill=0;consume_ready=0;write_ready=0;model_valid=0;held_valid=0;
    for(int c=0;c<CONSUMERS;c++)begin allocation[c]='0;kill_token[c]=0;for(int s=0;s<OPERANDS;s++)response_mode[c][s]=0;end
    for(int p=0;p<BYPASS_PORTS;p++)bypass[p]='0;
    for(int p=0;p<PRODUCERS;p++)results[p]='0;
    for(int p=0;p<REGISTERS;p++)write_owner[p]='0;
    for(int p=0;p<256;p++)begin prf_generation[p]=0;prf_value[p]=0;end
    repeat(2)step();rst_n=1;step();
    for(int consumers=1;consumers<=CONSUMERS;consumers++)for(int kind=0;kind<4;kind++)
      for(int delay_cycles=0;delay_cycles<4;delay_cycles++)for(int kill_mode=0;kill_mode<3;kill_mode++)
      for(int reuse_index=0;reuse_index<2;reuse_index++)for(int spread=0;spread<2;spread++)
        collector_cell(consumers,kind,delay_cycles,kill_mode,reuse_index,spread);
    opportunistic_bypass();consumer_reuse();
    for(int kill_mode=0;kill_mode<3;kill_mode++)for(int delay_cycles=0;delay_cycles<4;delay_cycles++)
      for(int pattern=0;pattern<3;pattern++)writeback_cell(kill_mode,delay_cycles,pattern);
    writeback_reuse_and_duplicate();
    // Reset a populated write queue; its external ownership table participates
    // in reset, so late pre-reset producer traffic cannot revive an owner.
    offer_results(1,0);step();rst_n=0;for(int p=0;p<REGISTERS;p++)write_owner[p].valid=0;
    repeat(2)step();rst_n=1;step();require(wb_empty()&&model_valid==0,"CPU14_RESET_RETENTION","reset retained speculative delivery state");reset_checked++;
    require(cells==1152&&writeback_cells==36,"CPU14_PRODUCT_INCOMPLETE","finite cell inventory changed");
    require(reads_checked>0&&conflicts_checked>0&&stale_checked>0&&partial_checked>0&&reuse_checked>0&&
      kills_checked>0&&held_checked>0&&bypass_checked>0&&writes_checked>0&&pressure_checked>0&&duplicate_checked>0,
      "CPU14_OBSERVATION_EMPTY","required interaction was not observed");
    require(!negative_lost&&!negative_early,"CPU14_MUTATION_MISSED","negative control did not reach its checker");
    $display("CPU14_OPERAND_PASS seed=%0d banks=%0d read_ports=%0d write_ports=%0d cells=%0d wb_cells=%0d checks=%0d captures=%0d packets=%0d reads=%0d conflicts=%0d stale=%0d partial=%0d reuse=%0d kills=%0d held=%0d bypass=%0d writes=%0d pressure=%0d duplicates=%0d resets=%0d",seed,BANKS,READ_PORTS,WRITE_PORTS,cells,writeback_cells,checks,captures_checked,packets_checked,reads_checked,conflicts_checked,stale_checked,partial_checked,reuse_checked,kills_checked,held_checked,bypass_checked,writes_checked,pressure_checked,duplicate_checked,reset_checked);
    $finish;
  end
  initial begin #20000000;$fatal(1,"CPU14_OPERAND_TIMEOUT");end
  logic unused_counters;
  assign unused_counters=^{bank_reads,bank_conflicts,bypass_captures,stale_responses,enqueued,written,discarded};
endmodule
