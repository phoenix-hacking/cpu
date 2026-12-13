`timescale 1ns/1ps
// A queued line and a request stalled on the receive bus share a low
// tag. Only the handshake is allowed to consume, cancel or claim it.
module cpu21_smp_claim_tb;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n,available,accept,commit;
  msg_t incoming,job;
  logic can_take,done,failed,valid,reply;
  cpu21_pkg::req_t req;
  cpu21_pkg::rsp_t rsp;
  int ticks;
  always @(posedge clk) begin
    reply<=rst_n && valid;
    rsp<='0;
    if(valid) rsp.key<=req.key;
    ticks++;
    if(ticks>2000 || failed) $fatal(1,"G21_CLAIM_TIMEOUT");
  end
  logic idle;
  cpu21_mesh_pkg::pmu_t pmu;
  cpu21_mesh_pkg::line_t old;
  always #5 clk=~clk;
  cpu21_smp_full_bank dut(.clk_i(clk),.rst_ni(rst_n),.rotate_i(1'b0),.adaptive_i(1'b1),
    .home_i(4'd0),.free_i(available),.accept_i(accept),.commit_i(commit),
    .incoming_i(incoming),.job_i(job),.merged_i('0),.available_o(can_take),
    .done_o(done),.fault_o(failed),.mem_valid_o(valid),.mem_ready_i(1'b1),.mem_req_o(req),
    .mem_reply_i(reply),.mem_rsp_i(rsp),
    .old_o(old),.idle_o(idle),.pmu_o(pmu));
  task automatic step(bit unlocked,take,publish);
    if(rst_n && ((take && !can_take) || (publish && !done))) $fatal(1,"G21_CLAIM_PHASE");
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
      if(mode==0) begin
        step(1,0,0);
        while(!can_take) step(1,0,0);
      end
      step(1,1,0);
      job=incoming;
      while(!done) step(0,0,0);
      step(0,0,1);
      while(!idle) step(1,0,0);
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
