`timescale 1ns/1ps
module cpu24_matrix_tb #(parameter int TILE=2);
  import cpu24_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  bit submit,program_map,pause_req,cancel,flush,enable_irq,consume;
  command_t cmd;
  mapping_t mapping;
  completion_t result;
  logic ready,map_ready,paused,busy,reset_done,irq,complete,valid,wr;
  logic [15:0] gen;
  logic [31:0] addr,data,reads,writes,macs;
  logic accept,response,error;
  logic [63:0] rdata;
  cpu24_matrix #(.TILE(TILE)) dut(.clk,.rst_n,.submit_i(submit),.command_i(cmd),.ready_o(ready),
    .map_valid_i(program_map),.map_i(mapping),.map_ready_o(map_ready),.generation_o(gen),
    .pause_i(pause_req),.abort_i(cancel),.reset_i(flush),.irq_enable_i(enable_irq),
    .consume_i(consume),.paused_o(paused),.busy_o(busy),.reset_done_o(reset_done),
    .irq_o(irq),.complete_o(complete),.completion_o(result),.valid_o(valid),.write_o(wr),
    .addr_o(addr),.data_o(data),.ready_i(accept),.response_i(response),.error_i(error),
    .rdata_i(rdata),.reads_o(reads),.writes_o(writes),.macs_o(macs));

  byte signed mem[65536];
  int cycles,delay_left,stores,issued,err_beat,terminals,submitted,checks;
  int seed_value,delay_max,stalls;
  int rejected,revocations,page_faults,queue_trials;
  int epoch[4];
  int addr_q,word_q;
  bit we_q;
  int store_addr[256],store_data[256];
  bit [31:0] random_q;
  assign accept=delay_left==0 && random_q[2:0]!=0;
  assign response=delay_left==1;
  assign error=response && err_beat!=0 && issued==err_beat;
  always_comb for(int j=0;j<8;j++) rdata[8*j+:8]=mem[(addr_q&65528)+j];
  always @(posedge clk) if(rst_n) begin
    cycles++;
    if(cycles>10000000) $fatal(1,"TIMEOUT");
    random_q<={random_q[30:0],random_q[31]^random_q[21]^random_q[1]^random_q[0]};
    if(complete && (delay_left!=0 || valid)) $fatal(1,"VISIBILITY");
    if(delay_left!=0) begin
      if(map_ready || valid) $fatal(1,"LEASE");
      if(response && we_q && !error) begin
        if(stores>=256) $fatal(1,"OVERSTORE");
        store_addr[stores]=addr_q;store_data[stores]=word_q;stores++;
        for(int i=0;i<4;i++) mem[addr_q+i]=word_q[8*i+:8];
      end
      delay_left<=delay_left-1;
    end
    if(valid && !accept) stalls++;
    if(valid && accept) begin
      if(addr[31:16]!=16'h8000 || (wr && addr[1:0]!=0)) $fatal(1,"ADDRESS");
      addr_q<=int'(addr[15:0]);word_q<=data;we_q<=wr;issued++;
      delay_left<=1+int'(random_q[15:8])%delay_max;
    end
  end
  task automatic tick;
    @(negedge clk);
  endtask
  task automatic configure(int id,bit [3:0] read_pages,bit [3:0] write_pages);
    mapping='{2'(id),18'b0,10'(id),read_pages,write_pages};
    program_map=1;
    do tick(); while(!map_ready);
    // Recheck at the active edge. map_ready stays high when the port is free.
    if(int'(gen)==epoch[id]) tick();
    program_map=0;epoch[id]++;
    if(int'(gen)!=epoch[id]) $fatal(1,"MAP_GENERATION got=%0d expected=%0d",gen,epoch[id]);
  endtask
  function automatic command_t build(int id,int m,int n,int k,int pad);
    return '{2'(id),16'(epoch[id]),16'(submitted+1),32'd128,32'd4093,32'd8192,
      8'(m),8'(n),8'(k),16'(k+pad),16'(n+pad),16'(4*(n+pad)),2'd0};
  endfunction
  task automatic send(input command_t d);
    cmd=d;
    while(!ready) tick();
    submit=1;tick();submit=0;submitted++;
  endtask
  // Independent row-by-column dot products. Enumerate the externally
  // observable tile-major prefix, including partially written faulting tiles.
  task automatic verify(input command_t d,input int visible);
    int base,number,acc,pa;
    number=0;base=16384*int'(d.ctx);
    if(stores!=visible) $fatal(1,"VISIBLE_COUNT stores=%0d expected=%0d",stores,visible);
    if(visible>0) begin
      for(int r=0;r<int'(d.m);r+=TILE) for(int c=0;c<int'(d.n);c+=TILE)
      for(int i=r;i<r+TILE && i<int'(d.m);i++)
      for(int j=c;j<c+TILE && j<int'(d.n);j++) begin
        if(number<visible) begin
          acc=0;
          for(int x=0;x<int'(d.k);x++)
            acc+=int'(mem[base+d.a+i*int'(d.lda)+x])*int'(mem[base+d.b+x*int'(d.ldb)+j]);
          pa=base+d.c+i*int'(d.ldc)+j*4;
          if(store_addr[number]!=pa || store_data[number]!=acc)
            $fatal(1,"NUMERIC i=%0d j=%0d addr=%h/%h data=%0d/%0d",i,j,store_addr[number],pa,store_data[number],acc);
          checks++;
        end
        number++;
      end
    end
    stores=0;
  endtask
  task automatic collect(input command_t d,input status_t status,input int visible);
    completion_t held;
    while(!complete) tick();
    if(valid || delay_left!=0) $fatal(1,"VISIBILITY");
    held=result;
    if(held.ctx!=d.ctx || held.tag!=d.tag || held.generation!=d.generation ||
       held.status!=status || int'(held.visible)!=visible || irq)
      $fatal(1,"TERMINAL tag=%d result=%h expected=%s count=%d",d.tag,held,status.name(),visible);
    verify(d,visible);
    if(status==BAD_DESCRIPTOR) rejected++;
    repeat(3) begin tick();if(!complete || irq || result!==held) $fatal(1,"POLL");end
    enable_irq=1;tick();
    if(!irq || result!==held) $fatal(1,"IRQ");
    consume=1;tick();consume=0;enable_irq=0;terminals++;
    if(complete) $fatal(1,"DUPLICATE");
  endtask
  task automatic good(int id,int m,int n,int k,int pad,int pattern);
    command_t d;
    int start_cycle,rr,ww,aa,pack_bytes;
    d=build(id,m,n,k,pad);start_cycle=cycles;rr=reads;ww=writes;aa=macs;
    pack_bytes=m*k+k*n;
    for(int i=0;i<4608;i++) begin
      case(pattern)
        0: mem[id*16384+i]=-128;
        1: mem[id*16384+i]=i<4093 ? 127 : -128;
        2: mem[id*16384+i]=0;
        default: mem[id*16384+i]=byte'($urandom);
      endcase
    end
    send(d);collect(d,OK,m*n);
    if(macs-aa!=m*n*k || writes-ww!=m*n ||
       reads-rr!=k*(m*((n+TILE-1)/TILE)+n*((m+TILE-1)/TILE))) $fatal(1,"ACCOUNTING");
    $display("MEASURE tile=%0d m=%0d n=%0d k=%0d pad=%0d pattern=%0d cycles=%0d bytes=%0d pack=%0d macs=%0d",
      TILE,m,n,k,pad,pattern,cycles-start_cycle,reads-rr+4*(writes-ww),pack_bytes,macs-aa);
  endtask
  initial begin
    command_t d,d2,d3;
    int prev,cc;
    if(!$value$plusargs("SEED=%d",seed_value)) seed_value=24;
    if(!$value$plusargs("DELAY=%d",delay_max)) delay_max=9;
    random_q=seed_value;cc=$urandom(seed_value);
    repeat(4) tick();rst_n=1;tick();
    for(int id=0;id<4;id++) configure(id,3,12);
    for(int kind=0;kind<4;kind++) begin
      good(kind,1,1,1,0,kind);
      good(kind,3,5,7,2,kind);
      good(kind,16,16,16,3,kind);
    end
    for(int i=1;i<=16;i++) good(i%4,i,17-i,i,i%4,3);
    for(int i=0;i<24;i++) good(i%4,$urandom_range(16,1),$urandom_range(16,1),
      $urandom_range(16,1),$urandom_range(4),3);
    for(int i=0;i<15;i++) begin
      d=build(0,3,3,3,1);
      case(i)
        0:d.m=0;1:d.n=0;2:d.k=0;3:d.m=17;4:d.n=17;5:d.k=17;
        6:d.a=32'hfffffffc;7:d.b=32'hfffffffc;8:d.c=32'hfffffffc;
        9:d.c=129;10:d.lda=2;11:d.ldb=2;12:d.ldc=9;
        13:d.c=d.a;14:d.c=4096;
      endcase
      prev=issued;send(d);collect(d,BAD_DESCRIPTOR,0);
      if(prev!=issued) $fatal(1,"INVALID_DMA");
    end
    d=build(0,2,2,2,0);d.format_id=1;send(d);collect(d,BAD_DESCRIPTOR,0);
    d=build(0,3,3,3,1);d.b=d.a;send(d);collect(d,OK,9);
    // First row fits. The next row is on a denied page.
    configure(1,3,4);
    d=build(1,2,2,2,0);d.c=12280;send(d);
    while(!complete) tick();
    if(result.fault_va!=12288) $fatal(1,"FAULT_VA");
    collect(d,PROTECTION,2);page_faults++;
    configure(1,1,12);d=build(1,3,5,3,0);send(d);collect(d,PROTECTION,0);page_faults++;
    configure(1,3,12);
    // Concurrent privileged remap while a read or write is presented.
    for(int id=0;id<4;id++) for(int write_phase=0;write_phase<2;write_phase++) begin
      d=build(id,3,3,3,1);send(d);
      while(!(valid && wr==1'(write_phase))) tick();
      configure(id,0,0);
      collect(d,PROTECTION,write_phase);
      prev=issued;configure(id,3,12);
      d.tag=16'(submitted+1);send(d);collect(d,PROTECTION,0);
      if(issued!=prev) $fatal(1,"STALE");
      revocations++;
    end
    // Inject a bus fault on every read and write of a whole command.
    d=build(0,3,3,2,0);prev=issued;send(d);collect(d,OK,9);cc=issued-prev;
    for(int i=1;i<=cc;i++) begin
      d=build(0,3,3,2,0);err_beat=issued+i;send(d);
      while(!complete) tick();
      if(issued!=err_beat || result.fault_va!=addr_q) $fatal(1,"BUS_PROGRESS");
      collect(d,BUS_ERROR,stores);err_beat=0;
    end
    // Stop at every reachable cycle of a deterministic odd command,
    // including request, wait, accumulation, tile advance and last write.
    delay_max=1;
    for(int action=0;action<3;action++) begin
      int duration;
      random_q=32'habcd;d=build(2,3,3,2,1);send(d);prev=cycles;
      while(dut.state!=dut.SCRUB) tick();
      duration=cycles-prev;collect(d,OK,9);
      for(int at=0;at<duration;at++) begin
        random_q=32'habcd;d=build(2,3,3,2,1);send(d);
        repeat(at) tick();
        if(action==0) begin
          pause_req=1;
          while(!paused && !complete) tick();
          prev=issued;repeat(3) tick();
          if(issued!=prev || !paused) $fatal(1,"PAUSE");
          pause_req=0;collect(d,OK,9);
        end else begin
          cancel=action==1;flush=action==2;tick();cancel=0;flush=0;
          while(!complete) tick();
          collect(d,action==1?ABORTED:RESET,stores);
          if(action==2) begin tick();if(!reset_done) $fatal(1,"RESET_DONE");end
        end
      end
      $display("BOUNDARY action=%0d cycles=%0d",action,duration);
    end
    for(int reset_queue=0;reset_queue<2;reset_queue++) begin
      d=build(1,3,3,1,1);send(d);pause_req=1;
      d2=build(2,2,2,1,0);send(d2);
      d3=build(3,1,1,1,0);send(d3);
      if(ready || !paused) $fatal(1,"QUEUE");
      if(reset_queue!=0) begin
        flush=1;tick();flush=0;pause_req=0;
        collect(d,RESET,0);collect(d2,RESET,0);collect(d3,RESET,0);
        tick();if(!reset_done) $fatal(1,"DRAIN_RESET");
      end else begin
        pause_req=0;collect(d,OK,9);collect(d2,OK,4);collect(d3,OK,1);
      end
      queue_trials++;
    end
    if(busy || submitted!=terminals || stalls==0) $fatal(1,"CONSERVATION");
    $display("MATRIX_PASS tile=%0d commands=%0d checks=%0d beats=%0d stalls=%0d fault_points=%0d seed=%0d invalid=%0d revoke=%0d page_faults=%0d fifo=%0d",
      TILE,terminals,checks,issued,stalls,cc,seed_value,rejected,revocations,page_faults,queue_trials);
    $finish;
  end
endmodule
