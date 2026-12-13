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
  initial begin
    wait(rst_n);
    if(driver) begin
      @(negedge clk);
      configure_device(16,'h20002002);
      configure_device(24,'h20004802);
      configure_device(72,1);
      while(!doorbell) @(negedge clk);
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
      configure_device(36,2);
      while(fences!=1) @(negedge clk);
      complete_at=cycle;
    end
  end
