`timescale 1ns/1ps
module cpu21_tb import cpu21_pkg::*; #(parameter bit USE_UVM=0);
  bit clk,rst_n;
  always #5 clk=~clk;
  cfg_t cfg;
  req_t req;
  rsp_t rsp;
  cmd_t cmd[CH];
  status_t status;
  logic [63:0] data[CH];
  logic [15:0] epoch;
  logic req_valid,req_ready,rsp_valid,rsp_ready,cfg_error;
  logic restart,restart_ready,restarted;
  logic finished,permit,inject,block_sink,run;
  int seed,mode,work,serial,stall_cycles,cycles,samples;
  bit pressure,found_old;
  int older_since;
  logic [31:0] rng,stimulus;
  cpu21_core dut(.clk,.rst_n,.cfg_i(cfg),.cfg_error_o(cfg_error),
    .restart_i(restart),.restart_ready_o(restart_ready),.restarted_o(restarted),.epoch_o(epoch),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .cmd_o(cmd),.rd_data_i(data),.status_o(status));
  cpu21_monitor check_bus(.clk,.rst_n(rst_n && !cfg_error),.cfg,
    .accept(req_valid && req_ready),.retire(rsp_valid && rsp_ready),.req,.rsp,.cmd,
    .rd_data(data),.restart_fire(restart && restart_ready),.restarted,.epoch,.status);
  assign rsp_ready=!block_sink && (USE_UVM ? permit : !inject || rng[2:0]>1);
  always @(posedge clk) begin
    rng<=rng*32'd1664525+32'd1013904223;
    cycles++;
    if(cycles>400000) $fatal(1,"C21_TIMEOUT serial=%0d occ=%d epoch=%d valid=%b ready=%b rest=%b cmd=%d",serial,status.occupied,epoch,req_valid,req_ready,restarted,cmd[0].op);
    if(req_valid && !req_ready && !cfg_error) stall_cycles++;
    if(pressure) begin
      if(req_valid && req_ready && req.key.domain==3) older_since=cycles;
      if(cmd[0].op==READ && cmd[0].key.domain==3) found_old=1;
      // The isolated conflicting read competes only with the stream to
      // row 0. At most Q-1 older single beats can precede this request.
      if(cfg.bounded && older_since>0 && !found_old && cycles-older_since>60)
        $fatal(1,"C21_AGE_LIMIT");
    end
  end
  task automatic send(input int addr,n,input bit wr,input logic [15:0] mask,
                      input int kind,input bit stale=0);
    serial++;
    req='0;
    req.addr=32'h80000000+addr; req.len=5'(n); req.write=wr;
    req.key.hart=6'(serial); req.key.tid=8'(serial/64); req.key.domain=2'(kind);
    req.key.generation=16'(serial/16384); req.key.epoch=epoch-16'(stale);
    req.data={stimulus,~stimulus,32'(serial),stimulus^32'(addr)}; req.mask=mask;
    stimulus=stimulus*32'd22695477+1;
    req_valid=1;
    do @(posedge clk); while(!req_ready);
    @(negedge clk);
    req_valid=0;
  endtask
  task automatic drain();
    while(status.occupied!=0) @(negedge clk);
  endtask
  task automatic warm();
    if(!restart_ready) $fatal(1,"C21_RESTART_BLOCKED");
    restart=1;
    @(negedge clk); restart=0;
    if(block_sink) repeat(7) @(negedge clk);
    block_sink=0;
    while(!restarted) @(negedge clk);
    @(negedge clk);
  endtask
  task automatic invalid_configs();
    cfg_t good;
    good=cfg;
    for(int i=0;i<6;i++) begin
      cfg=good;
      case(i)
        0: cfg.trcd=0;
        1: cfg.trcd=255;
        2: cfg.interval=1;
        3: cfg.interval=127;
        4: cfg.banks=4;
        5: begin cfg.hashed=1; cfg.two_channels=0; end
      endcase
      rst_n=0;
      repeat(2) @(negedge clk);
      rst_n=1; req_valid=1;
      repeat(2) begin
        @(negedge clk);
        if(!cfg_error || req_ready || rsp_valid || cmd[0].op!=NOP || cmd[1].op!=NOP)
          $fatal(1,"C21_CONFIG");
      end
      req_valid=0;
    end
    rst_n=0; cfg=good;
  endtask
  task automatic conflict();
    int conflict_addr;
    conflict_addr=8192+(cfg.hashed ? 16 : 0);
    pressure=1; found_old=0; older_since=0;
    send(0,8,0,'1,0);
    send(32,8,0,'1,0);
    send(conflict_addr,8,0,'1,3);
    for(int i=0;i<64;i++) send(32*(i%8),8,0,'1,0);
    drain();
    if(!found_old) $fatal(1,"C21_NO_CONFLICT");
    pressure=0;
  endtask
  task automatic directed();
    int depth;
    depth=cfg.half_queue ? 4 : 8;
    // Hold every response reservation. A duplicate key is refused even
    // with free space, and all unique slots must be usable.
    block_sink=1;
    send(0,16,1,'1,1);
    req_valid=1;
    repeat(4) begin @(posedge clk); if(req_ready) $fatal(1,"C21_DUPLICATE"); end
    @(negedge clk); req_valid=0;
    for(int i=1;i<depth;i++) send(i*16,16,1,'1,1);
    repeat(64) @(negedge clk);
    if(!rsp_valid || int'(status.occupied)!=depth) $fatal(1,"C21_SATURATION");
    warm();
    send(0,16,0,0,1);
    send(0,16,1,'1,1,1);
    send(-1,1,0,0,0);
    send(0,0,0,0,0);
    send(0,17,0,0,0);
    send(16777215,2,1,3,1);
    send(16777215,1,1,1,1);
    send(16777215,1,0,0,1);
    drain();
    for(int i=0;i<16;i++) begin
      send(7+i,16,1,16'(1<<i),2);
      send(7+i,16,0,0,2);
      send(7+i,16,1,0,2);
      send(7+i,16,1,16'h5a5a,2);
      send(7+i,16,0,0,2);
    end
    drain();
    // Cold timing state is separate from a live restart. Stop the host
    // after an ACT, during a split write and during refresh exclusion.
    send(32'h6000,16,1,'1,0);
    while(cmd[0].op!=ACT && cmd[1].op!=ACT) @(negedge clk);
    warm();
    send(32'h6007,16,1,'1,0);
    while(cmd[0].op!=WRITE && cmd[1].op!=WRITE) @(negedge clk);
    @(negedge clk); warm();
    while(cmd[0].op!=REF) @(negedge clk);
    @(negedge clk); warm();
    send(32'h6007,16,0,0,2);
    drain();
  endtask
  task automatic sweep();
    int base;
    for(int field=3;field<24;field++) begin
      int before_samples;
      before_samples=samples;
      base=1<<field;
      if(base<16) base+=64;
      for(int off=0;off<16;off++) begin
        for(int length=1;length<=16;length++) begin
          send(base-16+off,length,1,16'(stimulus),2);
          send(base-16+off,length,0,0,2);
          samples++;
        end
      end
      $display("C21_FIELD bit=%0d pairs=%0d",field,samples-before_samples);
    end
    drain();
    $display("C21_BOUNDARIES samples=%0d",samples);
  endtask
  task automatic mixture();
    int addr,kind,n;
    bit wr;
    stimulus=32'(seed);
    check_bus.start_mix();
    for(int i=0;i<1024;i++) begin
      if(work==2) repeat(17) @(negedge clk);
      kind=i%4; n=16; wr=0;
      case(kind)
        0: addr=(i/4)*16;
        1: begin addr=int'(stimulus[13:0]); n=1+int'(stimulus[19:16]); end
        2: begin addr=int'(stimulus[23:12])*16; wr=1; end
        default: begin addr=int'(stimulus[6:0]); wr=i%16!=3; end
      endcase
      send(addr,n,wr,kind==2 ? '1 : stimulus[31:16],kind);
    end
    drain();
    check_bus.end_mix();
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=21;
    if(!$value$plusargs("MODE=%d",mode)) mode=1;
    if(!$value$plusargs("WORK=%d",work)) work=0;
    cfg='{two_channels:mode%3!=0,hashed:mode%3==2,closed_page:bit'(mode/3),
          bounded:mode<12,half_queue:bit'(mode/6),trcd:8'd4,interval:8'd128,banks:8};
    req_valid=0; restart=0; finished=0; inject=0; block_sink=0; req='0;
    if(USE_UVM) wait(run);
    invalid_configs();
    repeat(3) @(negedge clk);
    rng=32'(seed); stimulus=32'(seed); rst_n=1;
    if(cfg_error) $fatal(1,"C21_VALID_CONFIG");
    conflict();
    directed();
    inject=1;
    if(work==1) sweep();
    mixture();
    repeat(260) @(negedge clk);
    check_bus.report();
    if(check_bus.starts!=4 || check_bus.errors!=5 ||
       check_bus.max_live!=(cfg.half_queue ? 4 : 8)) $fatal(1,"C21_SCENARIOS");
    $display("C21_PASS mode=%0d seed=%0d work=%0d stalls=%0d",mode,seed,work,stall_cycles);
    finished=1;
    if(!USE_UVM) $finish;
  end
endmodule
