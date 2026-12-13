`timescale 1ns/1ps
// A queued line and a request stalled on the receive bus share a low
// tag. Only the handshake is allowed to consume, cancel or claim it.
module cpu20_claim_tb;
  import cpu20_net_pkg::*;
  bit clk,rst_n,available,accept,commit;
  msg_t incoming,job;
  logic [15:0] word;
  logic idle;
  cpu20_pkg::pmu_t pmu;
  cpu20_pkg::line_t old;
  always #5 clk=~clk;
  cpu20_full_bank dut(.clk_i(clk),.rst_ni(rst_n),.rotate_i(1'b0),.adaptive_i(1'b1),
    .home_i(4'd0),.free_i(available),.accept_i(accept),.commit_i(commit),
    .incoming_i(incoming),.job_i(job),.merged_i('0),.ram_i('0),
    .word_o(word),.old_o(old),.idle_o(idle),.pmu_o(pmu));
  task automatic step(bit unlocked,take,publish);
    available=unlocked;accept=take;commit=publish;
    @(negedge clk);
  endtask
  initial begin
    for(int tag=0;tag<=7;tag+=7) for(int mode=0;mode<4;mode++) begin
      rst_n=0;incoming='0;job='0;step(0,0,0);
      rst_n=1;incoming.hdr.kind=READ;incoming.data[0][11:8]=4'(tag);
      step(1,1,0);
      job=incoming;
      if(idle || pmu.issued!=1) $fatal(1,"G20_CLAIM_SETUP");
      incoming.data[0][11:8]=4'(tag+1);
      incoming.hdr.kind=mode==2 ? WALK : READ;
      incoming.data[0][35:24]=12'(mode==3);
      repeat(8) begin
        step(0,0,0);
        if(idle || pmu.canceled!=0 || pmu.late!=0 || pmu.installed!=0) $fatal(1,"G20_CLAIM_HELD");
      end
      step(0,0,1);
      step(0,0,0);
      if(mode==0) step(1,0,0);
      step(1,1,0);
      job=incoming;
      step(0,0,1);
      repeat(3) step(1,0,0);
      if(!idle || pmu.accesses!=2 || pmu.hits!=32'(mode==0) || pmu.useful!=32'(mode==0) ||
         pmu.late!=32'(mode==1) || pmu.canceled!=32'(mode>=2) ||
         pmu.issued!=pmu.installed+pmu.late+pmu.canceled)
        $fatal(1,"G20_CLAIM_RESULT");
      $display("G20_CLAIM tag=%0d mode=%0d useful=%0d late=%0d canceled=%0d",
               tag,mode,pmu.useful,pmu.late,pmu.canceled);
    end
    $finish;
  end
endmodule
