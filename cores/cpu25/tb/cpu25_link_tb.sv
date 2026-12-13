`timescale 1ns/1ps
module cpu25_link_tb #(parameter int W=64, WIDTH=128, LATENCY=3, DEPTH=4);
  localparam int BITS=W+72;
  bit clk,rst_n,valid,take;
  always #5 clk=~clk;
  logic ready,out_valid;
  logic [W-1:0] payload,result;
  cpu25_pkg::control_t ctrl;
  cpu25_pkg::health_t status;
  int sent,received,frames,acks,wire_bits,ticks,latency[$],stamp[8192];
  bit [W-1:0] ledger[8192];
  cpu25_d2d_link #(.W(W),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) dut(
    .clk,.rst_n,.control_i(ctrl),.valid_i(valid),.ready_o(ready),.data_i(payload),
    .valid_o(out_valid),.ready_i(take),.data_o(result),.health_o(status));

  // Polynomial long division of an entire codeword, including its CRC.
  function automatic bit residue_ok(bit [BITS-1:0] x);
    x[BITS-1-:16]^=16'hffff;
    for(int i=BITS-1;i>=16;i--) if(x[i]) x[i-:17]^=17'h11021;
    return x[15:0]==0;
  endfunction
  always @(posedge clk) begin
    if(!rst_n) begin
      sent=0;received=0;frames=0;acks=0;wire_bits=0;ticks=0;latency.delete();
    end else begin
      ticks++;
      if(ticks>500000) $fatal(1,"WATCHDOG");
      if(valid && ready) begin ledger[sent]=payload;stamp[sent]=ticks;sent++;end
      if(dut.launch) begin
        frames++;wire_bits+=BITS;
        if(residue_ok(dut.tx)==ctrl.flip) $fatal(1,"CRC_ORACLE");
        if(!ctrl.flip && (dut.tx.number>=sent || dut.tx.payload!=ledger[dut.tx.number]))
          $fatal(1,"REPLAY_BYTES");
      end
      if(dut.send_ack) begin acks++;wire_bits+=56;end
      if(out_valid && take) begin
        if(received>=sent || result!==ledger[received]) $fatal(1,"ONCE_ONLY");
        latency.push_back(ticks-stamp[received]);received++;
      end
    end
  end
  task automatic step();
    @(negedge clk);
    if(rst_n && (status.admitted!=sent || status.delivered!=received ||
       status.frames!=frames || status.acks!=acks || status.wire_bits!=wire_bits))
      $fatal(1,"ACCOUNTING");
  endtask
  task automatic cold();
    ctrl='0;rst_n=0;valid=0;take=1;
    repeat(4) step();
    rst_n=1;repeat(4) step();
    if(!status.up || !status.empty || status.epoch!=0 || status.poison) $fatal(1,"TRAIN");
  endtask
  task automatic send_one();
    while(!ready) step();
    payload=W'(64'hf0123456abcdef00 ^ (64'(sent)*64'h92737));valid=1;
    step();valid=0;
  endtask
  task automatic drain();
    while(!status.empty) begin
      step();
      if(status.poison) $fatal(1,"UNEXPECTED_FAULT");
    end
    if(received!=sent || status.frames!=status.resent+sent) $fatal(1,"UNFINISHED");
  endtask
  task automatic damage();
    int prior;
    for(int b=0;b<=BITS;b++) begin
      prior=received;
      send_one();
      ctrl.bad_length=b==BITS;ctrl.flip=b<BITS;ctrl.bit_index=10'(b);
      step();ctrl='0;
      repeat(LATENCY) step();
      if(status.crc_errors!=b+1 || received!=prior || out_valid) $fatal(1,"EARLY_CORRUPT");
      drain();
      $display("CELL V001.%0d.%0d",W,b);
    end
    send_one();ctrl.bad_ack=1;
    while(status.bad_acks==0) step();
    ctrl='0;drain();
    if(status.duplicate!=1) $fatal(1,"ACK_REPLAY");
  endtask
  // A codeword difference divisible by the generator has zero syndrome.
  // Check this limit inside the payload, and flip all 56 ACK bits against
  // the actual receiver CRC function and independent polynomial division.
  task automatic crc_limits();
    bit [BITS-1:0] a,b;
    bit [55:0] ack,corrupt,x;
    a={8'h15,32'h2ab1002a,16'(W),W'(64'he0a5400048bdcdef),16'h0000};
    a[15:0]=dut.crc16(a[BITS-1:16],BITS-16);
    b=a ^ (BITS'(17'h11021)<<16);
    if(!residue_ok(a) || !residue_ok(b) || b[W+15:16]==a[W+15:16] ||
       dut.crc16(b[BITS-1:16],BITS-16)!=b[15:0]) $fatal(1,"CRC_LIMIT");
    ack={8'h9c,32'h789abcd1,16'b0};
    ack[15:0]=dut.crc16((BITS-16)'(ack[55:16]),40);
    for(int n=0;n<=56;n++) begin
      corrupt=ack;
      if(n<56) corrupt[n]=~corrupt[n];
      x=corrupt;x[55:40]^=16'hffff;
      for(int i=55;i>=16;i--) if(x[i]) x[i-:17]^=17'h11021;
      if((x[15:0]==0)!=(n==56) ||
          (dut.crc16((BITS-16)'(corrupt[55:16]),40)==corrupt[15:0])!=(n==56))
        $fatal(1,"ACK_SYNDROME");
    end
    $display("CELL V001.limit.%0d",W);
    $display("ACK_CRC payload=%0d flips=56 collision=1",W);
  endtask
  task automatic reordering();
    int count;
    // Save a valid copy of the first frame. Later IDs reach the receiver
    // first and are discarded. Resend that copy after three index wraps.
    cold();ctrl.hold_frame=1;send_one();step();ctrl='0;
    for(int i=1;i<DEPTH;i++) send_one();
    if(status.peak!=DEPTH || ready) $fatal(1,"WINDOW_FULL");
    drain();
    while(sent<48) begin
      ctrl.hold_ack=1;
      send_one();
      while(received!=sent) step();
      ctrl.hold_ack=0;
      for(int k=1;k<DEPTH;k++) send_one();
      drain();
      ctrl.release_ack=1;step();ctrl='0;
    end
    count=received;
    ctrl.release_frame=1;step();ctrl='0;drain();
    if(received!=count || status.duplicate==0 || sent!=48) $fatal(1,"INDEX_ALIAS");
    $display("CELL V003.%0d.%0d",W,DEPTH);
    for(int burst=1;burst<=3;burst++) begin
      cold();ctrl.drop=1;send_one();
      while(frames<burst) step();
      ctrl.drop=0;drain();
      if(status.resent!=burst || received!=1) $fatal(1,"BURST");
      $display("CELL V004.%0d.%0d",W,burst);
    end
  endtask
  task automatic recovery();
    for(int side=1;side<=3;side++) for(int accepted=0;accepted<2;accepted++) begin
      cold();take=0;ctrl.hold_ack=1;
      send_one();ctrl.hold_frame=1;step();ctrl.hold_frame=0;
      if(accepted!=0) begin
        ctrl.release_frame=1;step();ctrl.release_frame=0;
        if(!out_valid) $fatal(1,"RESET_SETUP");
      end
      ctrl.reset_tx=side[0];ctrl.reset_rx=side[1];repeat(3) step();
      if(status.up || status.retrains!=1 || status.epoch!=1 || ready) $fatal(1,"RESET_SIDE");
      ctrl='0;repeat(4) step();
      if(!status.up) $fatal(1,"RETRAIN");
      ctrl.release_frame=1;ctrl.release_ack=1;step();ctrl='0;
      if(status.crc_errors!=1 || status.bad_acks!=1) $fatal(1,"OLD_EPOCH");
      take=1;drain();
      if(received!=1 || status.duplicate!=accepted) $fatal(1,"WARM_EFFECT");
      $display("CELL V006.%0d.%0d",side,accepted);
      $display("CELL V008.%0d.%0d",side,accepted);
    end
    for(int mode=0;mode<5;mode++) begin
      cold();take=0;
      ctrl.drop=mode==0;ctrl.flip=mode==1;ctrl.drop_ack=mode==2;
      send_one();step();
      if(mode==3) ctrl.lost_state=1;
      if(mode==4) ctrl.reset_tx=1;
      while(!status.poison && ticks<1200) step();
      if(!status.poison || (mode<3 && frames!=4)) $fatal(1,"TERMINAL");
      ctrl='0;take=1;
      repeat(24) begin
        step();
        if(!status.poison || ready || status.up || received!=0) $fatal(1,"POISON_HOLD");
      end
      $display("CELL V005.link.%0d",mode);
    end
  endtask
  task automatic throughput();
    for(int mode=0;mode<3;mode++) begin
      int start_cycle;
      cold();start_cycle=ticks;
      while(sent<512) begin
        take=mode==0 || ticks%7!=0;
        ctrl.drop=mode==2 && (frames%37==12);
        if(ready) send_one();else step();
      end
      ctrl='0;take=1;drain();latency.sort();
      if(status.peak!=DEPTH || (mode==2 && status.resent==0)) $fatal(1,"LOAD");
      $display("CELL V011.%0d.%0d.%0d.%0d.%0d",W,WIDTH,LATENCY,DEPTH,mode);
      $display("PROFILE25 payload=%0d width=%0d flight=%0d depth=%0d mix=%0d cycles=%0d useful=%0d wire=%0d frames=%0d retry=%0d busy=%0d p95=%0d p99=%0d",
        W,WIDTH,LATENCY,DEPTH,mode,ticks-start_cycle,received*W,wire_bits,frames,status.resent,status.busy,latency[486],latency[506]);
    end
  endtask
  initial begin
    cold();crc_limits();damage();reordering();recovery();throughput();
    $display("LINK_PASS payload=%0d protected=%0d",W,BITS);
    $finish;
  end
endmodule
