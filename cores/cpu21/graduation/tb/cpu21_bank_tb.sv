`timescale 1ns/1ps
// Stress full tags and dirty victims without help from a directory
// mirror. Each page uses the same low tag and home.
module cpu21_bank_tb;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n,send,commit,ready,reply;
  always #1 clk=~clk;
  logic available,done,failed,idle,valid;
  msg_t incoming,job;
  cpu21_pkg::req_t request;
  cpu21_pkg::rsp_t response;
  cpu21_mesh_pkg::line_t old_line,merged,ram[16],model[16];
  cpu21_mesh_pkg::pmu_t pmu;
  int ticks,issued,evicted,stalls;
  cpu21_smp_full_bank dut(.clk_i(clk),.rst_ni(rst_n),.rotate_i(1'b0),.adaptive_i(1'b0),.home_i(4'd7),
    .free_i(available),.accept_i(send),.commit_i(commit),.incoming_i(incoming),.job_i(job),.merged_i(merged),
    .available_o(available),.done_o(done),.fault_o(failed),.mem_valid_o(valid),.mem_ready_i(ready),
    .mem_req_o(request),.mem_reply_i(reply),.mem_rsp_i(response),.old_o(old_line),.idle_o(idle),.pmu_o(pmu));
  always @(posedge clk) begin ticks++;if(ticks>20000) $fatal(1,"B21_TIMEOUT");end
  task automatic access(int page,bit write_op,bit inject);
    cpu21_pkg::req_t saved;
    if(!available || !idle || failed) $fatal(1,"B21_START");
    incoming='0;incoming.hdr.kind=write_op ? WRITE : READ;
    incoming.data[0][35:24]=12'(page);incoming.data[0][11:8]=4'd3;
    incoming.data[0][20]=write_op;
    send=1;@(negedge clk);send=0;job=incoming;incoming='1;
    while(!done) begin
      if(available || failed) $fatal(1,"B21_LOCK");
      if(valid) begin
        int index;
        saved=request;index=int'(saved.addr[23:12]);
        repeat(1+issued%7) begin
          @(negedge clk);stalls++;
          if(!valid || saved!==request || done) $fatal(1,"B21_HELD");
        end
        if(index>=16 || saved.addr[31:24]!=8'h80 || saved.addr[11:0]!=12'h370 ||
           saved.len!=16 || saved.mask!='1 || saved.key.hart!=7 ||
           {saved.key.generation,saved.key.tid}!=24'(issued)) $fatal(1,"B21_ROUTE");
        if(saved.write) begin
          if(index==page || saved.data!==model[index]) $fatal(1,"B21_DIRTY");
          ram[index]=saved.data;evicted++;
        end else if(index!=page) $fatal(1,"B21_REFILL");
        ready=1;issued++;@(negedge clk);ready=0;
        repeat(3+issued%5) begin
          if(valid || done || available) $fatal(1,"B21_EARLY");
          @(negedge clk);
        end
        response='0;response.key=saved.key;
        if(!saved.write) response.data=ram[index];
        if(inject) response.key.tid^=1;
        reply=1;@(negedge clk);reply=0;
        if(inject) begin
          if(!failed) $fatal(1,"B21_WRONG_KEY");
          return;
        end
      end else @(negedge clk);
    end
    if(old_line!==model[page]) $fatal(1,"B21_ALIAS");
    merged=write_op ? ~old_line : old_line;
    if(write_op) model[page]=merged;
    repeat(4) begin
      @(negedge clk);
      if(!done || available || valid) $fatal(1,"B21_GRANT");
    end
    commit=1;@(negedge clk);commit=0;
  endtask
  initial begin
    for(int i=0;i<16;i++) begin
      model[i]={4{32'h21ab0000+32'(i)}};ram[i]=model[i];
    end
    repeat(3) @(negedge clk);rst_n=1;
    for(int k=0;k<16;k++) access(k,1,0);
    for(int k=0;k<16;k++) access(k,0,0);
    if(evicted!=16 || pmu.writebacks!=16 || pmu.accesses!=32 || issued!=48)
      $fatal(1,"B21_ACCOUNTING");
    for(int k=0;k<16;k++) if(ram[k]!=model[k]) $fatal(1,"B21_PERSISTENCE");
    access(0,0,1);
    $display("B21_PASS accesses=32 dirty=%0d requests=%0d stalls=%0d wrong_key=1",evicted,issued,stalls);
    $finish;
  end
endmodule
