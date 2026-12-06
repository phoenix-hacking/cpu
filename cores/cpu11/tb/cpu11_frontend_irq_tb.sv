`timescale 1ns/1ps
// Narrow boundary test for the registered service-retirement / backend-empty
// crossing. Expected mepc is derived solely from the driven retirement prefix.
module cpu11_frontend_irq_tb;
  import cpu05_pkg::*;import cpu08_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000;
  logic clk;initial clk=0;always #5 clk=~clk;
  logic rst_n,irq_pending,empty,fetch_valid,rsp_ready;
  logic[1:0] dispatch_valid,dispatch_ready;
  cpu11_pkg::fetch_req_t fetch_req;
  csr_state_t csr;uop_t dispatch[2];retire_t retired[2];allocation_t allocated[2];
  issue_t issued[FU_COUNT];result_t result_value[FU_COUNT];
  cpu07_pkg::predictor_debug_t predictor_debug;
  logic[63:0] fetches,pairs,discards,flushes;
  int checks,irq_cases,retirement_overlap,committed_fallback;
  bit[2:0] prefix_seen;
  cpu11_frontend dut(.clk_i(clk),.rst_ni(rst_n),.csr_state_i(csr),
    .irq_pending_i(irq_pending),.wake_i(1'b0),.sleep_i(1'b0),.irq_cause_i(64'd3),
    .prediction_enable_i(1'b0),.gshare_i(1'b0),.fetch_valid_o(fetch_valid),.fetch_ready_i(1'b0),.fetch_req_o(fetch_req),
    .fetch_rsp_valid_i(1'b0),.fetch_rsp_ready_o(rsp_ready),.fetch_rsp_i('0),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready),.dispatch_o(dispatch),
    .retire_i(retired),.allocation_i(allocated),.issue_i(issued),.issue_ready_i('0),.result_i(result_value),.result_ready_i('0),
    .redirect_valid_i(1'b0),.redirect_pc_i(64'b0),.invalidate_i(1'b0),.empty_i(empty),.backend_occupancy_i(16'b0),
    .predictor_debug_o(predictor_debug),.fetches_o(fetches),.dispatch_pairs_o(pairs),.fetch_discards_o(discards),.context_flushes_o(flushes));
  task automatic reset_frontend;
    @(negedge clk);rst_n=0;irq_pending=0;empty=0;dispatch_ready=0;csr='0;csr.privilege=PRIV_M;
    for(int lane=0;lane<2;lane++)begin retired[lane]='0;allocated[lane]='0;end
    for(int p=0;p<FU_COUNT;p++)begin issued[p]='0;result_value[p]='0;end
    repeat(2)@(posedge clk);
    @(negedge clk);rst_n=1;
  endtask
  task automatic check_interrupt(input logic[63:0] expected_pc);
    #1;
    assert(dispatch_valid==2'b01&&dispatch[0].interrupt_taken&&dispatch[0].fault&&dispatch[0].serializing&&
      dispatch[0].pc==expected_pc&&dispatch[0].predicted_pc==expected_pc&&dispatch[0].cause==64'h8000_0000_0000_0003)
      else $fatal(1,"CPU11_IRQ_RETIRE_BOUNDARY expected=%h got=%h valid=%b",expected_pc,dispatch[0].pc,dispatch_valid);
    checks++;irq_cases++;dispatch_ready=1;
    @(posedge clk);#1;
    assert(dispatch_valid==0)else $fatal(1,"CPU11_IRQ_DUPLICATE_INJECTION");checks++;
  endtask
  initial begin : campaign
    logic[63:0] expected_pc;
    for(int prefix=1;prefix<=2;prefix++)begin
      reset_frontend();irq_pending=1;
      @(posedge clk); // Enter the drain while the backend still has owners.
      @(negedge clk);empty=1;expected_pc=BASE;
      // On this edge the service's final registered prefix is visible for the
      // first time, but the frontend's committed-PC register is still old.
      for(int lane=0;lane<prefix;lane++)begin
        retired[lane].valid=1;retired[lane].pc=BASE+64'(4*lane);
        retired[lane].next_pc=BASE+64'd4*(64'(lane)+64'd1);expected_pc=retired[lane].next_pc;
      end
      check_interrupt(expected_pc);retirement_overlap++;prefix_seen[prefix]=1;
    end
    reset_frontend();retired[0].valid=1;retired[0].pc=BASE;retired[0].next_pc=BASE+64'h120;
    @(posedge clk);@(negedge clk);retired[0]='0;irq_pending=1;
    @(posedge clk);@(negedge clk);empty=1;
    check_interrupt(BASE+64'h120);committed_fallback++;
    assert(prefix_seen==3'b110&&retirement_overlap==2&&committed_fallback==1)else $fatal(1,"CPU11_IRQ_BOUNDARY_COVERAGE");
    $display("CPU11_FRONTEND_PASS checks=%0d irq_cases=%0d retirement_overlap=%0d prefix_mask=%0d committed_fallback=%0d",checks,irq_cases,retirement_overlap,prefix_seen,committed_fallback);
    $finish;
  end
endmodule
