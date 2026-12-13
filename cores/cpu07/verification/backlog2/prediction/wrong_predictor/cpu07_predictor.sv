`timescale 1ns/1ps
module cpu07_predictor (
  input logic clk_i,
  input logic rst_ni,
  input logic gshare_i,
  input logic flush_i,
  input logic invalidate_i,
  input logic lookup_valid_i,
  input logic lookup_accept_i,
  input logic [63:0] lookup_pc_i,
  input logic [63:0] lookup_fallthrough_i,
  output logic lookup_ready_o,
  output cpu07_pkg::prediction_t prediction_o,
  input logic resolve_valid_i,
  input logic [31:0] resolve_token_i,
  input cpu07_pkg::control_kind_t resolve_kind_i,
  input cpu07_pkg::ras_action_t resolve_ras_action_i,
  input logic resolve_taken_i,
  input logic [63:0] resolve_target_i,
  input logic [63:0] resolve_next_pc_i,
  output logic recovery_o,
  output cpu07_pkg::predictor_debug_t debug_o
);
  import cpu07_pkg::*;
  typedef struct packed {
    logic [3:0] count;
    logic [7:0][63:0] entries;
  } ras_state_t;

  logic [15:0] btb_valid_q;
  logic [15:0][63:0] btb_tag_q, btb_target_q;
  control_kind_t btb_kind_q [16];
  ras_action_t btb_ras_q [16];
  logic [15:0][1:0] counters_q;
  logic [3:0] history_q, committed_history_q, checkpoint_history_q;
  ras_state_t ras_q, committed_ras_q, checkpoint_ras_q;
  logic pending_q;
  logic [63:0] pending_pc_q, pending_fallthrough_q;
  prediction_t pending_prediction_q;
  logic [31:0] next_token_q;
  predictor_debug_t counts_q;
  logic unused_prediction_metadata;
  assign unused_prediction_metadata = ^pending_prediction_q;
  logic [3:0] btb_index, direction_index;
  logic match_resolution;
  logic [3:0] resolution_btb_index;
  ras_state_t actual_ras;
  logic [3:0] actual_history;

  function automatic ras_state_t apply_ras(
      input ras_state_t prior, input ras_action_t action, input logic [63:0] return_pc);
    ras_state_t result;
    result = prior;
    if (action[0] && result.count != 0) result.count = result.count - 1'b1;
    if (action[1]) begin
      if (result.count == 8) begin
        // Finite stack policy: retain the eight newest calls.
        for (int k = 0; k < 7; k++) result.entries[k] = result.entries[k+1];
        result.entries[7] = return_pc;
      end else begin
        result.entries[result.count[2:0]] = return_pc;
        result.count = result.count + 1'b1;
      end
    end
    return result;
  endfunction

  always_comb begin
    btb_index = lookup_pc_i[4:1];
    direction_index = btb_index ^ (gshare_i ? history_q : 4'b0000);
    lookup_ready_o = !pending_q && !flush_i && !invalidate_i;
    prediction_o = '0;
    prediction_o.valid = lookup_valid_i && lookup_ready_o;
    prediction_o.hit = btb_valid_q[btb_index] && btb_tag_q[btb_index] == lookup_pc_i;
    prediction_o.next_pc = lookup_fallthrough_i;
    prediction_o.token = next_token_q;
    prediction_o.index = direction_index;
    prediction_o.history = history_q;
    if (prediction_o.hit) begin
      prediction_o.kind = btb_kind_q[btb_index];
      prediction_o.ras_action = btb_ras_q[btb_index];
      prediction_o.taken = prediction_o.kind == CF_JUMP ||
        (prediction_o.kind == CF_BRANCH && counters_q[direction_index][1]);
      if (prediction_o.taken) begin
        prediction_o.next_pc = btb_target_q[btb_index];
        if (prediction_o.ras_action[0] && ras_q.count != 0)
          prediction_o.next_pc = ras_q.entries[(ras_q.count - 1'b1) & 4'h7];
      end
    end

    // INTENTIONAL ISOLATED MUTATION: a valid prediction targets the wrong group.
    prediction_o.next_pc = lookup_fallthrough_i + 64'd64;

    match_resolution = resolve_valid_i && pending_q &&
      resolve_token_i == pending_prediction_q.token;
    resolution_btb_index = pending_pc_q[4:1];
    actual_history = checkpoint_history_q;
    if (resolve_kind_i == CF_BRANCH)
      actual_history = {checkpoint_history_q[2:0], resolve_taken_i};
    actual_ras = apply_ras(checkpoint_ras_q, resolve_ras_action_i, pending_fallthrough_q);
    recovery_o = match_resolution && !flush_i && !invalidate_i &&
      pending_prediction_q.next_pc != resolve_next_pc_i;
    debug_o = counts_q;
    debug_o.pending = pending_q;
    debug_o.history = history_q;
    debug_o.ras_count = ras_q.count;
    debug_o.pending_token = pending_prediction_q.token;
    debug_o.pending_index = pending_prediction_q.index;
    debug_o.counters = counters_q;
    debug_o.btb_valid = btb_valid_q;
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      btb_valid_q <= '0;
      btb_tag_q <= '0;
      btb_target_q <= '0;
      counters_q <= {16{2'b01}};
      for (int k = 0; k < 16; k++) begin
        btb_kind_q[k] <= CF_NONE;
        btb_ras_q[k] <= RAS_NONE;
      end
      history_q <= 0;
      committed_history_q <= 0;
      checkpoint_history_q <= 0;
      ras_q <= '0;
      committed_ras_q <= '0;
      checkpoint_ras_q <= '0;
      pending_q <= 0;
      pending_pc_q <= 0;
      pending_fallthrough_q <= 0;
      pending_prediction_q <= '0;
      next_token_q <= 0;
      counts_q <= '0;
    end else begin
      // Recovery discards the one speculative context, including overwritten
      // RAS contents. Training is accepted only for its exact live token.
      if (flush_i || invalidate_i) begin
        history_q <= committed_history_q;
        ras_q <= committed_ras_q;
        pending_q <= 0;
        if (invalidate_i) btb_valid_q <= '0;
      end else if (match_resolution) begin
        pending_q <= 0;
        history_q <= actual_history;
        committed_history_q <= actual_history;
        ras_q <= actual_ras;
        committed_ras_q <= actual_ras;
        counts_q.resolutions <= counts_q.resolutions + 1;
        if (recovery_o) counts_q.recoveries <= counts_q.recoveries + 1;
        if (resolve_kind_i == CF_BRANCH && pending_prediction_q.taken != resolve_taken_i)
          counts_q.direction_misses <= counts_q.direction_misses + 1;
        if (resolve_taken_i && pending_prediction_q.taken &&
            pending_prediction_q.next_pc != resolve_target_i)
          counts_q.target_misses <= counts_q.target_misses + 1;
        if (resolve_ras_action_i[0] && checkpoint_ras_q.count == 0)
          counts_q.ras_underflows <= counts_q.ras_underflows + 1;
        if (resolve_ras_action_i == RAS_PUSH && checkpoint_ras_q.count == 8)
          counts_q.ras_overflows <= counts_q.ras_overflows + 1;
        if (resolve_kind_i == CF_NONE) begin
          // Remove a stale control-flow entry after code changes or aliasing.
          if (btb_tag_q[resolution_btb_index] == pending_pc_q)
            btb_valid_q[resolution_btb_index] <= 0;
        end else begin
          btb_valid_q[resolution_btb_index] <= 1;
          btb_tag_q[resolution_btb_index] <= pending_pc_q;
          btb_target_q[resolution_btb_index] <= resolve_target_i;
          btb_kind_q[resolution_btb_index] <= resolve_kind_i;
          btb_ras_q[resolution_btb_index] <= resolve_ras_action_i;
        end
        if (resolve_kind_i == CF_BRANCH) begin
          // This index belongs to lookup, not the current speculative history.
          if (resolve_taken_i && counters_q[pending_prediction_q.index] != 3)
            counters_q[pending_prediction_q.index] <= counters_q[pending_prediction_q.index] + 1'b1;
          else if (!resolve_taken_i && counters_q[pending_prediction_q.index] != 0)
            counters_q[pending_prediction_q.index] <= counters_q[pending_prediction_q.index] - 1'b1;
        end
      end else if (lookup_accept_i && prediction_o.valid) begin
        pending_q <= 1;
        pending_pc_q <= lookup_pc_i;
        pending_fallthrough_q <= lookup_fallthrough_i;
        pending_prediction_q <= prediction_o;
        checkpoint_history_q <= history_q;
        checkpoint_ras_q <= ras_q;
        next_token_q <= next_token_q + 1;
        counts_q.lookups <= counts_q.lookups + 1;
        if (prediction_o.hit) counts_q.hits <= counts_q.hits + 1;
        if (prediction_o.kind == CF_BRANCH)
          history_q <= {history_q[2:0], prediction_o.taken};
        if (prediction_o.taken)
          ras_q <= apply_ras(ras_q, prediction_o.ras_action, lookup_fallthrough_i);
      end
      if (resolve_valid_i && (!match_resolution || flush_i || invalidate_i))
        counts_q.stale_resolutions <= counts_q.stale_resolutions + 1;
`ifndef SYNTHESIS
      assert (ras_q.count <= 8) else $fatal(1, "CPU07_RAS_RANGE");
      assert (!(lookup_accept_i && !lookup_ready_o)) else $fatal(1, "CPU07_PREDICTOR_BUSY");
`endif
    end
  end
endmodule
