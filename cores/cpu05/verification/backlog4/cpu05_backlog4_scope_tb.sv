`timescale 1ns/1ps
module cpu05_backlog4_scope_tb;
  /* verilator lint_off BLKSEQ */
  cpu05_backlog4_core_tb workload();
  int checks;
  bit corrupt;
  initial begin checks=0;corrupt=$test$plusargs("CORRUPT_SCOPE");end
  // Observe the actual decoded core-to-MMU invalidation handshake. The core
  // suite checks architectural retirement, and the MMU suite checks the busy
  // cancellation behavior; this assertion verifies their production wiring.
  always @(posedge workload.clk)begin
    if(workload.rst_n&&workload.case_active&&workload.suite==4&&
       workload.dut.engine.pc==workload.target_pc&&int'(workload.dut.engine.state)==7)begin
      bit observed_flush;int scope;
      observed_flush=workload.dut.engine.mmu_flush;if(corrupt)observed_flush=0;
      scope=int'(workload.dut.engine.decoded0[19:15]!=0)+2*int'(workload.dut.engine.decoded0[24:20]!=0);
      if(!observed_flush||(workload.dut.engine.decoded0&32'hfe007fff)!=32'h12000073)
        $fatal(1,"CPU05_B4_SCOPE_HANDSHAKE legal encoded scope did not invalidate MMU");
      checks++;$display("B4_SCOPE_FLUSH scope=%0d mode=%0d",scope,workload.csrs.privilege);
      if(checks==8)$display("CPU05_B4_SCOPE_PASS checks=8");
    end
  end
endmodule
