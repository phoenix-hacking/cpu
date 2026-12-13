`timescale 1ns/1ps
// Stress ownership independently of the matrix sequencer. Alternate a
// context's physical range while the old transfer is still presented.
module cpu24_dma_tb;
  import cpu24_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  bit map_valid,start,wr,ready,response,error;
  logic map_ready,accept,done,valid,store;
  logic [15:0] generation,lease;
  logic [1:0] ctx;
  logic [31:0] va,pa,wdata;
  logic [7:0] value;
  mapping_t mapping;
  status_t result;
  localparam logic [63:0] SOURCE=64'h8786858483828180;
  cpu24_dma dut(.clk,.rst_n,.map_valid_i(map_valid),.map_i(mapping),
    .map_ready_o(map_ready),.generation_o(generation),.start_i(start),.write_i(wr),
    .va_i(va),.data_i(32'h12345678),.ctx_i(ctx),.gen_i(lease),.accept_o(accept),
    .done_o(done),.status_o(result),.byte_o(value),.valid_o(valid),.write_o(store),
    .addr_o(pa),.data_o(wdata),.ready_i(ready),.response_i(response),.error_i(error),
    .rdata_i(SOURCE));
  task automatic tick;
    @(negedge clk);
  endtask
  int generations[4],success,denied,remapped;
  task automatic update_map;
    if(!map_ready || accept) $fatal(1,"MAP_PRIORITY");
    tick();
    generations[ctx]++;
    if(int'(generation)!=generations[ctx]) $fatal(1,"GENERATION");
    map_valid=0;
  endtask
  task automatic attempt(input bit allowed,input bit change);
    logic [31:0] expected;
    expected=32'h80000000+16384*int'(mapping.ppn)+int'(va[13:0]);
    start=1;
    #1;
    if(!accept) $fatal(1,"START");
    tick();start=0;
    if(!allowed) begin
      if(!done || result!=PROTECTION || valid) $fatal(1,"DENIED");
      denied++;tick();
    end else begin
      if(change) begin
        mapping.ppn=10'(1023-int'(mapping.ppn));map_valid=1;
      end
      repeat(3) begin
        if(!valid || store!=wr || pa!=expected || done || map_ready || wdata!=32'h12345678)
          $fatal(1,"PRESENT");
        tick();
      end
      ready=1;tick();ready=0;
      repeat(3) begin
        if(valid || map_ready || accept || done) $fatal(1,"OUTSTANDING");
        tick();
      end
      response=1;tick();response=0;
      if(!done || map_ready || result!=OK || value!=8'h80+8'(va[2:0])) $fatal(1,"REPLY");
      tick();success++;
      if(change) begin
        // Same-cycle map installation must win over a competing old request.
        start=1;update_map();start=0;remapped++;#1;
      end
    end
    if(valid || done || !accept) $fatal(1,"DUPLICATE");
  endtask
  initial begin
    repeat(4) tick();rst_n=1;tick();
    for(int id=0;id<4;id++) begin
      ctx=2'(id);lease=0;va=0;wr=0;
      attempt(0,0);
      for(int p=0;p<4;p++) for(int direction=0;direction<2;direction++) begin
        wr=1'(direction);
        mapping='{ctx,18'(18'h3fffc+18'(id)),10'(id),4'b0,4'b0};
        if(wr) mapping.wr[p]=1;else mapping.rd[p]=1;
        map_valid=1;tick();map_valid=0;generations[id]++;
        lease=16'(generations[id]);
        if(generation!=lease) $fatal(1,"PROGRAM");
        for(int page_index=0;page_index<4;page_index++) begin
          va={mapping.vpn,2'(page_index),wr ? 12'hffc : 12'hfff};
          if(page_index!=p) attempt(0,0);
        end
        va={mapping.vpn,2'(p),12'h000};
        wr=!wr;attempt(0,0);wr=!wr;
        va[31]=!va[31];attempt(0,0);va[31]=!va[31];
        va[11:0]=wr ? 12'hffc : 12'hfff;
        attempt(1,1);
        attempt(0,0);
        lease=generation;attempt(1,0);
      end
    end
    // A retained 16-bit epoch saturates. Saturation must not starve
    // permitted DMA or alias the first mapping after 65535 updates.
    map_valid=1;
    #1;
    while(generations[3]<65535) begin
      if(!map_ready || accept) $fatal(1,"EARLY_WRAP");
      tick();generations[3]++;
    end
    repeat(5) begin
      if(map_ready || !accept || generation!=65535) $fatal(1,"WRAP");
      tick();
    end
    lease=1;attempt(0,0);
    lease=65535;attempt(1,0);map_valid=0;
    if(success!=65 || denied!=197 || remapped!=32) $fatal(1,"TOTALS");
    $display("DMA_PASS allowed=%0d denied=%0d reassign=%0d ceiling=%0d",success,denied,remapped,generation);
    $finish;
  end
endmodule
