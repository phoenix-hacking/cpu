`timescale 1ns/1ps
module cpu23_device_tb;
  bit clk,rst_n,cfg_write,dma_valid,dma_take,rebind,wr,msi,claim;
  always #5 clk=!clk;
  int cycle,interrupts,io_writes,io_reads,launch,observed;
  logic [15:0] irq;
  logic [31:0] epoch,topei,commands,fences,cache_hits,io_hits,walk_reads;
  bit [11:0] offset;
  bit [63:0] wdata,value;
  bit [7:0] sel;
  logic [63:0] rdata;
  bit [31:0] version;
  logic rejected,cfg_ready,dma_ready,dma_done,fault,idle,io_irq;
  cpu23_pkg::dma_t dma;
  cpu23_pkg::completion_t response;
  bit [63:0] rom[0:1023];
  logic [63:0] bus[4];
  logic [20:0] index[4];
  logic [23:0] external_irq[4];
  logic [1:0] guest_file[4];
  logic [1:0][63:0] scratch[4];
  cpu05_pkg::retire_t [7:0] trace[4];
  cpu22_pkg::event_t ev[4];
  logic [7:0] halted;
  `include "tb/dram.svh"
  for(genvar i=0;i<4;i++) begin: ports
    assign bus[i]=rom[index[i][9:0]];assign external_irq[i]=0;assign guest_file[i]=1;
  end
  cpu23_system #(.T(4)) dut(.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),.irq_i(external_irq),
    .index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),.trace_o(trace),
    .scratch_o(scratch),.manage_i(0),.restart_i(0),.remove_i(0),.readonly_i(0),.page_i(0),.dest_i(0),
    .event_o(ev),.idle_o(idle),.fault_o(fault),.cfg_write,.offset,.wdata,.rdata,.cfg_ready,.io_irq,
    .dma_valid,.dma_ready,.dma,.dma_done,.dma_take,.response,.commands,.fences,.cache_hits,.io_hits,.walk_reads,
    .pins(0),.aw(0),.addr(0),.av(0),.file_id(1),.sel,.wr,.claim,.value,
    .topei,.rebind,.owner(24'h23),.epoch,.msi,.dest(1),.did(24'h23),.version,.identity(5),
    .rejected,.irq,.guest_file);
  task automatic tick();@(negedge clk);endtask
  task automatic io_reg(int a,logic [63:0] d);
    cfg_write=1;offset=12'(a);wdata=d;#1;while(!cfg_ready) tick();tick();cfg_write=0;
  endtask
  task automatic transfer(bit write_en,logic [63:0] data, int expected_cause);
    dma.tag++;dma.write=write_en;dma.data=data;dma_valid=1;
    #1;while(!dma_ready) tick();tick();dma_valid=0;
    while(!dma_done) tick();
    if(response.owner!=dma || int'(response.cause)!=expected_cause) $fatal(1,"device outcome %d",response.cause);
    if(expected_cause==0 && response.pa!=64'h80c00000) $fatal(1,"device address");
    if(!write_en && response.data!=data) $fatal(1,"dirty data %h",response.data);
    dma_take=1;tick();dma_take=0;
  endtask
  always @(negedge clk) if(rst_n) begin
    cycle++;
    if(cycle>50000 || fault || scratch[0][0]=='h666 || io_irq)
      $fatal(1,"device timeout/failure scratch=%h IRQ=%d halted=%h",scratch[0][0],interrupts,halted);
  end
  always @(posedge clk) if(rst_n) begin
    for(int d=0;d<4;d++) begin
      if(ev[d].valid && ev[d].pkt.req.owner.epoch==32'hffff0023) begin
        if(ev[d].write) io_writes++;else io_reads++;
      end
      for(int l=0;l<8;l++) if(trace[d][l].valid && trace[d][l].trap) begin
        if(d!=0 || l!=0 || !trace[d][l].interrupt_taken || trace[d][l].cause[5:0]!=10)
          $fatal(1,"trap %h at %h",trace[d][l].cause,trace[d][l].pc);
        interrupts++;observed=cycle;
      end
    end
  end
  task automatic reset_with_work();
    // Deliveries disabled. Keep EIP live and a command queued behind the
    // in-flight DMA. Reset the fabric and all external response owners
    // together, preserving the contents of RAM.
    dma='0;dma.did='h23;dma.tag=16'hbad;dma.write=1;dma.data='hdead;
    io_reg(16,'h20002002);io_reg(24,'h20004802);io_reg(72,1);
    rebind=1;tick();rebind=0;version=epoch;
    wr=1;sel='hc0;value='h20;tick();wr=0;
    msi=1;tick();msi=0;
    dma_valid=1;#1;while(!dma_ready) tick();tick();dma_valid=0;
    io_reg(36,2);
    while(!(dut.bridge.io_inflight && dut.bridge.address==64'h8000c000)) tick();
    if(topei!='h50005 || irq!=0 || commands!=0 || dma_done || io_writes!=0)
      $fatal(1,"reset not concurrent");
    rst_n=0;repeat(3) tick();
    for(int d=0;d<4;d++) for(int c=0;c<2;c++) hist[d][c]=new();
    cycle=0;io_reads=0;io_writes=0;
    offset=36;msi=1;#1;
    if(!rejected || topei!=0 || rdata!=0 || dma_done || epoch!=0 ||
       ram[0]['h2400]!='h81 || ram[0]['h2402]!=64'h1234567800003402)
      $fatal(1,"reset leakage");
    tick();msi=0;rst_n=1;
    $display("RESET_PASS inflight=1 pending=1 retained=1");
  endtask
  initial begin
    $readmemh("kernel/device.hex",rom);
    ram[0]['h802]=64'h200000df; // HS G-stage identity mapping
    // DDT at 80008000, Sv39x4 root at 8000c000. Lower-level
    // entries select a single 4 KiB DMA page on memory domain 3.
    ram[0]['h1000+35*4]=1;ram[0]['h1001+35*4]=64'h800020000008000c;
    ram[0]['h1800]='h20004001;
    ram[0]['h2000]='h20004401;
    ram[0]['h2200]='h203000df;
    // CQ at 80012000. Completion is a coherent 32-bit write.
    ram[0]['h2400]='h81;ram[0]['h2402]=64'h1234567800003402;
    ram[0]['h2403]=64'h20004c00;
    repeat(5) tick();rst_n=1;
    if($test$plusargs("RESET")) reset_with_work();
    dma='0;dma.did='h23;
    io_reg(16,'h20002002);io_reg(24,'h20004802);io_reg(72,1);
    rebind=1;tick();rebind=0;version=epoch;
    wr=1;sel='hc0;value='h20;tick();sel='h70;value=1;tick();wr=0;
    while(scratch[0][0]!='h23) tick();
    transfer(0,'h123,0);transfer(1,'h456,0);
    transfer(0,'h456,0);
    io_reg(36,2);while(fences!=1) tick();
    if(io_writes!=2 || commands!=2 || walk_reads<6 || io_hits==0) $fatal(1,"DMA count");
    version=epoch-1;msi=1;#1;if(!rejected) $fatal(1,"stale MSI");
    tick();version=epoch;#1;if(rejected || irq!=0) $fatal(1,"route");
    launch=cycle;tick();msi=0;
    if(topei!='h50005 || irq!=2) $fatal(1,"file");
    while(interrupts==0) tick();
    claim=1;tick();claim=0;
    while(scratch[0][0]!='h321 || !(&halted) || !idle) tick();
    if(interrupts!=1 || irq!=0 || topei!=0) $fatal(1,"claim");
    $display("DEVICE_PASS cycles=%0d IO_reads=%0d IO_writes=%0d PTE=%0d interrupt_latency=%0d",cycle,io_reads,io_writes,walk_reads,observed-launch);
    $finish;
  end
endmodule
