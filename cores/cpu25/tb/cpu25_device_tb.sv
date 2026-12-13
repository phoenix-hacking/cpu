`timescale 1ns/1ps
module cpu25_device_tb;
  bit clk,io_clk,rst_n;
  always #5 clk=~clk;
  always #4 io_clk=~io_clk;
  `include "tb/dram.svh"
  cpu25_pkg::control_t ctl[6],irq_control;
  cpu25_pkg::health_t health[6],irq_health;
  cpu25_pkg::tiers_t tiers;
  cpu17_pkg::request_t requests[4],host;
  cpu17_pkg::response_t responses[4];
  cpu22_pkg::event_t ev[4];
  cpu22_pkg::counters_t pmu[4];
  logic [3:0] ready,rv,shoot,snoop;
  logic [15:0] gen;
  logic [31:0] moves,csr;
  logic [63:0] addr;
  bit host_valid,dma_valid,write,bind_page,manage,consume,irq_ready;
  bit [7:0] context_id,index;
  bit [11:0] page;
  bit [1:0] dest;
  bit [31:0] iova;
  logic submit,accept,dma_ready,done,denied,irq,stop,mgmt_ready,finished,rejected,idle,fault;
  logic mapped,device_fault,ack;
  bit write_enabled;
  logic [63:0] result;
  logic [39:0] irq_data;
  int ticks,interrupts,transactions,failed_writes;
  assign requests[0]=host;
  assign requests[1]='0;
  assign requests[2]='0;
  cpu25_device io(.clk,.rst_n,.stop_i(stop),.shoot_i(shoot[3]),.generation_i(gen),
    .shoot_ack_o(ack),.bind_i(bind_page),.device_i(8'h2a),.iova_page_i(20'h12345),.page_i(page),
    .writable_i(write_enabled),.valid_i(dma_valid),.ready_o(dma_ready),.requester_i(context_id),
    .iova_i(iova),.write_i(write),.data_i(64'hdeadcafe),.valid_o(done),.ready_i(consume),
    .data_o(result),.denied_o(denied),.send_o(submit),.take_i(ready[3]),.request_o(requests[3]),
    .reply_i(rv[3]),.accept_o(accept),.response_i(responses[3]),.irq_control_i(irq_control),
    .irq_health_o(irq_health),.irq_o(irq),.irq_ready_i(irq_ready),.irq_data_o(irq_data),
    .mapping_o(mapped),.fault_o(device_fault));
  cpu25_numa #(.T(4)) dut(.clk,.rst_n,.io_clk,.ctl_i(ctl),.health_o(health),.tiers_o(tiers),
    .valid_i({submit,2'b0,host_valid}),.ready_o(ready),.request_i(requests),.valid_o(rv),
    .ready_i({accept,3'b111}),.response_o(responses),.clear_i('0),.snoop_o(snoop),.address_o(addr),
    .progress_i('1),.return_i('1),.manage_i(manage),.restart_i(1'b0),.remove_i(1'b0),.readonly_i(1'b1),
    .page_i(page),.dest_i(dest),.manage_ready_o(mgmt_ready),.done_o(finished),.reject_o(rejected),
    .stop_o(stop),.shoot_o(shoot),.ack_i({ack,shoot[2:0]}),.ack_gen_i(gen),.generation_o(gen),
    .moves_o(moves),.cmd_o(cmd),.rd_i(rd),.idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));
  cpu25_telemetry #(.T(4)) firmware(.index_i(index),.health_i(health),.tiers_i(tiers),
    .generation_i(gen),.fault_i(fault),.data_o(csr));
  always @(posedge clk) if(rst_n) begin
    ticks++;
    if(fault || device_fault || rejected || ticks>200000) $fatal(1,"DEVICE_TIMEOUT ticks=%0d grants=%0d irq=%0d shoot=%h gen=%d dma=%b",ticks,transactions,interrupts,shoot,gen,done);
    for(int h=0;h<4;h++) if(ev[h].valid) begin
      transactions++;
      if(ev[h].pkt.tile==3 && ev[h].pkt.req.owner.epoch!={8'b0,8'h2a,gen}) $fatal(1,"CONTEXT");
      if(ev[h].failed) failed_writes++;
    end
    if(irq && irq_ready) begin
      if(irq_data[39:32]!=8'h2a || irq_data[31:0]!=(interrupts==4 ? 32'd13 :
           32'(interrupts/2*5+(interrupts%2==0 ? 0 : 3))))
        $fatal(1,"IRQ_ID %h count=%0d",irq_data,interrupts);
      interrupts++;
    end
  end
  task automatic step();
    @(negedge clk);
  endtask
  task automatic read_reg(int n,logic [31:0] expected);
    index=8'(n);#1;
    if(csr!==expected) $fatal(1,"SIDEBAND index=%0d expected=%h got=%h",n,expected,csr);
  endtask
  task automatic command(bit wr,bit fail,logic [63:0] want);
    write=wr;dma_valid=1;#1;
    while(!dma_ready) begin step();#1;end
    step();dma_valid=0;
    while(!done) step();
    if(denied!=fail || result!=want) $fatal(1,"DEVICE_RESPONSE");
  endtask
  initial begin
    write_enabled=1;context_id=8'h2a;iova=32'h12345000;
    repeat(6) step();rst_n=1;repeat(6) step();
    read_reg(0,32'h43505519);read_reg(1,32'h04040206);read_reg(2,32'h01000c04);
    read_reg(4,32'h80000000);read_reg(5,32'h80800000);read_reg(6,32'h00800000);step();
    for(int s=0;s<2;s++) begin
      int ticket;
      page=s==0 ? 12'h088 : 12'h888;dest=s==0 ? 2 : 0;
      host='0;host.payload.addr={40'h80,page,12'b0};host.payload.kind=cpu05_pkg::MEM_WRITE;
      host.payload.wdata=64'habcd+64'(s);host.payload.wstrb='1;host.payload.size=3;
      host_valid=1;step();host_valid=0;while(!rv[0]) step();step();
      bind_page=1;step();bind_page=0;
      consume=0;irq_ready=0;irq_control.drop_ack=1;
      command(0,0,64'habcd+64'(s));
      manage=1;step();manage=0;
      // The DMA response is backpressured. The translation cannot be
      // recycled until the device gives up its last old-generation lease.
      while(!shoot[3]) step();
      repeat(6) begin
        step();
        if(ack || gen!=16'(s) || !stop || !done || mapped || dma_ready) $fatal(1,"DEVICE_DEBT");
      end
      read_reg(3,32'(s));read_reg(11,256*(s+1));
      consume=1;step();while(!finished) step();
      if(gen!=16'(s+1) || moves!=32'(s+1) || ram[dest][int'(page)*512]!=64'habcd+64'(s))
        $fatal(1,"DEVICE_MAP");
      step();ticket=transactions;
      command(1,1,0);step();
      bind_page=1;step();bind_page=0;
      context_id=8'h2b;command(0,1,0);step();context_id=8'h2a;
      if(transactions!=ticket) $fatal(1,"DENIAL_LEAK");
      command(0,0,64'habcd+64'(s));step();
      command(1,1,0);step();
      while(!irq_health.empty) step();
      if(interrupts!=2*(s+1) || failed_writes!=s+1 || transactions!=4*(s+1)) $fatal(1,"DEVICE_ACCOUNT");
      $display("CELL V010.device.%0d",s);
    end
    // The third binding is writable in the home directory. Reject an
    // unaligned request, an out-of-page address and a device-local write
    // denial without injecting any of the three into coherence.
    page=12'h055;write_enabled=0;bind_page=1;step();bind_page=0;
    iova=32'h12345004;command(0,1,0);step();
    iova=32'h12346000;command(0,1,0);step();
    iova=32'h12345000;command(1,1,0);step();
    if(transactions!=8 || interrupts!=4) $fatal(1,"LOCAL_DEVICE_DENIAL");
    write_enabled=1;bind_page=1;step();bind_page=0;
    command(1,0,0);step();
    host.payload.addr={40'h80,page,12'b0};host.payload.kind=cpu05_pkg::MEM_READ;
    host.payload.wstrb=0;host_valid=1;step();host_valid=0;
    while(!rv[0]) step();
    if(responses[0].payload.error || responses[0].payload.rdata!=64'hdeadcafe)
      $fatal(1,"HOST_AFTER_DMA");
    step();while(!irq_health.empty || !idle) step();
    if(transactions!=10 || interrupts!=5 || failed_writes!=2) $fatal(1,"WRITE_IRQ");
    $display("CELL V010.write");
    $display("DEVICE_PASS coherent=%0d interrupts=%0d denied_writes=%0d generation=%0d",transactions,interrupts,failed_writes,gen);
    $finish;
  end
  initial begin
    for(int i=0;i<2;i++) begin
      wait(irq_control.drop_ack);
      wait(irq_health.duplicate>=32'(i+1));
      step();irq_control.drop_ack=0;irq_ready=1;
    end
  end
endmodule
