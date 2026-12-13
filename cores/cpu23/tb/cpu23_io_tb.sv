`timescale 1ns/1ps
module cpu23_io_tb;
  import cpu23_pkg::*;
  bit clk,rst_n,quiesce,cfg_write,valid,take,hold_bus,failed;
  logic idle,cfg_ready,irq,ready,done,mem_valid,ack;
  logic [11:0] offset;
  logic [63:0] wdata,rdata,address,value,data;
  logic [7:0] mask;
  logic [31:0] commands,fences,cache_hits,io_hits,walk_reads;
  dma_t dma;
  completion_t response;
  bit [63:0] mem[0:16383];
  int cycle,seed,issued,retired,stores,reads,disallowed,delay_cycles,latency,burst,first;
  bit [31:0] lfsr;
  bit reused,fixed_latency;
  int revoked,single_cycles,batched_cycles,old_latency[2];
  dma_t owner;
  cpu23_iommu dut(.*);
  always #5 clk=!clk;
  assign data=mem[address[16:3]];
  assign ack=mem_valid && !hold_bus && (fixed_latency || lfsr[2] || cycle%7==0);
  always @(posedge clk) if(rst_n) begin
    cycle++;
    if(cycle>200000) $fatal(1,"no forward progress");
    lfsr<={lfsr[30:0],lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
    if(valid && ready) begin
      if(issued!=retired) $fatal(1,"unexpected admission");
      owner=dma;issued++;first=cycle;
    end
    if(done && take) begin
      if(issued!=retired+1 || response.owner!=owner) $fatal(1,"identity");
      retired++;latency+=cycle-first;
      if(response.cause!=0) disallowed++;
    end
    if(ack && !failed) begin
      if(address[63:17]!=0 || |address[2:0]) $fatal(1,"address %h",address);
      if(address=='ha000 && reused) $fatal(1,"stale access after reuse");
      if(address=='ha000 && |mask) begin
        if(reused) $fatal(1,"stale DMA after fence");
        stores++;
      end
      if(mask==0) reads++;
      for(int i=0;i<8;i++) if(mask[i]) mem[address[16:3]][i*8+:8]<=value[i*8+:8];
    end
  end
  task automatic tick();@(negedge clk);endtask
  task automatic wr(int a,bit [63:0] x);
    offset=12'(a);wdata=x;cfg_write=1;#1;
    while(!cfg_ready) tick();
    tick();cfg_write=0;#1;
  endtask
  task automatic expect_reg(int a,bit [63:0] x);
    offset=12'(a);#1;
    if(rdata!==x) $fatal(1,"RAL offset=%0d expected=%h got=%h",a,x,rdata);
  endtask
  task automatic wait_head(int target);
    offset=32;#1;while(rdata!=64'(target)) tick();
  endtask
  task automatic submit();
    dma.tag++;valid=1;#1;while(!ready) tick();tick();valid=0;
  endtask
  task automatic collect(int code);
    while(!done) tick();
    repeat(3) tick();
    if(int'(response.cause)!=code) $fatal(1,"DMA tag=%d expected=%d got=%d",dma.tag,code,response.cause);
    take=1;tick();take=0;
  endtask
  task automatic send(int code);submit();collect(code);endtask
  task automatic command(int slot,bit [63:0] a,b);
    mem[1024+slot*2]=a;mem[1025+slot*2]=b;
  endtask
  task automatic setup_queues();
    wr(16,'h402);wr(24,'h802);wr(40,'hc02);wr(72,3);wr(76,3);
    expect_reg(72,'h10003);expect_reg(76,'h10003);
  endtask
  // Carry a second, unaccepted request across each invalidation. The old
  // owner is stalled either at its transfer or with a held response.
  task automatic revoke(bit writing_old,hot,at_response);
    int before_hits,begin_at,old_stores;
    rst_n=0;tick();rst_n=1;tick();
    reused=0;mem[4608+4]='h28df;mem[7168]=0;mem[5120]='h55;
    setup_queues();dma='0;dma.did=1;dma.write=writing_old;dma.data='h55;
    if(hot) send(0);
    old_stores=stores;before_hits=io_hits;begin_at=cycle;
    dma.data='h77;submit();
    while(!(mem_valid && address=='ha000)) tick();
    if(io_hits!=before_hits+int'(hot)) $fatal(1,"cache path");
    old_latency[hot]+=cycle-begin_at;
    if(at_response) begin while(!done) tick();end
    else hold_bus=1;
    mem[4608+4]=0;
    command(0,'h81,0);command(1,64'hfeedbabe00003402,'h3800);
    wr(36,2);dma.tag++;dma.data='h99;valid=1;
    repeat(9) begin
      tick();if(ready || (!at_response && (fences!=0 || mem[7168]!=0))) $fatal(1,"revoke order");
    end
    hold_bus=0;wait_head(2);
    if(!done || response.cause!=0 || (!writing_old && response.data!='h55) ||
       fences!=1 || mem[7168]!=64'hfeedbabe || stores!=old_stores+int'(writing_old) ||
       mem[5120]!=(writing_old ? 'h77 : 'h55)) $fatal(1,"retired owner");
    mem[5120]='hbeef;reused=1;collect(0);
    while(!ready) tick();tick();valid=0;collect(writing_old ? 23 : 21);
    if(mem[5120]!='hbeef || issued!=retired) $fatal(1,"new owner");
    revoked++;
  endtask
  // Compare identical invalidation work with one or three IOFENCEs and
  // fixed one-cycle memory service (same ring and no DMA producer).
  task automatic batching(bit one_batch);
    int start,tail;
    rst_n=0;tick();rst_n=1;tick();setup_queues();tail=0;
    start=cycle;
    for(int i=0;i<3;i++) begin
      command(tail++,1,0);
      if(!one_batch || i==2) begin
        command(tail++,'h3002,0);wr(36,64'(tail));wait_head(tail);
      end
    end
    if(commands!=tail || fences!=(one_batch ? 1 : 3)) $fatal(1,"batch compare");
    if(one_batch) batched_cycles=cycle-start;else single_cycles=cycle-start;
  endtask
  `include "tb/io_races.svh"
  initial begin
    int old_count,old_writes,start;
    if(!$value$plusargs("SEED=%d",seed)) seed=23;
    lfsr=seed;dma='0;repeat(3) tick();rst_n=1;tick();
    expect_reg(0,64'h6010020210);expect_reg(8,2);expect_reg(56,0);
    send(256);setup_queues();
    // DC1: two stages. G translates both the S table and the final GPA.
    dma.did=1;dma.iova=0;dma.write=1;dma.data='h2311;
    mem[516]=1;mem[517]=64'h8000100000000004;mem[518]='h12000;mem[519]=64'h800000000000000b;
    mem[2048]='h2001;mem[4096]='h2401;
    mem[4608+11]='h2c53;mem[4608+12]='h3053;mem[4608+13]='h3453;
    mem[5632]='h3001;mem[6144]='h3401;mem[6656]='h10df;
    mem[4608+4]='h28df;
    send(0);send(0);
    if(stores!=2 || cache_hits==0 || io_hits==0 || mem[5120]!='h2311) $fatal(1,"warm DMA");
    dma.write=0;send(0);if(response.data!='h2311) $fatal(1,"read data");
    dma.write=1;dma.data='h2312;submit();
    while(!(mem_valid && address=='ha000)) tick();
    // Revoke with an already-issued write stalled at the coherent interface.
    hold_bus=1;mem[4608+4]=0;
    command(0,'h81,0);command(1,64'hfeedbabe00003402,'h3800);
    old_writes=stores;start=cycle;wr(36,2);valid=1;
    repeat(13) begin tick();if(ready || fences!=0 || commands!=0) $fatal(1,"early invalidation");end
    hold_bus=0;
    while(!done) tick();
    if(stores!=old_writes+1 || mem[5120]!='h2312) $fatal(1,"old owner");
    wait_head(2);delay_cycles=cycle-start;
    if(mem[7168]!=64'hfeedbabe || fences!=1) $fatal(1,"completion ordering");
    mem[5120]='hbeef;reused=1;
    collect(0);while(!ready) tick();tick();valid=0;collect(23);
    if(mem[5120]!='hbeef || !irq || mem[1536]!={24'd1,6'd3,22'd0,12'd23} ||
       mem[1538]!=0 || mem[1539]!='h4000) $fatal(1,"fault record");
    expect_reg(52,1);wr(48,1);wr(84,2);expect_reg(84,0);
    // Two processes, same device and IOVA. Only PID 1 maps writable memory.
    mem[520]='h21;mem[523]=64'h100000000000000f;
    mem[7682]='h1001;mem[7683]=64'h8000000000000010;
    mem[7684]='h2001;mem[7685]=64'h8000000000000013;
    mem[8192]='h4401;mem[8704]='h4801;mem[9216]='h58df;
    mem[9728]='h5001;mem[10240]='h5401;mem[10752]='h5cd3;
    dma.did=2;dma.pv=1;dma.pid=1;dma.data=64'h1122;send(0);
    if(mem[11264]!=dma.data) $fatal(1,"PID1 data");
    dma.pid=2;send(15);dma.write=0;mem[11776]='hface;send(0);
    if(response.data!='hface) $fatal(1,"PID2 alias");
    dma.pid=3;send(266);mem[7690]='h9;dma.pid=5;send(267);
    dma.did=3;send(258);mem[524]=3;send(259);
    dma.did=1;send(260);dma.did=128;send(260);
    expect_reg(52,0);send(260);expect_reg(76,'h10203);
    wr(48,0);wr(76,'h203);expect_reg(76,'h10003);wr(84,2);
    // A malformed opcode stops the CQ on its offending slot. Repair and retry.
    command(2,63,0);wr(36,3);offset=72;#1;while(!rdata[10]) tick();
    expect_reg(32,2);expect_reg(72,'h10403);
    command(2,3,0);wr(72,'h403);wait_head(3);wr(84,1);
    // Fill seven usable slots and wrap with a pending DMA offer.
    old_count=commands;
    for(int k=0;k<7;k++) command((3+k)%8,k==6 ? 'h3802 : k%2==0 ? 3 : 1,0);
    start=cycle;wr(36,2);valid=1;while(!ready) tick();
    if(commands!=old_count+7 || fences!=2) $fatal(1,"batch drain");
    burst=cycle-start;tick();valid=0;collect(260);expect_reg(72,'h10803);
    wr(72,'h803);wr(84,3);expect_reg(72,'h10003);expect_reg(84,0);
    // CQ memory fault must not consume a partially fetched command.
    command(2,3,0);failed=1;wr(36,3);offset=72;#1;while(!rdata[8]) tick();
    failed=0;expect_reg(32,2);wr(72,'h103);wait_head(3);wr(84,1);
    dma.did=2;dma.pid=1;dma.pv=1;submit();quiesce=1;collect(0);tick();
    if(!idle || ready) $fatal(1,"drain");
    quiesce=0;tick();
    // Cold reset abandons a stalled read. The target has no accepted beat.
    submit();hold_bus=1;while(!mem_valid) tick();
    rst_n=0;tick();hold_bus=0;rst_n=1;tick();
    if(!ready || done || mem_valid || issued!=retired+1) $fatal(1,"cold reset");
    retired++;expect_reg(16,0);expect_reg(52,0);send(256);
    setup_queues();dma.pid=1;dma.did=2;send(0);
    if(response.data!='h1122 || issued!=retired || mem[5120]!='hbeef) $fatal(1,"restart");
    for(int i=0;i<8;i++) revoke(i[0],i[1],i[2]);
    for(int i=0;i<32;i++) ring_race(i/8,i[2],i[1],i[0]);
    for(int i=0;i<16;i++) descriptor_race(i[3],i[2],i[1],i[0]);
    for(int i=0;i<4;i++) reset_race(i);
    $display("RACES_PASS rings=%0d aliases=%0d resets=%0d",ring_cases,alias_cases,reset_cases);
    fixed_latency=1;batching(0);batching(1);
    $display("REVOCATION_PASS cases=%0d cold_cycles=%0d hot_cycles=%0d single=%0d batch=%0d",revoked,old_latency[0],old_latency[1],single_cycles,batched_cycles);
    $display("IO_PASS seed=%d issued=%0d retired_or_cancelled=%0d denied=%0d old_writes=%0d reads=%0d revoke_cycles=%0d batch_cycles=%0d dma_cycles=%0d",seed,issued,retired,disallowed,stores,reads,delay_cycles,burst,latency);
    $finish;
  end
endmodule
