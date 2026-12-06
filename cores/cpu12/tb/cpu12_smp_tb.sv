`define CPU12_SMP_BENCH
`timescale 1ns/1ps
module cpu12_smp_tb;
  cpu11_smp_tb #(.STAGE(12),.WIDTH(4),.ENTRIES(16),.EXTERNAL_FINISH(1)) campaign();
  logic[1:0] drained;
  logic[63:0] checks[2],allocations[2],releases[2],dispatches[2],commits[2],retires[2];
  logic[63:0] interrupts[2],fences[2],queue_flushes[2],requests[2],responses[2],killed[2];
  for(genvar h=0;h<2;h++)begin: frontends
    cpu12_frontend_owner_monitor #(.HART(h)) ledger(
      .clk_i(campaign.clk),.rst_ni(campaign.rst_n&&!campaign.hart_reset[h]),
      .events_i(campaign.stage_12.dut.front_event_o[h]),
      .retire_i(campaign.retired_values[h]),.retire_token_i(campaign.retired_tokens[h]),.drained_o(drained[h]),
      .checks_o(checks[h]),.allocations_o(allocations[h]),.releases_o(releases[h]),.dispatches_o(dispatches[h]),
      .commits_o(commits[h]),.retires_o(retires[h]),.interrupts_o(interrupts[h]),.fences_o(fences[h]),
      .queue_flushes_o(queue_flushes[h]),.requests_o(requests[h]),.responses_o(responses[h]),.killed_o(killed[h]));
  end
  initial begin : finish_after_frontend_drain
    int wait_cycles;
    wait(campaign.finished);@(negedge campaign.clk);#1;
    wait_cycles=0;
    while(drained!=2'b11&&wait_cycles<4096)begin @(negedge campaign.clk);wait_cycles++;end
    assert(drained==2'b11&&campaign.halted==2'b11)else $fatal(1,"CPU12_SMP_FRONT_DRAIN timeout=%0d",wait_cycles);
    frontends[0].ledger.check_final();frontends[1].ledger.check_final();
    assert(interrupts[0]==0&&interrupts[1]==1&&queue_flushes[1]>0)else $fatal(1,"CPU12_SMP_FRONT_IRQ_NONVACUITY");
    assert(fences[0]>0&&fences[1]>0&&allocations[0]>0&&allocations[1]>0&&commits[0]>0&&commits[1]>0)
      else $fatal(1,"CPU12_SMP_FRONT_NONVACUITY");
    $display("CPU12_FTQ_SMP_PASS harts=2 irq=%0d queue_only_flushes=%0d fences=%0d allocations=%0d releases=%0d dispatches=%0d commits=%0d retirements=%0d requests=%0d responses=%0d killed=%0d checks=%0d drained_harts=2 drain_cycles=%0d",interrupts[0]+interrupts[1],queue_flushes[0]+queue_flushes[1],fences[0]+fences[1],allocations[0]+allocations[1],releases[0]+releases[1],dispatches[0]+dispatches[1],commits[0]+commits[1],retires[0]+retires[1],requests[0]+requests[1],responses[0]+responses[1],killed[0]+killed[1],checks[0]+checks[1],wait_cycles);
    $finish;
  end
endmodule
