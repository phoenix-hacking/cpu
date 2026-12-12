`timescale 1ns/1ps
module cpu15_guard_miter_tb;
  import cpu05_pkg::*;
  logic clk, cold, warm, busy, idle, offer, rsp, take, ack;
  mem_req_t core_req;
  mem_rsp_t physical_rsp;
  typedef struct packed {
    logic recycle, stop, rst_n, quiet, done, core_req_ready, core_rsp_valid, req_valid, rsp_ready, live, exhausted;
    logic [63:0] accepted,completed,stale,resets,recycles;
    logic [16:0] tags;
    mem_req_t req_record;
    mem_rsp_t rsp_record;
  } observation_t;
  observation_t old_guard,new_guard;
  int checked=0;
  always #5 clk=~clk;
`define PORTS(o) \
.clk_i(clk),.cold_rst_ni(cold),.quiesce_i(1'b0),.warm_reset_i(warm),.occupied_i(busy), \
.external_coherent_idle_i(idle),.recycle_request_o(o.recycle),.recycle_ack_i(ack), \
.admission_stop_o(o.stop),.local_rst_no(o.rst_n),.quiescent_o(o.quiet),.reset_done_o(o.done), \
.core_req_valid_i(offer),.core_req_ready_o(o.core_req_ready),.core_req_i(core_req), \
.core_rsp_valid_o(o.core_rsp_valid),.core_rsp_ready_i(take),.core_rsp_o(o.rsp_record), \
.req_valid_o(o.req_valid),.req_ready_i(1'b1),.req_o(o.req_record),.rsp_valid_i(rsp), \
.rsp_ready_o(o.rsp_ready),.rsp_i(physical_rsp),.outstanding_o(o.live),.tag_exhausted_o(o.exhausted), \
.accepted_o(o.accepted),.completed_o(o.completed),.stale_o(o.stale),.warm_resets_o(o.resets), \
.recycles_o(o.recycles),.allocated_tags_o(o.tags)
cpu15_runahead_guard #(.OCCUPIED(1),.MAX_TAGS(4),.SLOTS(2)) baseline(`PORTS(old_guard));
cpu15_policy_warm_epoch_guard #(.OCCUPIED(1),.MAX_TAGS(4),.SLOTS(2)) candidate(`PORTS(new_guard));
`undef PORTS
  task automatic tick();
    @(posedge clk); @(negedge clk); #1;
    if(!(new_guard===old_guard))
      $fatal(1,"CPU15_GUARD_COMPAT_DIFF accepted=%0d epoch=%0d step=%0d",old_guard.accepted,old_guard.resets,checked);
    checked++;
  endtask
  initial begin
    logic [15:0] tag;
    clk=0;cold=0;warm=0;busy=0;idle=1;offer=0;rsp=0;take=1;ack=0;
    core_req='0;physical_rsp='0;
    repeat (3)tick();
    cold=1;tick();
    for(int e=0;e<24;e++)begin
      core_req.id=16'(e+64);
      core_req.addr=64'h80000000+64'(e*8);
      offer=1;idle=0;busy=1;#1;
      if(!old_guard.req_valid)$fatal(1,"CPU15_GUARD_COMPAT_OFFER");
      tag=old_guard.req_record.id;
      tick();offer=0;
      warm=1;tick();warm=0;
      repeat((e%5)+1)begin tick();if(!old_guard.live||!old_guard.rst_n)$fatal(1,"CPU15_GUARD_COMPAT_HELD_OWNER");end
      rsp=1;take=0;physical_rsp.id=tag;physical_rsp.rdata=64'(e+19);
      repeat((e%3)+1)tick();
      take=1;tick();rsp=0;busy=0;
      rsp=1;tick();rsp=0;idle=1;
      if(old_guard.exhausted)begin
        #1;if(!old_guard.recycle)$fatal(1,"CPU15_GUARD_COMPAT_BARRIER");
        ack=1;tick();ack=0;
      end
      for(int w=0;w<12&&!old_guard.done;w++)tick();
      if(!old_guard.done||old_guard.resets!=64'(e+1)||old_guard.live)$fatal(1,"CPU15_GUARD_COMPAT_WARM");
      repeat(3)tick();
    end
    if(old_guard.accepted!=24||old_guard.completed!=24||old_guard.stale!=24||old_guard.recycles!=6)
      $fatal(1,"CPU15_GUARD_COMPAT_INVENTORY");
    $display("CPU15_GUARD_COMPAT_PASS cycles=%0d resets=%0d recycle=%0d stale=%0d",checked,old_guard.resets,old_guard.recycles,old_guard.stale);
    $finish;
  end
endmodule
