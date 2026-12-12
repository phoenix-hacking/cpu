`timescale 1ns/1ps
// CPU7 owns the width/prediction policy. The shared architectural engine owns
// registers, precise memory/privilege effects, and the two physical ALU lanes.
module cpu07_core #(
  parameter logic [63:0] RESET_PC = 64'h8000_0000,
  parameter logic [63:0] HART_ID = 0
) (
  input logic clk_i, rst_ni,
  input logic dual_issue_enable_i,
  input logic prediction_enable_i,
  input logic gshare_i,
  input logic [11:0] irq_i,
  input logic [63:0] time_i,
  output logic req_valid_o,
  input logic req_ready_i,
  output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,
  output logic rsp_ready_o,
  input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,
  output cpu05_pkg::retire_t retire0_o, retire1_o,
  output cpu05_pkg::csr_state_t csr_state_o,
  output logic halted_o,
  output cpu07_pkg::core_debug_t debug_o
);
  import cpu05_pkg::*;
  import cpu07_pkg::*;
  logic [1:0] candidate_valid;
  logic [1:0][63:0] candidate_pc;
  logic [1:0][31:0] candidate_insn;
  logic [1:0][2:0] candidate_len;
  logic pair_legal, pair_allow;
  pair_reason_t pair_reason;
  prediction_t prediction;
  predictor_debug_t predictor_debug;
  logic prediction_accept, prediction_cancel, lookup_ready;
  logic resolve_valid, resolve_taken, resolve_trap;
  logic [63:0] resolve_pc, resolve_next_pc, resolve_target;
  logic [31:0] resolve_insn;
  logic [2:0] resolve_len;
  logic [63:0] fallthrough;
  control_kind_t resolve_kind;
  ras_action_t resolve_action;
  logic invalidate_predictor, unused_prediction_outputs;
  logic predictor_recovery;
  core_debug_t counts_q;
  logic group_live_q;
  pair_reason_t group_reason_q;

  assign pair_allow = dual_issue_enable_i && pair_legal;
  assign fallthrough = pair_allow ? candidate_pc[1] + 64'(candidate_len[1]) :
    candidate_pc[0] + 64'(candidate_len[0]);
  // Prediction may not carry virtual-address context across a serial privilege
  // operation or an instruction-visibility fence. Clearing tags is conservative.
  // A trap has no normal COMMIT resolution. Cancellation handles a live
  // prediction; the retirement pulse also catches interrupts/fetch traps at a
  // boundary with no live context before the handler can form a new group.
  assign invalidate_predictor = prediction_cancel ||
    (retire0_o.valid && retire0_o.trap) ||
    (resolve_valid && (resolve_insn[6:0] == 7'h73 ||
      (resolve_insn[6:0] == 7'h0f && resolve_insn[14:12] == 3'b001)));
  assign unused_prediction_outputs = ^{resolve_pc, resolve_len, lookup_ready,
    predictor_recovery, prediction, group_reason_q[3]};

  always_comb begin
    resolve_kind = CF_NONE;
    resolve_action = RAS_NONE;
    if (!resolve_trap) begin
      if (resolve_insn[6:0] == 7'h63) resolve_kind = CF_BRANCH;
      else if (resolve_insn[6:0] inside {7'h6f, 7'h67}) begin
        resolve_kind = CF_JUMP;
        resolve_action = ras_hint(resolve_insn);
      end
    end
    debug_o = counts_q;
    debug_o.predictor = predictor_debug;
  end

  cpu07_pairing pairing (
    .valid0_i(candidate_valid[0]), .valid1_i(candidate_valid[1]),
    .fault0_i(1'b0), .fault1_i(1'b0), .resources_ready_i(1'b1),
    .instruction0_i(candidate_insn[0]), .instruction1_i(candidate_insn[1]),
    .pair_o(pair_legal), .reason_o(pair_reason)
  );
  cpu07_predictor predictor (
    .clk_i, .rst_ni, .gshare_i, .flush_i(prediction_cancel), .invalidate_i(invalidate_predictor),
    .lookup_valid_i(prediction_enable_i && candidate_valid[0]),
    .lookup_accept_i(prediction_accept), .lookup_pc_i(candidate_pc[0]),
    .lookup_fallthrough_i(fallthrough), .lookup_ready_o(lookup_ready), .prediction_o(prediction),
    .resolve_valid_i(resolve_valid && predictor_debug.pending && !invalidate_predictor),
    .resolve_token_i(predictor_debug.pending_token), .resolve_kind_i(resolve_kind),
    .resolve_ras_action_i(resolve_action), .resolve_taken_i(resolve_taken),
    .resolve_target_i(resolve_target), .resolve_next_pc_i(resolve_next_pc),
    .recovery_o(predictor_recovery), .debug_o(predictor_debug)
  );
  cpu05_engine #(.RESET_PC(RESET_PC), .HART_ID(HART_ID)) engine (
    .clk_i, .rst_ni, .irq_i, .time_i,
    .req_valid_o, .req_ready_i, .req_o, .rsp_valid_i, .rsp_ready_o, .rsp_i,
    .reservation_clear_o, .retire0_o, .retire1_o, .csr_state_o, .halted_o,
    .candidate_valid_o(candidate_valid), .candidate_pc_o(candidate_pc),
    .candidate_insn_o(candidate_insn), .candidate_len_o(candidate_len),
    .pair_allow_i(pair_allow), .pred_valid_i(prediction.valid), .pred_pc_i(prediction.next_pc),
    .pred_accept_o(prediction_accept), .pred_cancel_o(prediction_cancel),
    .resolve_valid_o(resolve_valid), .resolve_pc_o(resolve_pc), .resolve_next_pc_o(resolve_next_pc),
    .resolve_target_o(resolve_target), .resolve_taken_o(resolve_taken),
    .resolve_insn_o(resolve_insn), .resolve_len_o(resolve_len), .resolve_trap_o(resolve_trap)
  );

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      counts_q <= '0;
      group_live_q <= 0;
      group_reason_q <= PAIR_MISSING;
    end else begin
      counts_q.cycles <= counts_q.cycles + 1;
      counts_q.retired <= counts_q.retired +
        64'(retire0_o.valid && !retire0_o.trap) + 64'(retire1_o.valid && !retire1_o.trap);
      if (retire1_o.valid) counts_q.pairs <= counts_q.pairs + 1;
      if (candidate_valid[0] && !group_live_q) begin
        group_live_q <= 1;
        group_reason_q <= dual_issue_enable_i ? pair_reason : PAIR_RESOURCE;
      end
      if (retire0_o.valid && group_live_q) begin
        group_live_q <= 0;
        counts_q.groups <= counts_q.groups + 1;
        counts_q.pairing_reasons[group_reason_q[2:0]] <=
          counts_q.pairing_reasons[group_reason_q[2:0]] + 1;
      end
      if (prediction_cancel) group_live_q <= 0;
      if (retire1_o.valid) begin
`ifndef SYNTHESIS
        assert (retire0_o.valid && !retire0_o.trap && !retire1_o.trap &&
          retire1_o.order == retire0_o.order + 1 && retire0_o.next_pc == retire1_o.pc)
          else $fatal(1, "CPU07_RETIRE_PREFIX");
        assert (!retire0_o.mem_valid && !retire1_o.mem_valid && !retire0_o.fp_write && !retire1_o.fp_write)
          else $fatal(1, "CPU07_PAIR_RESOURCE");
        assert (!(retire0_o.rd_write && retire1_o.rd_write && retire0_o.rd == retire1_o.rd))
          else $fatal(1, "CPU07_PAIR_WRITE_PORT");
`endif
      end
    end
  end
endmodule
