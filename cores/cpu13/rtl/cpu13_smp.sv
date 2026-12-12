`timescale 1ns/1ps
// Two stage-13 harts reuse the independently verified MSI fabric.
module cpu13_smp #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,
  parameter int WIDTH=4,ENTRIES=16,L1_LINES=16,L2_LINES=64,CACHE_LINES=8,MSHRS=4,
  parameter int INTEGER_REGS=48,FP_REGS=48,FTQ_ENTRIES=8,IC_WORDS=16,FETCH_SLOTS=4,BACKING_LATENCY=2,
  parameter bit PREFETCH_ENABLE=1
)(
  input logic clk_i,rst_ni,
  input logic[1:0][11:0] irq_i,input logic[63:0] time_i,
  input logic[1:0] fusion_enable_i,opcache_enable_i,single_step_i,
  input logic[1:0] prediction_enable_i,gshare_i,commit_ready_i,
  input cpu11_pkg::memory_policy_t memory_policy_i[2],
  input logic[1:0] hart_reset_i,quiesce_i,
  output logic[1:0] quiesce_done_o,quiesce_error_o,
  input logic dma_req_valid_i,output logic dma_req_ready_o,input cpu05_pkg::mem_req_t dma_req_i,
  output logic dma_rsp_valid_o,input logic dma_rsp_ready_i,output cpu05_pkg::mem_rsp_t dma_rsp_o,
  output logic mem_req_valid_o,input logic mem_req_ready_i,output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,output logic mem_rsp_ready_o,input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output cpu05_pkg::retire_t retire_o[2][WIDTH],
  output logic[63:0] retire_token_o[2][WIDTH],
  output cpu05_pkg::csr_state_t csr_state_o[2],
  output logic[1:0] halted_o,msip_o,reservation_clear_o,
  output cpu06_pkg::coherence_event_t event_o,
  output cpu06_pkg::cache_entry_t cache_o[2][L1_LINES],
  output logic[63:0] l2_hits_o,l2_misses_o,l2_writebacks_o,
  output cpu08_pkg::backend_debug_t debug_o[2],
  output cpu08_pkg::allocation_t allocation_o[2][WIDTH],
  output cpu08_pkg::issue_t issue_o[2][cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_o[2],
  output cpu08_pkg::result_t result_o[2][cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o[2],
  output cpu11_pkg::live_t live_o[2][ENTRIES],
  output cpu08_pkg::result_t memory_result_o[2],output logic[1:0] memory_result_ready_o,
  output logic[1:0] memory_issue_o,output logic[63:0] memory_token_o[2],
  output cpu11_pkg::memory_event_t memory_event_o[2],memory_completion_o[2],memory_replay_o[2],memory_translation_o[2],
  output cpu11_pkg::memory_debug_t memory_debug_o[2],
  output logic[1:0] recover_valid_o,recover_inclusive_o,output logic[63:0] recover_pc_o[2],recover_token_o[2],
  output cpu07_pkg::predictor_debug_t predictor_debug_o[2],
  output cpu12_pkg::frontend_debug_t frontend_debug_o[2],
  output cpu12_pkg::front_event_t front_event_o[2][cpu12_pkg::FRONT_EVENTS],
  output cpu13_fusion_pkg::fusion_request_t fusion_issue_o[2],output logic[1:0] fusion_issue_ready_o,
  output cpu08_pkg::result_t fusion_result_o[2][2],output logic[1:0] fusion_result_ready_o[2],
  output cpu13_fusion_pkg::fusion_debug_t fusion_debug_o[2],
  output cpu13_decode_pkg::opcache_debug_t opcache_debug_o[2],
  output cpu13_decode_pkg::opcache_event_t opcache_events_o[2][cpu13_decode_pkg::OPCACHE_EVENTS],
  output logic[63:0] fused_operations_o[2],
  output logic[63:0] fetches_o[2],dispatch_pairs_o[2],fetch_discards_o[2],service_requests_o[2],context_flushes_o[2]
);
  logic[1:0] req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear;
  cpu05_pkg::mem_req_t request[2];cpu05_pkg::mem_rsp_t response[2];
  logic[1:0][11:0] interrupts;
  assign reservation_clear_o=reservation_clear;
  logic[1:0] hart_was_running_q,previous_reset_q;
  always_comb begin
    interrupts=irq_i;interrupts[0][3]|=msip_o[0];interrupts[1][3]|=msip_o[1];
  end
  for(genvar h=0;h<2;h++)begin: harts
    cpu13_core #(.RESET_PC(RESET_PC),.HART_ID(64'(h)),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS),.CACHE_LINES(CACHE_LINES),.MSHRS(MSHRS),.FTQ_ENTRIES(FTQ_ENTRIES),.IC_WORDS(IC_WORDS),.FETCH_SLOTS(FETCH_SLOTS),.BACKING_LATENCY(BACKING_LATENCY),.PREFETCH_ENABLE(PREFETCH_ENABLE)) cpu(
      .clk_i,.rst_ni(rst_ni&&!hart_reset_i[h]),.irq_i(interrupts[h]),.time_i,
      .fusion_enable_i(fusion_enable_i[h]),.opcache_enable_i(opcache_enable_i[h]),.single_step_i(single_step_i[h]),
      .fusion_issue_o(fusion_issue_o[h]),.fusion_issue_ready_o(fusion_issue_ready_o[h]),.fusion_result_o(fusion_result_o[h]),.fusion_result_ready_o(fusion_result_ready_o[h]),
      .fusion_debug_o(fusion_debug_o[h]),.opcache_debug_o(opcache_debug_o[h]),.opcache_events_o(opcache_events_o[h]),.fused_operations_o(fused_operations_o[h]),
      .prediction_enable_i(prediction_enable_i[h]),.gshare_i(gshare_i[h]),.commit_ready_i(commit_ready_i[h]),.memory_policy_i(memory_policy_i[h]),
      .snoop_valid_i(event_o.valid&&event_o.master!=2'(h)&&!event_o.response.error&&
        (event_o.request.kind==cpu05_pkg::MEM_WRITE||event_o.request.kind==cpu05_pkg::MEM_AMO||
         (event_o.request.kind==cpu05_pkg::MEM_SC&&event_o.response.sc_success))),.snoop_addr_i(event_o.request.addr),
      .req_valid_o(req_valid[h]),.req_ready_i(req_ready[h]),.req_o(request[h]),
      .rsp_valid_i(rsp_valid[h]),.rsp_ready_o(rsp_ready[h]),.rsp_i(response[h]),.reservation_clear_o(reservation_clear[h]),
      .retire_o(retire_o[h]),.retire_token_o(retire_token_o[h]),.csr_state_o(csr_state_o[h]),.halted_o(halted_o[h]),
      .debug_o(debug_o[h]),.allocation_o(allocation_o[h]),.issue_o(issue_o[h]),.issue_ready_o(issue_ready_o[h]),
      .result_o(result_o[h]),.result_ready_o(result_ready_o[h]),.live_o(live_o[h]),
      .memory_result_o(memory_result_o[h]),.memory_result_ready_o(memory_result_ready_o[h]),.memory_issue_o(memory_issue_o[h]),.memory_token_o(memory_token_o[h]),
      .memory_event_o(memory_event_o[h]),.memory_completion_o(memory_completion_o[h]),.memory_replay_o(memory_replay_o[h]),.memory_translation_o(memory_translation_o[h]),
      .memory_debug_o(memory_debug_o[h]),.recover_valid_o(recover_valid_o[h]),.recover_pc_o(recover_pc_o[h]),.recover_token_o(recover_token_o[h]),.recover_inclusive_o(recover_inclusive_o[h]),
      .predictor_debug_o(predictor_debug_o[h]),.frontend_debug_o(frontend_debug_o[h]),.front_event_o(front_event_o[h]),
      .fetches_o(fetches_o[h]),.dispatch_pairs_o(dispatch_pairs_o[h]),.fetch_discards_o(fetch_discards_o[h]),
      .service_requests_o(service_requests_o[h]),.context_flushes_o(context_flushes_o[h]));
  end
  cpu06_fabric #(.L1_LINES(L1_LINES),.L2_LINES(L2_LINES)) fabric(
    .clk_i,.rst_ni,.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(request),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(response),
    .reservation_clear_i(reservation_clear|hart_reset_i),.quiesce_i,.quiesce_done_o,.quiesce_error_o,
    .snoop_pause_i(2'b00),.dma_req_valid_i,.dma_req_ready_o,.dma_req_i,.dma_rsp_valid_o,.dma_rsp_ready_i,.dma_rsp_o,
    .msip_o,.mem_req_valid_o,.mem_req_ready_i,.mem_req_o,.mem_rsp_valid_i,.mem_rsp_ready_o,.mem_rsp_i,
    .event_o,.cache_o,.l2_hits_o,.l2_misses_o,.l2_writebacks_o);
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin hart_was_running_q<=0;previous_reset_q<=hart_reset_i;end
    else begin
      for(int h=0;h<2;h++)begin
        if(!hart_reset_i[h])hart_was_running_q[h]<=1;
`ifndef SYNTHESIS
        if(hart_was_running_q[h]&&hart_reset_i[h]&&!previous_reset_q[h])
          assert(quiesce_done_o[h]&&!quiesce_error_o[h])else $fatal(1,"CPU13_RESET_REQUIRES_QUIESCE");
`endif
      end
      previous_reset_q<=hart_reset_i;
    end
  end
endmodule
