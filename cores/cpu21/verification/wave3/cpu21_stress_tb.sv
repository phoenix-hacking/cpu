`timescale 1ns/1ps
module cpu21_stress_tb import cpu21_pkg::*; ;
  bit clk,rst_n,request,permit,restart;
  always #1 clk=~clk;
  cfg_t cfg;
  req_t req;
  rsp_t rsp;
  status_t status;
  logic ready,reply,allow_restart,rotated,bad;
  logic [15:0] epoch;
  cmd_t cmd[CH];
  logic [63:0] data[CH];
  int cycles,serial,returns,simultaneous,full_dual,refresh_busy,refresh_idle,overlap;
  logic [1:0] last_read;
  int pair_done;
  // The saturation pattern uses aligned 16-byte transfers. Its odd
  // column is the final beat. A read completes one edge after issue.
  always_ff @(posedge clk) begin
    logic [1:0] finish;
    if(!rst_n) last_read<=0;
    else begin
      for(int c=0;c<2;c++) begin
        finish[c]=last_read[c] || (cmd[c].op==WRITE && cmd[c].col[0]);
        last_read[c]<=cmd[c].op==READ && cmd[c].col[0];
      end
      if(&finish && status.occupied==8) pair_done<=pair_done+1;
    end
  end
  logic [127:0] last_data;
  logic [127:0] sentinel;
  cpu21_core dut(.clk,.rst_n,.cfg_i(cfg),.cfg_error_o(bad),
    .restart_i(restart),.restart_ready_o(allow_restart),.restarted_o(rotated),.epoch_o(epoch),
    .req_valid_i(request),.req_ready_o(ready),.req_i(req),.rsp_valid_o(reply),
    .rsp_ready_i(permit),.rsp_o(rsp),.cmd_o(cmd),.rd_data_i(data),.status_o(status));
  cpu21_monitor ledger(.clk,.rst_n,.cfg,.accept(request && ready),.retire(reply && permit),
    .req,.rsp,.cmd,.rd_data(data),.restart_fire(restart && allow_restart),.restarted(rotated),.epoch,.status);
  always @(posedge clk) begin
    cycles++;
    if(cycles>80000000) $fatal(1,"S21_LIMIT");
    if(rst_n) begin
      if(bad) $fatal(1,"S21_PROFILE");
      if(reply && permit) begin returns++; last_data=rsp.data; end
      if(cmd[0].op==REF || cmd[1].op==REF) begin
        if(status.occupied!=0) refresh_busy++; else refresh_idle++;
        if(cmd[0].op==REF && cmd[1].op==REF) overlap++;
      end
      if((cmd[0].op inside {READ,WRITE}) && (cmd[1].op inside {READ,WRITE})) begin
        simultaneous++;
        if(status.occupied==8) full_dual++;
      end
    end
  end
  task automatic cold();
    rst_n=0; request=0; permit=1; restart=0;
    repeat(3) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    if(status.occupied!=0 || epoch!=0 || reply) $fatal(1,"S21_RESET");
  endtask
  task automatic drain();
    while(status.occupied!=0) @(negedge clk);
    if(ledger.completed!=ledger.accepted) $fatal(1,"S21_UNCLAIMED");
  endtask
  task automatic send(int addr,bit wr,logic [15:0] mask,logic [127:0] payload,bit stale=0);
    serial++;
    req='0;
    req.addr=32'h80000000+addr; req.write=wr;req.len=16; req.data=payload; req.mask=mask;
    req.key.epoch=epoch-16'(stale); req.key.generation=16'(serial>>8); req.key.tid=8'(serial);
    req.key.domain=2'(serial>>6); req.key.hart=6'(serial);
    request=1;
    do @(posedge clk); while(!ready);
    @(negedge clk); request=0;
  endtask
  task automatic masks();
    for(int offset=0;offset<16;offset++) begin
      int begin_count;
      begin_count=returns;
      for(int m=0;m<65536;m++) begin
        logic [127:0] value;
        value={4{32'(m)*32'h9e3779b9+32'(offset)}};
        send(offset,1,16'(m),value);
        send(offset,0,0,0);
        // Read both aligned neighbors to exercise partial overlaps on
        // either side as well as the unaligned full-overlap read.
        send(0,0,0,0);
        send(16,0,0,0);
      end
      drain();
      if(returns-begin_count!=262144) $fatal(1,"S21_MASK_COUNT");
      $display("S21_MASK offset=%0d masks=%0d",offset,(returns-begin_count)/4); $fflush();
    end
    if(ledger.errors!=0 || ledger.accepted!=4194304) $fatal(1,"S21_MASK_ERRORS");
    $display("S21_MASK_PASS completed=%0d beats=%0d split=%0d refresh=%0d",ledger.completed,ledger.beats,ledger.split,ledger.refreshes);
  endtask
  task automatic restarts();
    for(int phase=0;phase<4;phase++) for(int ack=0;ack<2;ack++) begin
      int baseline;
      cold();
      // Hold either an acknowledged sentinel followed by a read, or an
      // unacknowledged write. All requests must drain before epoch advance.
      if(ack!=0) begin
        send(7,1,'1,sentinel); drain();
        // Force a different open row for the ACT case.
        send(8192+7,0,0,0); drain();
      end
      baseline=returns;
      permit=0;
      if(phase==2) begin
        while(cmd[0].op!=REF) @(negedge clk);
      end
      send(7,ack==0,'1,sentinel);
      case(phase)
        0: while(cmd[0].op!=ACT) @(negedge clk);
        1: begin
          while(!(cmd[0].op inside {READ,WRITE})) @(negedge clk);
          @(negedge clk);
        end
        2: if(ledger.now_cycle-ledger.hist[0].ref_at[0]>=RFC &&
              ledger.now_cycle-ledger.hist[0].ref_at[1]>=RFC) $fatal(1,"S21_NO_REFRESH");
        3: while(!reply) @(negedge clk);
      endcase
      if(!allow_restart || returns!=baseline) $fatal(1,"S21_PHASE");
      restart=1; @(negedge clk); restart=0;
      repeat(13) begin
        if(ready || rotated || epoch!=0) $fatal(1,"S21_EARLY");
        @(negedge clk);
      end
      permit=1;
      while(!rotated) @(negedge clk);
      if(returns!=baseline+1 || epoch!=1) $fatal(1,"S21_RETIRE");
      @(negedge clk);
      send(7,1,'1,~sentinel,1); drain();
      send(7,0,0,0); drain();
      if(last_data!==sentinel) $fatal(1,"S21_RETENTION");
      cold(); send(7,0,0,0); drain();
      if(last_data!==0) $fatal(1,"S21_REINIT");
      $display("S21_RESTART phase=%0d acknowledged=%0d retained=1 cleared=1",phase,ack);
    end
  endtask
  task automatic saturation();
    for(int dep=0;dep<2;dep++) begin
      int full_before,parallel_before,begin_count,prev_done;
      cold();
      prev_done=pair_done;full_before=full_dual; parallel_before=simultaneous; begin_count=returns;
      for(int k=0;k<128;k++) begin
        permit=0;
        for(int i=0;i<8;i++) begin
          int address;
          address=(dep!=0 && i>=4 ? i-4 : i)*16+(k%4)*512;
          send(address,i<4,'1,{4{32'(k*8+i)}});
        end
        repeat(50) @(negedge clk);
        if(status.occupied!=8 || !reply) $fatal(1,"S21_FULL");
        permit=1; drain();
      end
      if(returns-begin_count!=1024 || full_dual==full_before || prev_done==pair_done) $fatal(1,"S21_DUAL");
      $display("S21_QUEUE dependent=%0d full=128 empty=128 completed=%0d simultaneous=%0d full_dual=%0d paired_done=%0d",
        dep,returns-begin_count,simultaneous-parallel_before,full_dual-full_before,pair_done-prev_done);
    end
    repeat(512) @(negedge clk);
    if(refresh_busy==0 || refresh_idle==0 || overlap==0) $fatal(1,"S21_REFRESH");
    $display("S21_REFRESH busy=%0d idle=%0d same_edge=%0d",refresh_busy,refresh_idle,overlap);
  endtask
  initial begin
    cfg='{two_channels:1,hashed:0,closed_page:0,bounded:1,half_queue:0,trcd:4,interval:128,banks:8};
    sentinel=128'h89abcdef_01234567_fedcba98_76543210;
    cold();
    if($test$plusargs("MASKS")) masks();
    else begin restarts(); saturation(); end
    $display("S21_PASS cycles=%0d returns=%0d",cycles,returns);
    $finish;
  end
endmodule
