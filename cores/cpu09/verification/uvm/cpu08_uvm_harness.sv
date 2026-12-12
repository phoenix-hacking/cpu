`timescale 1ns/1ps
module cpu08_uvm_harness #(parameter int STAGE=8);
  import uvm_pkg::*;
  logic clk;
  initial begin clk=0;forever #5 clk=~clk;end
  cpu08_uvm_if vif(clk);
  logic unused_halted,unused_flush_done,unused_flush_error;
  logic[63:0] unused_hits,unused_misses,unused_writebacks;
  always_ff @(posedge clk)if(!vif.rst_n)vif.time_value<=0;else vif.time_value<=vif.time_value+1;
  if(STAGE==8)begin: selected_8
    cpu08_core #(.RESET_PC(64'h80000000)) dut(
      .clk_i(clk),.rst_ni(vif.rst_n),.irq_i(12'b0),.time_i(vif.time_value),
      .prediction_enable_i(vif.prediction_enable),.gshare_i(1'b1),.commit_ready_i(vif.commit_ready),
      .req_valid_o(vif.cvalid),.req_ready_i(vif.cready),.req_o(vif.creq),
      .rsp_valid_i(vif.crvalid),.rsp_ready_o(vif.crready),.rsp_i(vif.crsp),
      .reservation_clear_o(vif.clear_res),.retire0_o(vif.retired[0]),.retire1_o(vif.retired[1]),
      .csr_state_o(vif.csrs),.halted_o(unused_halted),.debug_o(vif.debug),
      .allocation_o(vif.allocated),.issue_o(vif.issued),.issue_ready_o(vif.issue_ready),
      .result_o(vif.completed),.result_ready_o(vif.result_ready),.predictor_debug_o(),
      .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  if(STAGE==9)begin: selected_9
    cpu09_core #(.RESET_PC(64'h80000000)) dut(
      .clk_i(clk),.rst_ni(vif.rst_n),.irq_i(12'b0),.time_i(vif.time_value),
      .prediction_enable_i(vif.prediction_enable),.gshare_i(1'b1),.commit_ready_i(vif.commit_ready),
      .req_valid_o(vif.cvalid),.req_ready_i(vif.cready),.req_o(vif.creq),
      .rsp_valid_i(vif.crvalid),.rsp_ready_o(vif.crready),.rsp_i(vif.crsp),
      .reservation_clear_o(vif.clear_res),.retire0_o(vif.retired[0]),.retire1_o(vif.retired[1]),
      .csr_state_o(vif.csrs),.halted_o(unused_halted),.debug_o(vif.debug),
      .allocation_o(vif.allocated),.issue_o(vif.issued),.issue_ready_o(vif.issue_ready),
      .result_o(vif.completed),.result_ready_o(vif.result_ready),.predictor_debug_o(),
      .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  if(STAGE==10)begin: selected_10
    cpu10_core #(.RESET_PC(64'h80000000)) dut(
      .clk_i(clk),.rst_ni(vif.rst_n),.irq_i(12'b0),.time_i(vif.time_value),
      .prediction_enable_i(vif.prediction_enable),.gshare_i(1'b1),.commit_ready_i(vif.commit_ready),
      .req_valid_o(vif.cvalid),.req_ready_i(vif.cready),.req_o(vif.creq),
      .rsp_valid_i(vif.crvalid),.rsp_ready_o(vif.crready),.rsp_i(vif.crsp),
      .reservation_clear_o(vif.clear_res),.retire0_o(vif.retired[0]),.retire1_o(vif.retired[1]),
      .csr_state_o(vif.csrs),.halted_o(unused_halted),.debug_o(vif.debug),
      .allocation_o(vif.allocated),.issue_o(vif.issued),.issue_ready_o(vif.issue_ready),
      .result_o(vif.completed),.result_ready_o(vif.result_ready),.predictor_debug_o(),
      .fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o());
  end
  cpu05_l2 l2(.clk_i(clk),.rst_ni(vif.rst_n),.req_valid_i(vif.cvalid),.req_ready_o(vif.cready),.req_i(vif.creq),
    .rsp_valid_o(vif.crvalid),.rsp_ready_i(vif.crready),.rsp_o(vif.crsp),.reservation_clear_i(vif.clear_res),
    .flush_i(1'b0),.flush_done_o(unused_flush_done),.flush_error_o(unused_flush_error),
    .mem_req_valid_o(vif.mvalid),.mem_req_ready_i(vif.mready),.mem_req_o(vif.mreq),
    .mem_rsp_valid_i(vif.mrvalid),.mem_rsp_ready_o(vif.mrready),.mem_rsp_i(vif.mrsp),
    .hit_count_o(unused_hits),.miss_count_o(unused_misses),.writeback_count_o(unused_writebacks));
  initial begin
    vif.stage=STAGE;
    uvm_config_db#(virtual cpu08_uvm_if)::set(null,"*","vif",vif);
    run_test();
  end
endmodule
