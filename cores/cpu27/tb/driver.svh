  // Platform device model. Host software rings the doorbell after an SBI
  // call from the early Linux driver. All DMA and completion data travel
  // over the same coherent directory port as the CPU traffic.
  bit driver,doorbell,confirmed,call_seen;
  bit cfg_write,dma_valid,dma_take;
  bit [11:0] offset;
  bit [63:0] wdata;
  bit [31:0] overlay[33];
  logic cfg_ready,dma_ready,dma_done;
  logic [31:0] commands,fences,walk_reads;
  cpu23_pkg::dma_t dma;
  cpu23_pkg::completion_t response;
  int request_at,submit_at,complete_at,exit_cost;
  task automatic configure_device(bit [11:0] reg_addr,bit [63:0] x);
    offset=reg_addr;wdata=x;cfg_write=1;#1;
    while(!cfg_ready) @(negedge clk);
    @(negedge clk);cfg_write=0;
  endtask
  bit map_valid,submit,consume,rebind,wr,claim;
  bit [7:0] sel;
  bit [63:0] value;
  logic map_ready,can_submit,complete,matrix_reject;
  logic [15:0] map_gen,files;
  logic [31:0] epoch,topei,reads,writes,macs;
  cpu24_pkg::command_t job;
  cpu24_pkg::mapping_t mapping;
  cpu24_pkg::completion_t result;
  bit matrix_checked;

  task automatic install_mapping();
    map_valid=1;#1;
    while(!map_ready) @(negedge clk);
    @(negedge clk);map_valid=0;
  endtask
  task automatic run_job(input bit revoke);
    job='0;
    job.ctx=3;job.generation=map_gen;job.tag=revoke ? 16'd1 : 16'd2;
    job.guest_file=1;job.guest_epoch=epoch;
    job.a=0;job.b=1;job.c='h44;job.m=1;job.n=1;job.k=1;
    job.lda=1;job.ldb=1;job.ldc=4;
    submit=1;#1;while(!can_submit) @(negedge clk);
    @(negedge clk);submit=0;
    if(revoke) begin
      // The first beat owns its lease. Revoke before it returns.
      while(map_ready) @(negedge clk);
      rebind=1;@(negedge clk);rebind=0;
      mapping.wr=0;mapping.rd=0;
      install_mapping();
    end
    while(!complete) @(negedge clk);
    if(result.ctx!=3 || result.tag!=job.tag || result.generation!=job.generation ||
       result.guest_epoch!=job.guest_epoch || matrix_reject!=revoke)
      $fatal(1,"matrix identity or interrupt owner");
    if(revoke) begin
      if(result.status!=cpu24_pkg::PROTECTION || result.visible!=0 ||
         reads!=1 || writes!=0 || macs!=0) $fatal(1,"revocation fence");
    end else if(result.status!=cpu24_pkg::OK || result.visible!=1 ||
        reads!=3 || writes!=1 || macs!=1) $fatal(1,"matrix result accounting");
    @(negedge clk);
    if(files[1]!=!revoke || topei!=(revoke ? 0 : 32'h00180018))
      $fatal(1,"guest delivery");
    claim=1;@(negedge clk);claim=0;
    if(files[1] || topei!=0) $fatal(1,"duplicate notification");
    consume=1;@(negedge clk);consume=0;
  endtask
  task automatic matrix_test();
    rebind=1;@(negedge clk);rebind=0;
    mapping='0;mapping.ctx=3;mapping.rd=1;mapping.wr=1;
    install_mapping();
    run_job(1);
    wr=1;sel='hc0;value=1<<24;@(negedge clk);
    sel='h70;value=1;@(negedge clk);wr=0;
    mapping.rd=1;mapping.wr=1;
    install_mapping();
    run_job(0);
    // Read back via the independent DMA source. Preserve the sentinel
    // in the other half of the destination word.
    dma.write=0;dma.tag=3;dma.iova='h40;
    dma_valid=1;#1;while(!dma_ready) @(negedge clk);
    @(negedge clk);dma_valid=0;
    while(!dma_done) @(negedge clk);
    if(response.owner!=dma || response.cause!=0 || response.pa!=64'h803d0040 ||
       response.data!={32'd3990,32'h76543210}) $fatal(1,"matrix DMA %h",response.data);
    dma_take=1;@(negedge clk);dma_take=0;
    matrix_checked=1;
    $display("MATRIX_PASS revocations=1 stale_msi=1 delivered=1 epoch=%0d reads=%0d writes=%0d macs=%0d",epoch,reads,writes,macs);
  endtask
  initial begin
    wait(rst_n && boot);
    if(driver) begin
      @(negedge clk);
      configure_device(16,'h20002002);
      configure_device(24,'h20004802);
      configure_device(72,1);
      while(!doorbell) @(negedge clk);
      dma='0;dma.did='h22;dma_valid=1;job='0;job.ctx=2;submit=1;
      repeat(3) begin
        @(negedge clk);
        if(dma_ready || can_submit || dma_done) $fatal(1,"foreign device accepted");
      end
      submit=0;dma_valid=0;
      dma='0;dma.did='h23;
      for(int n=0;n<2;n++) begin
        dma.write=n!=0;dma.data='h2372;dma.tag=16'(n+1);
        dma_valid=1;#1;while(!dma_ready) @(negedge clk);
        @(negedge clk);dma_valid=0;
        while(!dma_done) @(negedge clk);
        if(response.owner!=dma || response.cause!=0 || response.pa!=64'h803d0000 ||
           (n==0 && response.data!='h2371)) $fatal(1,"Linux DMA owner/data");
        dma_take=1;@(negedge clk);dma_take=0;
      end
      matrix_test();
      configure_device(36,2);
      while(fences!=1) @(negedge clk);
      complete_at=cycle;
    end
  end
