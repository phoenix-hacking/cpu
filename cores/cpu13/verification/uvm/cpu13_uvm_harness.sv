`timescale 1ns/1ps
module cpu13_uvm_harness;
  import uvm_pkg::*;
  logic clk;
  initial begin clk=0;forever #5 clk=~clk;end
  cpu13_base_uvm_if vif(clk);
  cpu05_pkg::retire_t retired[4];
  logic[63:0] retire_token[4];
  cpu08_pkg::allocation_t allocated[4];
  cpu11_pkg::live_t live[16];
  logic halted,flush_done,flush_error;
  logic[63:0] hits,misses,writebacks;
  always_ff @(posedge clk)if(!vif.rst_n)vif.time_value<=0;else vif.time_value<=vif.time_value+1;
  for(genvar i=0;i<4;i++)begin: lanes
    if(i<4)begin
      assign vif.retired[i]=retired[i];assign vif.retire_token[i]=retire_token[i];assign vif.allocated[i]=allocated[i];
    end else begin
      assign vif.retired[i]='0;assign vif.retire_token[i]=0;assign vif.allocated[i]='0;
    end
  end
  for(genvar i=0;i<32;i++)begin: live_slots
    if(i<16)assign vif.live[i]=live[i];else assign vif.live[i]='0;
  end
  cpu12_pkg::front_event_t front[32];
  cpu12_pkg::frontend_debug_t front_debug;
  for(genvar i=0;i<32;i++)assign vif.front[i]=cpu11_verif_pkg::front_sample_t'(front[i]);
  cpu13_core #(.RESET_PC(64'h80000000),.ENTRIES(16)) dut(
    .clk_i(clk),.rst_ni(vif.rst_n),.irq_i(12'b0),.time_i(vif.time_value),
    .fusion_enable_i(vif.fusion_enable),.opcache_enable_i(vif.opcache_enable),.single_step_i(vif.single_step),
    .fusion_issue_o(vif.fusion_issue),.fusion_issue_ready_o(vif.fusion_issue_ready),.fusion_result_o(vif.fusion_results),.fusion_result_ready_o(vif.fusion_result_ready),
    .fusion_debug_o(vif.fusion_debug),.opcache_debug_o(vif.opcache_debug),.opcache_events_o(vif.opcache_events),.fused_operations_o(vif.fused_operations),
    .prediction_enable_i(vif.prediction_enable),.gshare_i(1'b1),.commit_ready_i(vif.commit_ready),.memory_policy_i(vif.policy),
    .snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .req_valid_o(vif.cvalid),.req_ready_i(vif.cready),.req_o(vif.creq),
    .rsp_valid_i(vif.crvalid),.rsp_ready_o(vif.crready),.rsp_i(vif.crsp),
    .reservation_clear_o(vif.clear_res),.retire_o(retired),.retire_token_o(retire_token),
    .csr_state_o(vif.csrs),.halted_o(halted),.debug_o(vif.debug),
    .allocation_o(allocated),.live_o(live),.issue_o(vif.issued),.issue_ready_o(vif.issue_ready),
    .result_o(vif.completed),.result_ready_o(vif.result_ready),
    .memory_result_o(vif.memory_result),.memory_result_ready_o(vif.memory_ready),.memory_issue_o(vif.memory_issue),.memory_token_o(vif.memory_token),
    .memory_event_o(vif.memory_event),.memory_completion_o(vif.memory_completion),.memory_replay_o(vif.memory_replay),.memory_translation_o(vif.memory_translation),
    .memory_debug_o(vif.memory_debug),.recover_valid_o(vif.recover_valid),.recover_pc_o(vif.recover_pc),.recover_token_o(vif.recover_token),.recover_inclusive_o(vif.recover_inclusive),
    .frontend_debug_o(front_debug),.front_event_o(front),.service_requests_o(),.predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.context_flushes_o());
  assign vif.cache_offer_valid=dut.data_valid;
  assign vif.cache_offer=dut.data_req;
  assign vif.cache_offer_ready=dut.data_ready;
  assign vif.lower_offer_valid=dut.lower_valid;
  assign vif.lower_offer_ready=dut.lower_ready;
  assign vif.lower_offer=dut.lower_req;
  assign vif.lower_response_valid=dut.lower_rsp_valid;
  assign vif.lower_response_ready=dut.lower_rsp_ready;
  assign vif.lower_response=dut.lower_rsp;
  cpu05_l2 l2(.clk_i(clk),.rst_ni(vif.rst_n),.req_valid_i(vif.cvalid),.req_ready_o(vif.cready),.req_i(vif.creq),
    .rsp_valid_o(vif.crvalid),.rsp_ready_i(vif.crready),.rsp_o(vif.crsp),.reservation_clear_i(vif.clear_res),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(vif.mvalid),.mem_req_ready_i(vif.mready),.mem_req_o(vif.mreq),
    .mem_rsp_valid_i(vif.mrvalid),.mem_rsp_ready_o(vif.mrready),.mem_rsp_i(vif.mrsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  initial begin
    vif.fusion_enable=!$test$plusargs("FUSION_OFF");vif.opcache_enable=!$test$plusargs("OPCACHE_OFF");vif.single_step=0;
    vif.stage=13;vif.width=4;vif.entries=16;
    uvm_config_db#(virtual cpu13_base_uvm_if)::set(null,"*","vif",vif);run_test();
  end
endmodule
