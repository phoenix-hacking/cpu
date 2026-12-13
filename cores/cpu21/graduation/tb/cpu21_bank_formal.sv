`timescale 1ns/1ps
// Check a symbolic step of the actual bank, including arbitrary metadata,
// input stalls and replacement decisions. Home identity is a fixed wire.
module cpu21_bank_formal(
  input logic clk,rst_n,adaptive,free,take,commit,ready,reply,rotate,
  input cpu21_smp_net_pkg::msg_t incoming,job,
  input cpu21_mesh_pkg::line_t merged,
  input cpu21_pkg::rsp_t rsp,
  output logic bad,evict,wait_write,fetch,wait_read,held
);
  // A coherent grant can only commit a completed demand. Policy is strapped
  // separately to 0 and 1 by the proof driver for the entire trace.
  logic valid,available,done,fault,idle;
  cpu21_pkg::req_t req,prev;
  cpu21_mesh_pkg::line_t prior_line,line;
  logic p_valid,p_ready,p_done,p_commit,p_reset,p_reply,p_spec,p_wait_wr,p_wait_rd,p_wrong;
  cpu21_smp_full_bank dut(.clk_i(clk),.rst_ni(rst_n),.rotate_i(rotate),.adaptive_i(adaptive),
    .home_i(4'd7),.free_i(free),.accept_i(take),.commit_i(commit && done),.incoming_i(incoming),
    .job_i(job),.merged_i(merged),.available_o(available),.done_o(done),.fault_o(fault),
    .mem_valid_o(valid),.mem_ready_i(ready),.mem_req_o(req),.mem_reply_i(reply),
    .mem_rsp_i(rsp),.old_o(line),.idle_o(idle),.pmu_o());
  // phase_t encodes WAIT_WB, WAIT_RD and INSTALL as 3, 5 and 7.
  assign evict=valid && req.write;
  assign wait_write=dut.phase==3'd3;
  assign fetch=valid && !req.write;
  assign wait_read=dut.phase==3'd5;
  assign held=done;
  always_ff @(posedge clk) begin
    prev<=req;prior_line<=line;p_valid<=valid;p_ready<=ready;
    p_done<=done;p_commit<=commit;p_reset<=!rst_n;p_reply<=reply;
    p_wait_wr<=wait_write;p_wait_rd<=wait_read;p_spec<=dut.speculative;
    p_wrong<=reply && (!(wait_write || wait_read) || rsp.key!=req.key || rsp.error);
  end
  always_comb begin
    if(p_reset) bad=!available || done || valid || fault;
    else begin
      bad=(p_wrong && !fault) ||
          (p_valid && p_ready && !(prev.write ? wait_write : wait_read)) ||
          (p_wait_wr && !(p_reply ? fetch : wait_write)) ||
          (p_wait_rd && !(p_reply ? (p_spec ? dut.phase==3'd7 : done) : wait_read)) ||
          (p_done && !p_commit && (!done || line!=prior_line)) ||
          (p_done && p_commit && !available);
      // An unsolicited reply is an interface error and must raise fault.
      if(p_valid && !p_ready && !p_reply && (!valid || req!=prev)) bad=1;
      if((p_wait_wr || p_wait_rd) && !p_reply && req.key!=prev.key) bad=1;
    end
  end
endmodule
