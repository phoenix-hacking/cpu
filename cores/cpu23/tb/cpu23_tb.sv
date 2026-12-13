`timescale 1ns/1ps
// Common pressure test. One fair RAM port services the CPU's two-stage
// PTW and a continuously offered DMA stream with CQ and FQ rings.
module cpu23_tb;
  import cpu23_pkg::*;
  bit clk,rst_n,run,cfg_write,take,msi,claim,bind_file,wr;
  logic cpu_ready,cpu_done,issue,rx,ready,done,idle,cfg_ready,irq,mem_valid,rejected;
  logic [15:0] lines;
  logic [31:0] top_id,commands,fences,epoch,io_hits,cache_hits,walk_reads;
  bit [11:0] offset;
  bit [7:0] sel;
  bit [63:0] value;
  logic [63:0] address,io_value,rdata,ptaddr;
  logic [7:0] mask;
  bit [63:0] ram[2048];
  dma_t dma;
  completion_t response;
  translation_t query;
  outcome_t result;
  int cycle,issued,completed,faults,posted,claims,walks,concurrent,blocked,full_overlap;
  bit pt_return,stall,pt_grant,ack;
  bit [63:0] pte;
  bit [63:0] config_data;
  bit [2:0] head;
  always #5 clk=!clk;
  always_comb begin
    query='0;query.va=64'(walks)*8;query.vsatp=64'h8000000000000001;
    query.hgatp=64'h8000000000000004;
    dma='0;dma.tag=16'(issued);dma.did=24'(issued%7+1);dma.write=issued[0];
    dma.pv=1;dma.pid=20'(issued);dma.iova=64'(issued)*8;
    // The CPU gets even grants. IO gets odd grants. Each may skip
    // several turns, but periodic holds never close a class permanently.
    stall=cycle%7<3;pt_grant=issue && !cycle[0] && !stall;
    ack=mem_valid && cycle[0] && !stall;
    take=run && (cycle%13==0);
    msi=run && posted==claims && posted<128;
    claim=run && lines[6] && cycle%37==0;
  end
  cpu23_gstage_mmu cpu(.clk,.rst_n,.flush(1'b0),.valid(run && walks<128),.ready(cpu_ready),
    .request(query),.done(cpu_done),.take(cycle%4==1),.result,.issue,.accepted(pt_grant),
    .denied(1'b0),.address(ptaddr),.receive_pte(rx),.returned(pt_return),.error(1'b0),.pte);
  cpu23_iommu io(.clk,.rst_n,.quiesce(1'b0),.idle,.cfg_write,.offset,.wdata(config_data),
    .rdata,.cfg_ready,.irq,.valid(run && issued<128),.ready,.dma,.done,.take,.response,
    .mem_valid,.address,.value(io_value),.mask,.ack,.failed(1'b0),.data(ram[address[13:3]]),
    .commands,.fences,.cache_hits,.io_hits,.walk_reads);
  cpu23_aia aia(.clk,.rst_n,.pins(0),.aw(0),.addr(0),.av(0),.file_id(6),.sel,.wr,.claim,.value,
    .topei(top_id),.rebind(bind_file),.owner(2),.epoch,.msi,.dest(6),.did(2),.version(epoch),
    .identity(17),.rejected,.irq(lines));
  always @(posedge clk) if(rst_n) begin
    cycle<=cycle+1;
    if(cycle>50000) $fatal(1,"progress");
    pt_return<=pt_grant;
    if(pt_grant) begin
      if(ptaddr=='h4000) pte<='hdf;
      else if(ptaddr=='h1000) pte<='h200000df;
      else if(ptaddr=='h4010) pte<='h200000df;
      else $fatal(1,"PTE address %h",ptaddr);
    end
    if(cpu_done && cycle%4==1) begin
      if(result.cause!=0 || result.pa!=64'h80000000+query.va) $fatal(1,"walk data");
      walks<=walks+1;
    end
    if(run && issued<128 && ready) issued<=issued+1;
    if(done && !take) begin
      blocked<=blocked+1;
      if(io.ft+3'd1==io.fh && io.ct+3'd1==io.ch && posted!=claims && !cpu_ready)
        full_overlap<=full_overlap+1;
    end
    if(done && take) begin
      if(response.cause!=258 || int'(response.owner.tag)!=completed ||
        response.owner.did!=24'(completed%7+1) || response.owner.pid!=20'(completed)) $fatal(1,"DMA identity");
      completed<=completed+1;
    end
    if(ack && |mask) begin
      if(address<'h3000 || address>='h3100 || mask!='1) $fatal(1,"forbidden write");
      ram[address[13:3]]<=io_value;
      if(address[4:0]==24) faults<=faults+1;
    end
    if(msi) begin if(rejected) $fatal(1,"unexpected reject");posted<=posted+1;end
    if(claim) begin if(top_id!='h110011 || lines!=64) $fatal(1,"wrong file");claims<=claims+1;end
    if(issue && mem_valid && lines[6] && stall) concurrent<=concurrent+1;
  end
  task automatic tick();@(negedge clk);endtask
  task automatic csr(int a,bit [63:0] d);
    cfg_write=1;offset=12'(a);config_data=d;#1;while(!cfg_ready) tick();tick();cfg_write=0;
  endtask
  initial begin
    repeat(4)tick();rst_n=1;bind_file=1;tick();bind_file=0;
    wr=1;sel='hc0;value=1<<17;tick();sel='h70;value=1;tick();wr=0;
    csr(16,'h402);csr(24,'h802);csr(40,'hc02);csr(72,1);csr(76,3);
    for(int i=0;i<8;i++) ram[1024+2*i]=i%2==0 ? 3 : 'h3002;
    run=1;
    // CQ is filled at each eighth admission after the FQ overflows.
    // A held response must never block command processing.
    for(int n=0;n<16;n++) begin
      while(issued<8*(n+1)) tick();
      head=3'(7*(n+1));csr(36,64'(head));
      while(commands!=7*(n+1)) tick();
    end
    while(completed<128 || claims<128 || walks<128 || !idle) tick();
    offset=76;#1;
    if(rdata!='h10203 || !irq || faults!=7 || commands!=112 || fences!=56 ||
       concurrent==0 || full_overlap==0 || blocked==0 || issued!=completed || lines!=0 || posted!=claims)
      $fatal(1,"missing pressure %h %d %d %d %d %d",rdata,faults,fences,concurrent,blocked,full_overlap);
    for(int i=0;i<7;i++) if(ram[1536+4*i][11:0]!=258 || ram[1536+4*i+2]!=64'(i)*8)
      $fatal(1,"fault ring overwrite");
    $display("PRESSURE_PASS cycles=%0d walks=%0d DMA=%0d MSI=%0d CQ=%0d FQ=%0d overlap=%0d held=%0d full=%0d",cycle,walks,issued,claims,commands,faults,concurrent,blocked,full_overlap);
    $finish;
  end
endmodule
