`timescale 1ns/1ps
module cpu26_records_tb;
  import cpu26_pkg::*;
  bit clk,rst_n,push,clear;
  bit [1:0] reader;
  report_t msg;
  logic [63:0] word;
  logic [3:0] irq;
  always #5 clk=~clk;
  cpu26_telemetry dut(.clk,.rst_n,.valid_i(push),.report_i(msg),.reader_i(reader),
                      .clear_i(clear),.log_o(word),.irq_o(irq));
  task automatic tick; @(negedge clk);endtask
  initial begin
    bit [191:0] hits;
    int cells_seen;
    cells_seen=0;
    for(int source=0;source<4;source++) for(int observer=0;observer<4;observer++)
      for(int severe=0;severe<2;severe++) for(int ack=0;ack<2;ack++)
        for(int prior=254;prior<=256;prior++) begin
          bit replaces;
          bit [63:0] expected;
          rst_n=0;clear=0;push=0;tick();rst_n=1;
          msg='{CORRECTED,2'(source),20'hca55e,8'h91,16'h25};
          reader=2'(observer);push=1;repeat(prior) tick();
          if(observer!=source && word!=0) $fatal(1,"CROSS_READ");
          clear=ack[0];msg.status=severe!=0 ? POISON : CORRECTED;
          msg.ticket=16'hbeef;msg.device=2;msg.address=3;tick();push=0;clear=0;
          if(observer!=source && word!=0) $fatal(1,"OTHER_CLEAR");
          reader=2'(source);#1;
          replaces=ack!=0 && observer==source;
          expected=1;
          expected[61:60]=2'(source);
          expected[59:44]=replaces ? 16'hbeef : 16'h25;
          expected[43:36]=replaces ? 8'h02 : 8'h91;
          expected[35:16]=replaces ? 3 : 20'hca55e;
          expected[15:8]=replaces ? 1 : 255;
          expected[7:5]=replaces && severe!=0 ? POISON : CORRECTED;
          expected[3]=severe[0];expected[2]=!replaces && prior>=255;expected[1]=!replaces;
          if(word!==expected || irq!=(4'b1<<source)) $fatal(1,"LOG_MATRIX");
          hits[(((source*4+observer)*2+severe)*2+ack)*3+prior-254]=1;
          cells_seen++;
        end
    $display("CROSS log %h",hits);
    $display("LOG_MATRIX_PASS cells=%0d",cells_seen);
    $finish;
  end
endmodule
