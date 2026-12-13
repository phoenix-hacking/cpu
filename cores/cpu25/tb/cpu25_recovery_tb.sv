`timescale 1ns/1ps
// Model a firmware agent polling a blocked channel. Reset and state-loss
// are distinct events. Only the latter destroys the duplicate ledger.
module cpu25_recovery_tb;
  bit clk,rst_n,offer,take;
  always #5 clk=~clk;
  logic ready,valid;
  logic [31:0] word_out,csr;
  logic [7:0] index;
  cpu25_pkg::control_t control;
  cpu25_pkg::health_t health[6];
  int effects,cycles;
  cpu25_d2d_link #(.W(32),.DEPTH(2),.LATENCY(1)) dut(
    .clk,.rst_n,.control_i(control),.valid_i(offer),.ready_o(ready),.data_i(32'h9f122ec1),
    .valid_o(valid),.ready_i(take),.data_o(word_out),.health_o(health[0]));
  for(genvar n=1;n<6;n++) assign health[n]='0;
  cpu25_telemetry regs(.index_i(index),.health_i(health),.tiers_i('0),
    .fault_i(health[0].poison),.generation_i('0),.data_o(csr));
  always @(posedge clk) begin
    cycles++;
    if(cycles>20000) $fatal(1,"RECOVERY_WATCHDOG");
    if(!rst_n) effects=0;
    else if(valid && take) begin
      if(word_out!==32'h9f122ec1 || effects!=0) $fatal(1,"REPEATED_EFFECT");
      effects++;
    end
  end
  task automatic edge_sample();
    @(negedge clk);
  endtask
  task automatic check_reg(input logic [7:0] address,input logic [31:0] want);
    index=address;#1;
    if(csr!==want) $fatal(1,"REGISTER addr=%h got=%h want=%h",address,csr,want);
  endtask
  task automatic cold();
    rst_n=0;control='0;take=0;offer=0;repeat(3) edge_sample();
    rst_n=1;repeat(4) edge_sample();check_reg(8'h10,3);
  endtask
  initial begin
    for(int side=1;side<=3;side++) for(int accepted=0;accepted<2;accepted++)
    for(int lost=0;lost<2;lost++) for(int phase=0;phase<2;phase++) begin
      cold();control.drop_ack=1;offer=1;edge_sample();offer=0;
      // Reset before launch, or after receipt but before consumption.
      if(accepted!=0) repeat(2) edge_sample();
      if(valid!=accepted[0]) $fatal(1,"RESET_POINT");
      control.reset_tx=side[0];control.reset_rx=side[1];
      control.lost_state=lost[0] && phase==0;
      repeat(3) edge_sample();
      if(ready || (phase==0 && lost==1)!=health[0].poison) $fatal(1,"RESET_STATE");
      control='0;repeat(2) edge_sample();
      // A second event during training must be handled even without
      // a data cycle in between. No slot or ACK may be required.
      if(phase!=0) begin
        control.reset_tx=side[1];control.reset_rx=side[0];control.lost_state=lost[0];
        edge_sample();control='0;
      end
      if(lost==0) begin
        check_reg(8'h10,8*(1+phase));check_reg(8'h18,1+phase);
        repeat(2+phase*2) edge_sample();
        if(!ready || health[0].poison) $fatal(1,"TRAIN_LENGTH");
        take=1;
        repeat(28) edge_sample();
        if(effects!=1) $fatal(1,"MISSING_EFFECT");
        check_reg(8'h10,8*(1+phase)+3);check_reg(8'h12,1);check_reg(8'h16,accepted);
      end else begin
        take=1;offer=1;
        repeat(28) begin
          edge_sample();
          if(ready || valid || !health[0].poison || effects!=0) $fatal(1,"LOST_LEDGER");
        end
        check_reg(3,32'h80000000);check_reg(8'h12,0);
      end
      check_reg(8'h11,1);
      $display("CELL V006.reset.%0d.%0d.%0d.%0d",side,accepted,lost,phase);
    end
    cold();
    for(int n=1;n<=255;n++) begin
      control.reset_rx=1;edge_sample();
      control.reset_rx=0;repeat(5) edge_sample();
      check_reg(8'h10,8*n+3);check_reg(8'h18,n);
    end
    control.reset_tx=1;edge_sample();control='0;repeat(8) edge_sample();
    check_reg(8'h10,8*255+6);check_reg(8'h18,255);
    $display("CELL V008.epoch");
    cold();edge_sample();control.reset_tx=1;
    repeat(1023) edge_sample();
    if(health[0].poison || ready) $fatal(1,"EARLY_TIMEOUT");
    edge_sample();check_reg(3,32'h80000000);
    control='0;repeat(8) edge_sample();check_reg(8'h10,14);check_reg(8'h18,1);
    $display("CELL V008.outage");
    $display("RECOVERY_PASS cases=24 epoch=255 timeout=1024");
    $finish;
  end
endmodule
