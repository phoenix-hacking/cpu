`timescale 1ns/1ps
// Independent completion ownership ledger. Expected payloads are generated
// from dynamic identities, and staged membership is inferred from accepted
// public ingress/durable interfaces, never the implementation's queues.
module cpu14_closure_completion_tb;
  import cpu08_pkg::*;
  localparam int INPUTS=8,OUTPUTS=2,ENTRIES=40;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  result_t incoming[INPUTS],offered[OUTPUTS];
  logic[INPUTS-1:0] input_ready;
  logic[OUTPUTS-1:0] output_accept;
  cpu11_pkg::live_t live[ENTRIES];
  logic flush=0,recover=0,inclusive=0,drain_enable=0;
  logic[63:0] cutoff=0;
  int write_ports=1;
  cpu14_completion_pkg::completion_debug_t counters;
  cpu14_completion_buffer #(.INPUTS(INPUTS),.OUTPUTS(OUTPUTS),.ENTRIES(ENTRIES)) dut(
    .clk_i(clk),.rst_ni(rst_n),.result_i(incoming),.ready_o(input_ready),.live_i(live),
    .flush_i(flush),.recover_i(recover),.recover_inclusive_i(inclusive),.recover_token_i(cutoff),
    .offer_o(offered),.accept_i(output_accept),.debug_o(counters));
  typedef struct packed {bit alive;logic[1:0] status;result_t expected;} record_t;
  record_t records[longint unsigned];
  result_t held[2];bit[1:0] held_valid;
  logic[7:0] accepted_last;
  longint unsigned checks=0,ingress=0,durable=0,discarded=0,backpressure=0,cycles=0;
  longint unsigned total_ingress=0,total_durable=0,total_discarded=0,total_holds=0,total_stalls=0;
  int cases=0,reuse_cases=0,duplicate_cases=0,seed=1;
  bit mutate,mutated;

  function automatic bit alive(input logic[63:0] token);
    return records.exists(token)&&records[token].alive;
  endfunction
  function automatic bit killed(input logic[63:0] token);
    return flush||(recover&&(token>cutoff||(inclusive&&token==cutoff)));
  endfunction
  always_comb begin
    int grants;
    grants=0;
    output_accept='0;
    // The port setting is a per-edge acceptance quota. Retained lane 1 must
    // still receive service when lane 0 is empty in a one-port configuration.
    for(int p=0;p<OUTPUTS;p++)if(drain_enable&&grants<write_ports&&offered[p].valid&&alive(offered[p].token)&&!killed(offered[p].token))begin
      output_accept[p]=1;grants++;
    end
  end
  function automatic result_t payload(input logic[63:0] token);
    result_t r;
    r='0;r.valid=1;r.token=token;r.value=token*64'h9e3779b97f4a7c15^64'hdada12345678;
    r.next_pc=64'h80000000+token*4;r.flags=5'(token);r.mem_addr=64'h1000+token*8;
    r.mem_mask=8'(token);r.mem_wdata=~r.value;r.mem_rdata=r.value^64'h55aa;
    return r;
  endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;if(!condition)$fatal(1,"%s case=%0d cycle=%0d %s",id,cases,cycles,detail);
  endtask
  task automatic tick();
    int residents;
    bit blocked;
    logic[63:0] token;
    result_t observed;
    @(posedge clk);
    accepted_last='0;blocked=0;
    for(int p=0;p<OUTPUTS;p++)begin
      observed=offered[p];
      if(mutate&&!mutated&&observed.valid)begin observed.value^=1;mutated=1;end
      if(observed.valid&&alive(observed.token)&&!killed(observed.token))begin
        require(records[observed.token].status==1&&observed===records[observed.token].expected,
                "CPU14_W3_COMPLETION_VALUE","retained offer differs from independently accepted producer payload");
      end
      if(held_valid[p]&&alive(held[p].token)&&!killed(held[p].token))begin
        require(observed===held[p],"CPU14_W3_COMPLETION_HOLD","held output changed before acceptance or qualified cancellation");total_holds++;
      end
      if(output_accept[p])begin
        token=observed.token;
        require(observed.valid&&alive(token)&&records[token].status==1&&!killed(token),"CPU14_W3_COMPLETION_OWNER","duplicate or killed durable output");
        records[token].status=2;durable++;total_durable++;
      end
      held[p]=offered[p];held_valid[p]=offered[p].valid&&!output_accept[p]&&!killed(offered[p].token);
    end
    foreach(records[token])if(records[token].status==1&&(!records[token].alive||killed(token)))begin
      records[token].status=3;discarded++;total_discarded++;
    end
    // Include earlier lanes of this very edge in the independent duplicate
    // test. A same-edge durable output also blocks duplicate ingress.
    for(int p=0;p<INPUTS;p++)if(incoming[p].valid)begin
      if(input_ready[p])begin
        accepted_last[p]=1;token=incoming[p].token;ingress++;total_ingress++;
        if(alive(token)&&!killed(token)&&records[token].status==0)begin
          require(incoming[p]===records[token].expected,"CPU14_W3_COMPLETION_INPUT","fixture violated its own identity/payload contract");records[token].status=1;
        end else begin discarded++;total_discarded++;end
      end else blocked=1;
    end
    if(blocked)begin backpressure++;total_stalls++;end
    foreach(records[token])if(killed(token))records[token].alive=0;
    cycles++;#1;residents=0;
    foreach(records[token])if(records[token].status==1)residents++;
    require(counters.cycles==cycles&&counters.ingress==ingress&&counters.durable==durable&&
            counters.discarded==discarded&&counters.backpressure==backpressure&&int'(counters.occupancy)==residents,
            "CPU14_W3_COMPLETION_ACCOUNTING","public event ledger does not conserve accepted result ownership");
    for(int e=0;e<ENTRIES;e++)if(live[e].valid)begin
      if(!alive(live[e].token))live[e].valid=0;
      else if(records[live[e].token].status==2)live[e].done=1;
    end
    @(negedge clk);
  endtask
  task automatic reset_case();
    @(negedge clk);rst_n=0;flush=0;recover=0;inclusive=0;cutoff=0;drain_enable=0;held_valid=0;
    for(int p=0;p<INPUTS;p++)incoming[p]='0;
    for(int e=0;e<ENTRIES;e++)live[e]='0;
    repeat(2)@(posedge clk);#1;
    records.delete();ingress=0;durable=0;discarded=0;backpressure=0;cycles=0;
    @(negedge clk);rst_n=1;
  endtask
  task automatic install(input int slot,input logic[63:0] token);
    live[slot]='0;live[slot].valid=1;live[slot].issued=1;live[slot].token=token;
    records[token]='0;records[token].alive=1;records[token].expected=payload(token);
  endtask
  task automatic run_case(input int producer_set,ports,kill_class,delay_class);
    logic[7:0] producers;
    int index[INPUTS],iteration,hold_cycles,first_token,last_token;
    bit remaining;
    logic[63:0] token,old_token,new_token;
    reset_case();write_ports=ports;
    producers=8'(producer_set);
    for(int p=0;p<INPUTS;p++)begin
      index[p]=0;
      for(int n=0;n<5;n++)if(producers[p])install(p*5+n,64'(int'(p*5+n+1)));
    end
    first_token=0;last_token=0;
    for(int p=0;p<INPUTS;p++)if(producers[p])begin if(first_token==0)first_token=p*5+1;last_token=p*5+5;end
    hold_cycles=8+(delay_class==0?1:delay_class==1?8:32);iteration=0;remaining=1;
    while(remaining&&iteration<500)begin
      for(int p=0;p<INPUTS;p++)incoming[p]=(producers[p]&&index[p]<5)?payload(64'(int'(p*5+index[p]+1))):'0;
      if(iteration==hold_cycles)begin
        require(counters.occupancy>0&&backpressure>0,"CPU14_W3_COMPLETION_PRESSURE","kill/release did not intersect retained results and actual producer pressure");
        case(kill_class)
          1:begin recover=1;inclusive=0;cutoff=64'(int'(first_token+(last_token-first_token+1)/2-1));end
          2:begin recover=1;inclusive=1;cutoff=64'(int'(first_token+(last_token-first_token+1)/2-1));end
          3:flush=1;
          default:begin end
        endcase
        drain_enable=1;
      end
      tick();
      for(int p=0;p<INPUTS;p++)if(accepted_last[p])index[p]++;
      recover=0;inclusive=0;flush=0;iteration++;
      remaining=counters.occupancy!=0;
      for(int p=0;p<INPUTS;p++)remaining|=producers[p]&&index[p]<5;
    end
    require(!remaining,"CPU14_W3_COMPLETION_PROGRESS","surviving finite producers failed to drain under fair acceptance");
    for(int p=0;p<INPUTS;p++)incoming[p]='0;
    foreach(records[token])require(records[token].status!=1&&(!records[token].alive||records[token].status==2),
       "CPU14_W3_COMPLETION_FINISH","lost surviving result or retained dead result");
    // Reuse the same external owner slot while injecting a delayed old-token
    // response. The new owner's distinguishable payload must be the only write.
    old_token=64'(first_token);new_token=64'(1000+cases);install(first_token-1,new_token);
    incoming[0]=payload(old_token);tick();incoming[0]=payload(new_token);tick();incoming[0]='0;
    iteration=0;
    while(!offered[0].valid&&!offered[1].valid&&iteration<30)begin drain_enable=0;tick();iteration++;end
    require(offered[0].valid||offered[1].valid,"CPU14_W3_COMPLETION_REUSE","replacement never became a retained output");
    // Repeat the very result accepted on this edge through another producer.
    incoming[7]=payload(new_token);drain_enable=1;tick();incoming[7]='0;tick();
    require(records[new_token].status==2&&counters.occupancy==0,"CPU14_W3_COMPLETION_REUSE","late old response or duplicate replaced the new owner");
    $display("CPU14_CLOSURE_CELL kind=completion producers=%0d ports=%0d kill=%0d delay=%0d checks=%0d",producer_set,ports,kill_class,delay_class,checks);
    reuse_cases++;duplicate_cases++;cases++;
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    mutate=$test$plusargs("MUTATE_COMPLETION_VALUE");
    for(int producer_set=1;producer_set<256;producer_set++)for(int ports=1;ports<=2;ports++)
      for(int kill_class=0;kill_class<4;kill_class++)for(int delay_class=0;delay_class<3;delay_class++)
        run_case(producer_set,ports,kill_class,delay_class);
    require(cases==6120&&reuse_cases==6120&&duplicate_cases==6120&&total_holds>0&&total_stalls>0&&total_durable>0&&total_discarded>0,
            "CPU14_W3_COMPLETION_INVENTORY","declared interaction matrix was not observed");
    require(!mutate,"CPU14_W3_COMPLETION_MUTATION_INERT","requested checker corruption escaped");
    $display("CPU14_CLOSURE_COMPLETION_PASS cases=%0d reuse=%0d duplicate=%0d checks=%0d ingress=%0d durable=%0d discarded=%0d holds=%0d stalls=%0d seed=%0d",
       cases,reuse_cases,duplicate_cases,checks,total_ingress,total_durable,total_discarded,total_holds,total_stalls,seed);
    $finish;
  end
  initial begin #100000000;$fatal(1,"CPU14_W3_COMPLETION_TIMEOUT");end
endmodule
