`timescale 1ns/1ps
// Fixed-latency promises are checked independently from data availability and
// from durable register writes. Deliberate missing/faulty producers must cancel.
module cpu14_qualification_prediction_tb;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu14_scalable_pkg::*;
  import cpu14_qualification_pkg::*;
  localparam int ENTRIES=4,REGS=8,BANKS=4;
  logic clk,rst_n=0,predictive=1;
  initial clk=0;
  always #5 clk=~clk;
  logic[1:0] mode,ports;
  logic[7:0] local_latency,remote_latency;
  scalable_owner_t owners[2][REGS];
  scalable_consumer_t consumers[ENTRIES];
  scalable_write_t writes[2];
  issue_t producers[FU_COUNT];result_t results[FU_COUNT];
  logic[FU_COUNT-1:0] producer_ready;
  prediction_event_t predictions[ENTRIES][3],prediction_cancels[ENTRIES][3];
  prediction_debug_t prediction_debug;
  logic flush=0,recover=0,inclusive=0;
  logic[63:0] cutoff=0;
  logic[2:0] ready[ENTRIES];logic[2:0][63:0] value[ENTRIES];
  logic[63:0] snapshot[2][REGS];
  route_event_t launch[ENTRIES][3],arrival[ENTRIES][3],cancel[ENTRIES][3],mon_arrival[ENTRIES][3];
  fabric_wait_event_t wait_event[ENTRIES][3];fabric_write_event_t write_event[2];fabric_debug_t debug;
  live_t live[ENTRIES];logic[63:0] monitor_checks;logic[15:0] monitor_pending;logic[1:0] replica_reads;
  int unsigned seed=1;
  int cases=0,deliveries=0,explicit_cancels=0,variable_cases=0,reuse_cases=0,pressure_cases=0;
  longint unsigned checks=0,predicted_total=0,fulfilled_total=0,cancelled_total=0;
  bit mutate_lost=0;
  always_comb begin
    for(int e=0;e<ENTRIES;e++)begin
      live[e]='0;live[e].valid=consumers[e].valid;live[e].token=consumers[e].token;
      for(int s=0;s<3;s++)begin
        mon_arrival[e][s]=arrival[e][s];
        if(mutate_lost&&arrival[e][s].valid&&arrival[e][s].kind!=ROUTE_CONSTANT)
          mon_arrival[e][s].valid=0;
      end
    end
  end
  cpu14_predictive_fabric #(.ENTRIES(ENTRIES),.REGS(REGS),.BANKS(BANKS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(predictive),.producer_i(producers),
    .producer_accept_i(producer_ready),.producer_result_i(results),
    .prediction_o(predictions),.prediction_cancel_o(prediction_cancels),.prediction_debug_o(prediction_debug),
    .mode_i(mode),.read_port_limit_i(ports),.remote_port_limit_i(ports),
    .local_latency_i(local_latency),.remote_latency_i(remote_latency),.owner_i(owners),.consumer_i(consumers),.write_i(writes),
    .flush_i(flush),.recover_i(recover),.recover_inclusive_i(inclusive),.recover_token_i(cutoff),
    .source_ready_o(ready),.source_value_o(value),.snapshot_o(snapshot),
    .launch_event_o(launch),.arrival_event_o(arrival),.cancel_event_o(cancel),.wait_event_o(wait_event),.write_event_o(write_event),.debug_o(debug));
  cpu14_qualification_fabric_monitor #(.ENTRIES(ENTRIES),.REGS(REGS),.BANKS(BANKS)) monitor(
    .clk_i(clk),.rst_ni(rst_n),.producer_i(producers),.producer_ready_i(producer_ready),.producer_result_i(results),
    .prediction_i(predictions),.prediction_cancel_i(prediction_cancels),.prediction_debug_i(prediction_debug),
    .mode_i(mode),.read_port_limit_i(ports),.remote_port_limit_i(ports),.local_latency_i(local_latency),.remote_latency_i(remote_latency),
    .flush_i(flush),.recover_i(recover),.recover_inclusive_i(inclusive),.recover_token_i(cutoff),.live_i(live),
    .launch_i(launch),.arrival_i(mon_arrival),.cancel_i(cancel),.wait_i(wait_event),.write_i(write_event),.debug_i(debug),
    .checks_o(monitor_checks),.pending_o(monitor_pending),.replica_reads_o(replica_reads));
  task automatic require(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s %s",id,detail);
  endtask
  task automatic tick();
    @(posedge clk);#2;@(negedge clk);
  endtask
  task automatic initialize(input int mode_value,input int port_value,input int latency_profile,input bit remote_case);
    rst_n=0;mode=2'(mode_value);ports=2'(port_value);
    local_latency=latency_profile==0?8'd1:8'd2;remote_latency=latency_profile==0?8'd2:8'd4;
    flush=0;recover=0;inclusive=0;cutoff=0;producer_ready='1;
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)owners[n][p]='0;
    for(int e=0;e<ENTRIES;e++)consumers[e]='0;
    for(int p=0;p<2;p++)writes[p]='0;
    for(int p=0;p<FU_COUNT;p++)begin producers[p]='0;results[p]='0;end
    repeat(2)tick();rst_n=1;
    owners[0][4].valid=1;owners[0][4].busy=1;owners[0][4].token=10;
    owners[0][4].cluster=mode_value==2&&remote_case;
    for(int e=0;e<ENTRIES;e++)begin
      consumers[e].valid=1;consumers[e].token=64'(20+e);consumers[e].cluster=0;
      consumers[e].source[0].used=1;consumers[e].source[0].physical=4;
      consumers[e].source[0].generation=10;consumers[e].source[0].home=owners[0][4].cluster;
      consumers[e].source[1].used=1;consumers[e].source[1].physical=0;
    end
    tick();
    while(debug.cycles%(ENTRIES*3+1)!=0)tick();
    for(int e=0;e<ENTRIES;e++)require(ready[e]==3'b110,"CPU14_QPRED_PARTIAL","unproduced source became ready");
  endtask
  task automatic scenario(input int mode_value,input int port_value,input int latency_profile,input bit remote_case,input int outcome);
    int promised_count,launched_count,cancel_count;
    logic[63:0] deadline,data;
    initialize(mode_value,port_value,latency_profile,remote_case);
    data=64'hb5ad4eceda1ce2a9^64'(seed)^64'(cases*997);
    producers[0].valid=1;producers[0].token=10;producers[0].uop.kind=OP_ALU;
    #1;promised_count=0;deadline=debug.cycles+1+64'(remote_case?remote_latency:local_latency);
    for(int e=0;e<ENTRIES;e++)if(predictions[e][0].valid)begin
      promised_count++;
      require(predictions[e][0].route.due_cycle==deadline,"CPU14_QPRED_DEADLINE","wrong advance capture prediction");
    end
    require(promised_count==(remote_case?port_value:ENTRIES),"CPU14_QPRED_RESERVATION","prediction failed bounded arbitration");
    if(remote_case)pressure_cases++;
    tick();producers[0]='0;
    if(outcome!=1)begin results[0].valid=1;results[0].token=10;results[0].value=data;end
    if(outcome==2)results[0].fault=1;
    if(outcome==3)begin recover=1;cutoff=9;end
    #1;launched_count=0;cancel_count=0;
    for(int e=0;e<ENTRIES;e++)begin
      if(launch[e][0].valid)begin launched_count++;
        require(launch[e][0].value==data&&launch[e][0].due_cycle==deadline,"CPU14_QPRED_DATA","reserved route lost actual producer data");end
      if(prediction_cancels[e][0].valid)cancel_count++;
      require(!ready[e][0]&&snapshot[0][4]==0,"CPU14_QPRED_EARLY","promise published data or wrote PRF before validation/durability");
    end
    require(outcome==0||outcome==4?launched_count==promised_count&&cancel_count==0:
      launched_count==0&&cancel_count==promised_count,"CPU14_QPRED_RESOLUTION","prediction did not deliver or explicitly cancel");
    tick();results[0]='0;
    if(outcome==3)begin
      for(int e=0;e<ENTRIES;e++)consumers[e].valid=0;
      recover=0;tick();
    end else if(outcome==4)begin
      recover=1;cutoff=9;tick();
      for(int e=0;e<ENTRIES;e++)consumers[e].valid=0;
      recover=0;tick();
    end else begin
      while(debug.cycles<=deadline)begin
        tick();
      end
      if(outcome==0)begin
        // Arbitration rotates: count completed consumers, independently of
        // the physical winning slots for a restricted remote link.
        launched_count=0;
        for(int e=0;e<ENTRIES;e++)if(ready[e][0])begin
          launched_count++;require(value[e][0]==data,"CPU14_QPRED_VALUE","captured result differs from independent stimulus value");
        end
        require(launched_count==promised_count,"CPU14_QPRED_CAPTURE","promised operand failed to become ready");deliveries++;
      end else begin
        for(int e=0;e<ENTRIES;e++)require(!ready[e][0],"CPU14_QPRED_FALSE_WAKE","cancelled prediction woke a consumer");
        explicit_cancels++;
      end
      require(snapshot[0][4]==0&&debug.durable_writes==0,"CPU14_QPRED_EARLY","early route changed durable PRF state");
      // The original producer may complete later; cancelled predictions recover
      // through the ordinary durable path, without a guessed load-hit wakeup.
      writes[0].valid=1;writes[0].physical=4;writes[0].token=10;writes[0].cluster=owners[0][4].cluster;writes[0].value=data;
      tick();writes[0]='0;owners[0][4].busy=0;
      repeat(ENTRIES*3+8)tick();
      for(int e=0;e<ENTRIES;e++)require((&ready[e])&&value[e][0]==data,"CPU14_QPRED_RETRY","losing/cancelled source did not retry correctly");
    end
    predicted_total+=prediction_debug.reserved;fulfilled_total+=prediction_debug.fulfilled;cancelled_total+=prediction_debug.cancelled;
    require(prediction_debug.pending==0,"CPU14_QPRED_LEAK","prediction remained after resolution");
    $display("CPU14_MATRIX id=CPU14-V006 group=prediction cell=mode%0d-port%0d-lat%0d-remote%0d-outcome%0d checks=%0d",mode_value,port_value,latency_profile,int'(remote_case),outcome,checks);
    cases++;
  endtask
  initial begin
    if($value$plusargs("SEED=%d",seed))begin end
    mutate_lost=$test$plusargs("MUTATE_LOST_SOURCE");
    @(negedge clk);
    for(int m=0;m<3;m++)for(int p=1;p<=2;p++)for(int l=0;l<2;l++)
      for(int r=0;r<(m==2?2:1);r++)for(int o=0;o<5;o++)scenario(m,p,l,1'(r),o);
    // Accepted iterative/variable-latency units and unaccepted ALUs must never
    // promise their completion as an unconditional deterministic hit.
    for(int p=0;p<FU_COUNT;p++)begin
      initialize(2,1,0,0);producers[p].valid=1;producers[p].token=10;
      producers[p].uop.kind=p<2?OP_ALU:(p==FU_MDU?OP_MDU:(p==FU_FP?OP_FP:OP_SERIAL));
      producer_ready[p]=p>=2;#1;
      for(int e=0;e<ENTRIES;e++)require(!predictions[e][0].valid,"CPU14_QPRED_VARIABLE","unaccepted or variable producer promised readiness");
      tick();require(prediction_debug.reserved==0,"CPU14_QPRED_VARIABLE","variable producer reservation counter changed");variable_cases++;
    end
    // Replace a cancelled consumer and producer at the same physical index.
    initialize(2,1,0,0);producers[0].valid=1;producers[0].token=10;producers[0].uop.kind=OP_ALU;tick();producers[0]='0;
    for(int e=0;e<ENTRIES;e++)consumers[e].valid=0;
    tick();owners[0][4].token=11;
    consumers[0].valid=1;consumers[0].token=30;consumers[0].source[0].generation=11;
    results[0].valid=1;results[0].token=10;results[0].value='1;
    repeat(5)tick();require(!ready[0][0]&&snapshot[0][4]==0,"CPU14_QPRED_REUSE","old response entered a reused owner");reuse_cases++;
    require(cases==80&&deliveries==16&&variable_cases==FU_COUNT&&reuse_cases==1,
      "CPU14_QPRED_COVERAGE","missing declared interaction cases");
    $display("CPU14_QPRED_PASS seed=%0d cases=%0d checks=%0d monitor_checks=%0d predicted=%0d fulfilled=%0d cancelled=%0d variable=%0d reuse=%0d pressure=%0d",seed,cases,checks,monitor_checks,predicted_total,fulfilled_total,cancelled_total,variable_cases,reuse_cases,pressure_cases);
    $finish;
  end
  initial begin #2000000;$fatal(1,"CPU14_QPRED_TIMEOUT");end
endmodule
