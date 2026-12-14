module cpu07_backlog5_metrics_tb;
  timeunit 1ns;
  timeprecision 1ps;
  import cpu07_pkg::*;
  logic clk;
  initial begin clk = 0; forever #5 clk = !clk; end
  logic rst_n = 0;
  logic valid0 = 1, valid1 = 1, fault0 = 0, fault1 = 0, resources = 1;
  logic [31:0] insn0 = 32'h13, insn1 = 32'h13;
  logic pair;
  pair_reason_t reason;
  cpu07_pairing pairing (
    .valid0_i(valid0), .valid1_i(valid1), .fault0_i(fault0), .fault1_i(fault1),
    .resources_ready_i(resources), .instruction0_i(insn0), .instruction1_i(insn1),
    .pair_o(pair), .reason_o(reason)
  );

  logic gshare = 0, flush = 0, invalidate = 0, lookup_valid = 0, lookup_accept = 0;
  logic [63:0] lookup_pc = 0, fallthrough = 0;
  logic lookup_ready;
  prediction_t prediction;
  logic resolve_valid = 0, actual_taken = 0;
  logic [31:0] resolve_token = 0;
  control_kind_t actual_kind = CF_NONE;
  ras_action_t actual_action = RAS_NONE;
  logic [63:0] actual_target = 0, actual_next = 0;
  logic recovery;
  predictor_debug_t debug_state;
  cpu07_predictor predictor (
    .clk_i(clk), .rst_ni(rst_n), .gshare_i(gshare), .flush_i(flush), .invalidate_i(invalidate),
    .lookup_valid_i(lookup_valid), .lookup_accept_i(lookup_accept), .lookup_pc_i(lookup_pc),
    .lookup_fallthrough_i(fallthrough), .lookup_ready_o(lookup_ready), .prediction_o(prediction),
    .resolve_valid_i(resolve_valid), .resolve_token_i(resolve_token), .resolve_kind_i(actual_kind),
    .resolve_ras_action_i(actual_action), .resolve_taken_i(actual_taken), .resolve_target_i(actual_target),
    .resolve_next_pc_i(actual_next), .recovery_o(recovery), .debug_o(debug_state)
  );

  int unsigned total_branches=0,total_direction_misses=0,total_target_attempts=0,total_target_misses=0;
  int unsigned pairing_checks = 0, predictor_checks = 0, hint_checks = 0;
  // This is a finite, explicitly enumerated contract cross. A cell is marked
  // only after the independent expected-result check has accepted the DUT.
  bit pairing_cross_seen [42][42][8][4][4][2];
  int unsigned pairing_cross_cells = 0;
  int unsigned pairing_cross_reason [8];
  int unsigned total_lookups = 0, total_resolutions = 0, total_stale = 0;
  int unsigned cancellations = 0, resets = 0;
  int unsigned bimodal_cross_cells = 0, history_cross_cells = 0;
  logic [7:0] reasons_seen = 0;

  // The oracle uses integer tables and queues, independently of the packed
  // register arrays/checkpoint functions in the predictor implementation.
  bit tag_valid [16];
  logic [63:0] tags [16], targets [16];
  control_kind_t kinds [16];
  ras_action_t actions [16];
  int counter [16];
  int history, committed_history, saved_history, saved_index;
  logic [63:0] stack [$], committed_stack [$], saved_stack [$];
  bit pending;
  logic [31:0] next_token, pending_token;
  logic [63:0] saved_pc, saved_fallthrough, saved_next;
  bit saved_taken;
  predictor_debug_t model_counts;

  task automatic oracle_stack(ref logic [63:0] q [$], input ras_action_t action,
                               input logic [63:0] return_address);
    logic [63:0] discarded;
    discarded = 0;
    if (action == RAS_POP || action == RAS_POP_PUSH)
      if (q.size() != 0) discarded = q.pop_back();
    if (action == RAS_PUSH || action == RAS_POP_PUSH) begin
      if (q.size() == 8) discarded = q.pop_front();
      q.push_back(return_address);
    end
    assert (q.size() <= 8) else $fatal(1, "oracle stack overflow %h", discarded);
  endtask

  initial begin : independent_predictor_oracle
    int slot, di, update_slot;
    bit hit, taken, match_token, expected_recovery;
    logic [63:0] next_pc;
    predictor_debug_t expected_debug;
    forever begin
    @(posedge clk);
    if (!rst_n) begin
      foreach (tag_valid[k]) begin
        tag_valid[k] = 0;
        tags[k] = 0;
        targets[k] = 0;
        kinds[k] = CF_NONE;
        actions[k] = RAS_NONE;
        counter[k] = 1;
      end
      history = 0;
      committed_history = 0;
      saved_history = 0;
      saved_index = 0;
      stack.delete();
      committed_stack.delete();
      saved_stack.delete();
      pending = 0;
      next_token = 0;
      pending_token = 0;
      saved_pc = 0;
      saved_fallthrough = 0;
      saved_next = 0;
      saved_taken = 0;
      model_counts = '0;
    end else begin
      slot = int'((lookup_pc / 2) % 16);
      di = slot ^ (gshare ? history : 0);
      hit = tag_valid[slot] && tags[slot] == lookup_pc;
      taken = hit && (kinds[slot] == CF_JUMP ||
          (kinds[slot] == CF_BRANCH && counter[di] >= 2));
      next_pc = fallthrough;
      if (taken) begin
        next_pc = targets[slot];
        if ((actions[slot] == RAS_POP || actions[slot] == RAS_POP_PUSH) && stack.size() != 0)
          next_pc = stack[stack.size()-1];
      end
      assert (lookup_ready == (!pending && !flush && !invalidate))
        else $fatal(1, "CPU07_PREDICTOR_READY");
      assert (prediction.valid == (lookup_valid && !pending && !flush && !invalidate))
        else $fatal(1, "CPU07_PREDICTOR_VALID");
      if (prediction.valid) begin
        assert (prediction.hit == hit && prediction.taken == taken && prediction.next_pc == next_pc &&
                prediction.index == 4'(di) && prediction.history == 4'(history) && prediction.token == next_token)
          else $fatal(1, "CPU07_PREDICTOR_LOOKUP pc=%h got=%h want=%h index=%0d/%0d history=%0d/%0d",
            lookup_pc, prediction.next_pc, next_pc, prediction.index, di, prediction.history, history);
        assert (prediction.kind == (hit ? kinds[slot] : CF_NONE) &&
                prediction.ras_action == (hit ? actions[slot] : RAS_NONE))
          else $fatal(1, "CPU07_PREDICTOR_KIND");
      end
      match_token = resolve_valid && pending && resolve_token == pending_token;
      expected_recovery = match_token && !flush && !invalidate && saved_next != actual_next;
      assert (recovery == expected_recovery) else $fatal(1, "CPU07_PREDICTOR_RECOVERY");
      if (flush || invalidate) begin
        history = committed_history;
        stack = committed_stack;
        pending = 0;
        if (invalidate) foreach (tag_valid[k]) tag_valid[k] = 0;
      end else if (match_token) begin
        pending = 0;
        history = saved_history;
        if (actual_kind == CF_BRANCH) history = (history * 2 + int'(actual_taken)) % 16;
        committed_history = history;
        stack = saved_stack;
        if ((actual_action == RAS_POP || actual_action == RAS_POP_PUSH) && stack.size() == 0)
          model_counts.ras_underflows++;
        if (actual_action == RAS_PUSH && stack.size() == 8) model_counts.ras_overflows++;
        oracle_stack(stack, actual_action, saved_fallthrough);
        committed_stack = stack;
        model_counts.resolutions++;
        total_resolutions++;
        if(actual_kind==CF_BRANCH)begin total_branches++;if(saved_taken!=actual_taken)total_direction_misses++;end
        if(actual_taken&&saved_taken)begin total_target_attempts++;if(saved_next!=actual_target)total_target_misses++;end
        if (expected_recovery) model_counts.recoveries++;
        if (actual_kind == CF_BRANCH && saved_taken != actual_taken) model_counts.direction_misses++;
        if (actual_taken && saved_taken && saved_next != actual_target) model_counts.target_misses++;
        update_slot = int'((saved_pc / 2) % 16);
        assert (update_slot >= 0 && update_slot < 16 && saved_index >= 0 && saved_index < 16)
          else $fatal(1, "oracle table index");
        if (actual_kind == CF_NONE) begin
          if (tags[update_slot] == saved_pc) tag_valid[update_slot] = 0;
        end else begin
          tag_valid[update_slot] = 1;
          tags[update_slot] = saved_pc;
          targets[update_slot] = actual_target;
          kinds[update_slot] = actual_kind;
          actions[update_slot] = actual_action;
        end
        if (actual_kind == CF_BRANCH) begin
          counter[saved_index] += actual_taken ? 1 : -1;
          if (counter[saved_index] > 3) counter[saved_index] = 3;
          if (counter[saved_index] < 0) counter[saved_index] = 0;
        end
      end else if (lookup_accept && lookup_valid && !pending) begin
        pending = 1;
        saved_pc = lookup_pc;
        saved_fallthrough = fallthrough;
        saved_next = next_pc;
        saved_taken = taken;
        saved_history = history;
        saved_index = di;
        saved_stack = stack;
        pending_token = next_token;
        next_token++;
        model_counts.lookups++;
        total_lookups++;
        if (hit) model_counts.hits++;
        if (hit && kinds[slot] == CF_BRANCH) history = (history * 2 + int'(taken)) % 16;
        if (taken) oracle_stack(stack, actions[slot], fallthrough);
      end
      if (resolve_valid && (!match_token || flush || invalidate)) begin
        model_counts.stale_resolutions++;
        total_stale++;
      end
      predictor_checks++;
    end
    expected_debug = model_counts;
    expected_debug.pending = pending;
    expected_debug.history = 4'(history);
    expected_debug.ras_count = 4'(stack.size());
    expected_debug.pending_token = pending_token;
    expected_debug.pending_index = 4'(saved_index);
    foreach (counter[k]) begin
      expected_debug.counters[k] = 2'(counter[k]);
      expected_debug.btb_valid[k] = tag_valid[k];
    end
    #1;
    assert (debug_state == expected_debug)
      else $fatal(1, "CPU07_PREDICTOR_STATE cycle=%0d history=%0d/%0d ras=%0d/%0d counters=%h/%h",
        predictor_checks, debug_state.history, expected_debug.history, debug_state.ras_count,
        expected_debug.ras_count, debug_state.counters, expected_debug.counters);
    end
  end

  function automatic logic [31:0] op(input int template_id, input int rd, input int rs1, input int rs2);
    logic [31:0] result;
    result = (32'(rs2) << 20) | (32'(rs1) << 15) | (32'(rd) << 7);
    case (template_id)
      0: result = 32'habcde037 | (32'(rd) << 7);
      1: result = 32'h12345017 | (32'(rd) << 7);
      2: result = (32'h321 << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h13;
      3: result = result | 32'h2013;
      4: result = result | 32'h3013;
      5: result = result | 32'h4013;
      6: result = result | 32'h6013;
      7: result = result | 32'h7013;
      8: result = (32'h03f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h1013;
      9: result = (32'h03f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h5013;
      10: result = (32'h43f << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h5013;
      11: result = result | 32'h33;
      12: result = result | 32'h40000033;
      13: result = result | 32'h1033;
      14: result = result | 32'h2033;
      15: result = result | 32'h3033;
      16: result = result | 32'h4033;
      17: result = result | 32'h5033;
      18: result = result | 32'h40005033;
      19: result = result | 32'h6033;
      20: result = result | 32'h7033;
      21: result = result | 32'h1b;
      22: result = result | 32'h101b;
      23: result = result | 32'h501b;
      24: result = result | 32'h4000501b;
      25: result = result | 32'h3b;
      26: result = result | 32'h4000003b;
      27: result = result | 32'h103b;
      28: result = result | 32'h503b;
      29: result = result | 32'h4000503b;
      30: result = result | 32'h3003; // LD is legal, but uses the serial LSU.
      31: result = 32'h0000006f | (32'(rd) << 7); // JAL is serial control.
      32: result = result | 32'h3023; // SD; serialized memory write.
      33: result = result | 32'h63; // conditional branch.
      34: result = result | 32'h67; // JALR.
      35: result = result | 32'h02000033; // M unit.
      36: result = result | 32'h53; // FP.
      37: result = result | 32'h30001073; // CSR.
      38: result = 32'h0f; // FENCE.
      39: result = result | 32'h302f; // AMOADD.D.
      40: result = result | 32'h3007; // FLD.
      41: result = result | 32'h3027; // FSD.
      default: result = 0;
    endcase
    return result;
  endfunction

  function automatic bit uses_one(input int kind);
    return kind >= 2;
  endfunction
  function automatic bit uses_two(input int kind);
    return (kind >= 11 && kind <= 20) || kind >= 25;
  endfunction
  task automatic check_pair(input logic [31:0] first, second, input pair_reason_t expected);
    insn0 = first;
    insn1 = second;
    #1;
    assert (reason == expected && pair == (expected == PAIR_ACCEPT))
      else $fatal(1, "CPU07_PAIR_DIFF %h %h reason=%0d expected=%0d", first, second, reason, expected);
    reasons_seen[reason[2:0]] = 1;
    pairing_checks++;
  endtask

  task automatic begin_prediction(input logic [63:0] pc, next_sequential, output logic [31:0] token);
    @(negedge clk);
    lookup_pc = pc;
    fallthrough = next_sequential;
    lookup_valid = 1;
    lookup_accept = 1;
    #1;
    assert (lookup_ready) else $fatal(1, "test attempted a second live prediction");
    token = prediction.token;
    @(negedge clk);
    lookup_valid = 0;
    lookup_accept = 0;
  endtask

  task automatic finish_prediction(input logic [31:0] token, input control_kind_t kind,
      input ras_action_t action, input bit taken, input logic [63:0] target, next_pc);
    resolve_valid = 1;
    resolve_token = token;
    actual_kind = kind;
    actual_action = action;
    actual_taken = taken;
    actual_target = target;
    actual_next = next_pc;
    @(negedge clk);
    resolve_valid = 0;
  endtask

  task automatic transaction(input logic [63:0] pc, sequential_pc, target,
      input control_kind_t kind, input ras_action_t action, input bit taken, input int delay_cycles = 0);
    logic [31:0] token;
    begin_prediction(pc, sequential_pc, token);
    // A held lookup may not overwrite the live context.
    lookup_valid = 1;
    repeat (delay_cycles) @(negedge clk);
    lookup_valid = 0;
    finish_prediction(token, kind, action, taken, target, taken ? target : sequential_pc);
  endtask

  task automatic reset_predictor;
    @(negedge clk);
    rst_n = 0; lookup_accept = 0; lookup_valid = 0; resolve_valid = 0;
    flush = 0; invalidate = 0; gshare = 0;
    repeat (2) @(negedge clk);
    rst_n = 1; resets++;
    @(negedge clk);
  endtask

  // Exercise every table index through the public lookup/resolve interface.
  // These are observed cells, marked only after the independent oracle has
  // checked both the prediction and the complete next predictor state.
  task automatic predictor_crosses;
    logic [63:0] target_pc, training_pc, history_pc;
    logic [31:0] token, replacement;
    int wait_cycles;
    for (int index = 0; index < 16; index++)
    for (int value = 0; value < 4; value++)
    for (int outcome = 0; outcome < 2; outcome++)
    for (int alias_kind = 0; alias_kind < 3; alias_kind++)
    for (int wait_kind = 0; wait_kind < 3; wait_kind++) begin
      reset_predictor();
      target_pc = 64'h8000 + 64'(index*2);
      training_pc = target_pc + (alias_kind == 2 ? 64'd32 : 64'd0);
      // Saturate down, then walk to each exact counter state. Matching BTB,
      // invalid BTB and a different full-PC tag with the same index are all
      // reached naturally; no predictor storage is written by the test.
      repeat (4) transaction(training_pc, training_pc+4, 64'hc000,
                             CF_BRANCH, RAS_NONE, 0);
      repeat (value) transaction(training_pc, training_pc+4, 64'hc000,
                                CF_BRANCH, RAS_NONE, 1);
      if (alias_kind == 1) begin
        invalidate = 1;
        @(negedge clk); invalidate = 0; cancellations++;
      end
      assert (debug_state.counters[index] == 2'(value))
        else $fatal(1, "CPU07_BIMODAL_SETUP");
      wait_cycles = wait_kind == 0 ? 0 : wait_kind == 1 ? 1 : 7;
      transaction(target_pc, target_pc+4, 64'hc000, CF_BRANCH, RAS_NONE,
                  1'(outcome), wait_cycles);
      bimodal_cross_cells++;
      $display("CPU07_BIMODAL_CELL index=%0d counter=%0d outcome=%0d alias=%0d delay=%0d predicted=%0d",
        index,value,outcome,alias_kind,wait_kind,int'(saved_taken));
    end
    for (int prior_history = 0; prior_history < 16; prior_history++)
    for (int predicted = 0; predicted < 2; predicted++)
    for (int outcome = 0; outcome < 2; outcome++)
    for (int wait_kind = 0; wait_kind < 3; wait_kind++)
    for (int cancel_kind = 0; cancel_kind < 4; cancel_kind++) begin
      reset_predictor();
      // The chosen lookup has gshare index zero for this saved history.
      target_pc = 64'ha000 + 64'(prior_history*2);
      transaction(target_pc,target_pc+4,64'hc000,CF_BRANCH,RAS_NONE,0);
      training_pc = prior_history == 0 ? target_pc : 64'h9000;
      repeat (4) transaction(training_pc,training_pc+4,64'hc000,CF_BRANCH,RAS_NONE,0);
      repeat (predicted == 0 ? 1 : 2)
        transaction(training_pc,training_pc+4,64'hc000,CF_BRANCH,RAS_NONE,1);
      // Loading history at index 15 leaves direction counter zero intact.
      history_pc = prior_history == 15 ? target_pc : 64'hb01e;
      for (int bit_number = 3; bit_number >= 0; bit_number--)
        transaction(history_pc,history_pc+4,64'hc000,CF_BRANCH,RAS_NONE,
                    1'(prior_history >> bit_number));
      assert (debug_state.history == 4'(prior_history) &&
              debug_state.counters[0] == (predicted == 0 ? 2'd1 : 2'd2))
        else $fatal(1, "CPU07_HISTORY_SETUP");
      gshare = 1;
      begin_prediction(target_pc,target_pc+4,token);
      assert (saved_index == 0 && saved_history == prior_history && saved_taken == 1'(predicted))
        else $fatal(1, "CPU07_HISTORY_LOOKUP");
      wait_cycles = wait_kind == 0 ? 0 : wait_kind == 1 ? 1 : 7;
      lookup_valid = 1;
      repeat (wait_cycles) @(negedge clk);
      lookup_valid = 0;
      if (cancel_kind != 0) begin
        flush = cancel_kind == 1 || cancel_kind == 3; invalidate = cancel_kind == 2;
        @(negedge clk); flush = 0; invalidate = 0; cancellations++;
        // Reuse the context before returning the canceled token. The old
        // completion must neither consume nor train the new prediction.
        begin_prediction(target_pc,target_pc+4,replacement);
        finish_prediction(token,CF_BRANCH,RAS_NONE,1'(outcome),64'hc000,
                          outcome != 0 ? 64'hc000 : target_pc+4);
        assert (debug_state.pending && debug_state.pending_token == replacement)
          else $fatal(1, "CPU07_HISTORY_STALE_OWNER");
        token = replacement;
        if(cancel_kind==3)begin
          flush=1;@(negedge clk);flush=0;cancellations++;
          begin_prediction(target_pc,target_pc+4,replacement);
          finish_prediction(token,CF_BRANCH,RAS_NONE,1'(outcome),64'hc000,outcome!=0?64'hc000:target_pc+4);
          assert(debug_state.pending&&debug_state.pending_token==replacement)else $fatal(1,"CPU07_NESTED_CANCEL_OWNER");
          token=replacement;
        end
      end
      finish_prediction(token,CF_BRANCH,RAS_NONE,1'(outcome),64'hc000,
                        outcome != 0 ? 64'hc000 : target_pc+4);
      history_cross_cells++;
      $display("CPU07_HISTORY_CELL history=%0d predicted=%0d outcome=%0d delay=%0d cancel=%0d checked=1",
        prior_history,predicted,outcome,wait_kind,cancel_kind);
    end
    assert (bimodal_cross_cells == 1152 && history_cross_cells == 768)
      else $fatal(1, "CPU07_PREDICTOR_CROSS_COUNT");
  endtask

  initial begin : campaign
    pair_reason_t expected;
    logic [31:0] token, old_token, instruction;
    bit legal, taken;
    int rd, rs1;
    ras_action_t action, expected_hint;
    control_kind_t kind;
    logic [63:0] pc;
    repeat (3) @(negedge clk);
    rst_n = 1;
    resets++;

    for (int older = 0; older < 30; older++) begin
      for (int younger = 0; younger < 30; younger++) begin
        for (int destination = 0; destination < 32; destination++) begin
          for (int alias_case = 0; alias_case < 4; alias_case++) begin
            int younger_rd, younger_rs1, younger_rs2;
            younger_rd = alias_case == 3 ? destination : 22;
            younger_rs1 = alias_case == 1 ? destination : 23;
            younger_rs2 = alias_case == 2 ? destination : 24;
            expected = PAIR_ACCEPT;
            if (destination != 0 &&
                ((uses_one(younger) && younger_rs1 == destination) ||
                 (uses_two(younger) && younger_rs2 == destination))) expected = PAIR_RAW;
            else if (destination != 0 && younger_rd == destination) expected = PAIR_WAW;
            check_pair(op(older, destination, 20, 21), op(younger, younger_rd, younger_rs1, younger_rs2), expected);
          end
        end
      end
    end

    // Exhaustively enumerate register-ALU function fields, including M and
    // reserved patterns, against an independent legal-function table.
    for (int word_op = 0; word_op < 2; word_op++) begin
      for (int f7 = 0; f7 < 128; f7++) begin
        for (int f3 = 0; f3 < 8; f3++) begin
          legal = word_op == 0 ? (f7 == 0 || (f7 == 32 && (f3 == 0 || f3 == 5))) :
            ((f7 == 0 && (f3 == 0 || f3 == 1 || f3 == 5)) || (f7 == 32 && (f3 == 0 || f3 == 5)));
          instruction = (32'(f7) << 25) | (32'd9 << 20) | (32'd8 << 15) |
            (32'(f3) << 12) | (32'd7 << 7) | (word_op == 0 ? 32'h33 : 32'h3b);
          check_pair(op(2, 3, 4, 5), instruction, legal ? PAIR_ACCEPT : PAIR_CLASS);
          check_pair(instruction, op(2, 3, 4, 5), legal ? PAIR_ACCEPT : PAIR_CLASS);
        end
      end
    end
    for (int mask = 0; mask < 3; mask++) begin
      valid0 = 1'(mask);
      valid1 = 1'(mask >> 1);
      check_pair(op(2, 3, 4, 5), op(2, 7, 8, 9), PAIR_MISSING);
    end
    valid0 = 1; valid1 = 1;
    fault0 = 1; fault1 = 1;
    check_pair(op(2, 3, 4, 5), op(2, 7, 8, 9), PAIR_OLDER_FAULT);
    fault0 = 0;
    check_pair(op(2, 3, 4, 5), op(2, 7, 8, 9), PAIR_YOUNGER_FAULT);
    fault1 = 0; resources = 0;
    check_pair(op(2, 3, 4, 5), op(2, 7, 8, 9), PAIR_RESOURCE);
    resources = 1;
    check_pair(op(11, 7, 5, 6), op(2, 5, 10, 11), PAIR_ACCEPT); // WAR is safe.
    check_pair(32'h00003083, op(2, 5, 10, 11), PAIR_CLASS); // Load.
    check_pair(op(2, 5, 10, 11), 32'h0000006f, PAIR_CLASS); // Jump.
    check_pair(32'h00000053, 32'h00000053, PAIR_CLASS); // FP unit.
    check_pair(32'h300010f3, op(2, 5, 10, 11), PAIR_CLASS); // CSR.
    check_pair(32'h0200101b, op(2, 5, 10, 11), PAIR_CLASS); // Reserved SLLIW.

    // Pairing priority must also hold when restrictions coincide. The earlier
    // template/register sweep does not exercise faults and backpressure on
    // dependent or serial-unit pairs. Enumerate 32 x 32 instruction templates,
    // eight named register relations, four lane masks, four fault masks and
    // both resource states: 262,144 separately observed contract cells.
    for (int older = 0; older < 42; older++)
      for (int younger = 0; younger < 42; younger++)
        for (int relation = 0; relation < 8; relation++)
          for (int lane_mask = 0; lane_mask < 4; lane_mask++)
            for (int fault_mask = 0; fault_mask < 4; fault_mask++)
              for (int ready_state = 0; ready_state < 2; ready_state++) begin
                int older_rd, older_rs1, younger_rd, younger_rs1, younger_rs2;
                older_rd = relation == 7 ? 0 : 7;
                older_rs1 = relation == 6 ? 10 : 20;
                younger_rd = (relation == 3 || relation == 5) ? older_rd : 10;
                younger_rs1 = (relation == 1 || relation == 4 || relation == 5 || relation == 7) ? older_rd : 11;
                younger_rs2 = (relation == 2 || relation == 4 || relation == 7) ? older_rd : 12;
                valid0 = 1'(lane_mask); valid1 = 1'(lane_mask >> 1);
                fault0 = 1'(fault_mask); fault1 = 1'(fault_mask >> 1);
                resources = 1'(ready_state);
                // Expected precedence is part of the public pairing policy:
                // missing, older fault, younger fault, serial/illegal class,
                // RAW, WAW, unavailable port, then acceptance. The oracle uses
                // template identities; it never calls the RTL decode function.
                expected = PAIR_ACCEPT;
                if (lane_mask != 3) expected = PAIR_MISSING;
                else if ((fault_mask & 1) != 0) expected = PAIR_OLDER_FAULT;
                else if ((fault_mask & 2) != 0) expected = PAIR_YOUNGER_FAULT;
                else if (older >= 30 || younger >= 30) expected = PAIR_CLASS;
                else if (older_rd != 0 &&
                    ((uses_one(younger) && younger_rs1 == older_rd) ||
                     (uses_two(younger) && younger_rs2 == older_rd))) expected = PAIR_RAW;
                else if (older_rd != 0 && older_rd == younger_rd) expected = PAIR_WAW;
                else if (ready_state == 0) expected = PAIR_RESOURCE;
                check_pair(op(older, older_rd, older_rs1, 21),
                           op(younger, younger_rd, younger_rs1, younger_rs2), expected);
                assert (!pairing_cross_seen[older][younger][relation][lane_mask][fault_mask][ready_state])
                  else $fatal(1, "CPU07_PAIR_CROSS_DUPLICATE");
                pairing_cross_seen[older][younger][relation][lane_mask][fault_mask][ready_state] = 1;
                pairing_cross_cells++;
                pairing_cross_reason[int'(reason)]++;
              end
    foreach (pairing_cross_seen[o,y,r,v,f,a])
      assert (pairing_cross_seen[o][y][r][v][f][a])
        else $fatal(1, "CPU07_PAIR_CROSS_MISSING older=%0d younger=%0d relation=%0d valid=%0d faults=%0d ready=%0d",o,y,r,v,f,a);
    foreach (pairing_cross_reason[r])
      assert (pairing_cross_reason[r] != 0)
        else $fatal(1, "CPU07_PAIR_CROSS_VACUOUS reason=%0d",r);
    assert (pairing_cross_cells == 451584) else $fatal(1, "CPU07_PAIR_CROSS_COUNT");
    for(int o=0;o<42;o++)for(int y=0;y<42;y++)begin
      bit [255:0] checked_cells;
      checked_cells='0;
      for(int r=0;r<8;r++)for(int v=0;v<4;v++)for(int f=0;f<4;f++)for(int a=0;a<2;a++)
        checked_cells[r*32+v*8+f*2+a]=pairing_cross_seen[o][y][r][v][f][a];
      $display("CPU07_PAIR_CELLS older=%0d younger=%0d checked=%064h",o,y,checked_cells);
    end
    valid0 = 1; valid1 = 1; fault0 = 0; fault1 = 0; resources = 1;

    for (int r = 0; r < 4; r++) begin
      rd = r == 0 ? 0 : r == 1 ? 1 : r == 2 ? 5 : 7;
      for (int s = 0; s < 4; s++) begin
        rs1 = s == 0 ? 0 : s == 1 ? 1 : s == 2 ? 5 : 7;
        expected_hint = RAS_NONE;
        if (r == 1 || r == 2) begin
          expected_hint = RAS_PUSH;
          if ((s == 1 || s == 2) && r != s) expected_hint = RAS_POP_PUSH;
        end else if (s == 1 || s == 2) expected_hint = RAS_POP;
        instruction = (32'(rs1) << 15) | (32'(rd) << 7) | 32'h67;
        assert (ras_hint(instruction) == expected_hint) else $fatal(1, "CPU07_RAS_HINT");
        assert (ras_hint(instruction | 32'h1000) == RAS_NONE) else $fatal(1, "CPU07_RAS_RESERVED");
        instruction = (32'(rd) << 7) | 32'h6f;
        assert (ras_hint(instruction) == ((r == 1 || r == 2) ? RAS_PUSH : RAS_NONE))
          else $fatal(1, "CPU07_JAL_HINT");
        hint_checks += 3;
      end
    end

    for (int k = 0; k < 16; k++) transaction(64'h1000, 64'h1004, 64'h2000, CF_BRANCH, RAS_NONE, 1, k % 3);
    for (int k = 0; k < 16; k++) transaction(64'h1000, 64'h1004, 64'h2000, CF_BRANCH, RAS_NONE, 0, k % 3);
    for (int k = 0; k < 32; k++) transaction(64'h1000, 64'h1002, 64'h2000, CF_BRANCH, RAS_NONE, 1'(k), k % 2);
    for (int k = 0; k < 16; k++) begin
      pc = 64'h1000 + (64'(k) % 64'd2) * 64'd32;
      transaction(pc, pc + 4, pc + 128, CF_BRANCH, RAS_NONE, 1, 2);
    end
    gshare = 1;
    for (int k = 0; k < 128; k++) begin
      pc = 64'h1100 + (64'(k) % 64'd8) * 64'd2;
      transaction(pc, pc + 2, pc + 256, CF_BRANCH, RAS_NONE, 1'(k ^ (k >> 2)), k % 4);
    end
    gshare = 0;
    for (int k = 0; k < 10; k++) begin
      pc = 64'h2000 + 64'(k * 2);
      transaction(pc, pc + (k % 2 == 0 ? 2 : 4), 64'h3000, CF_JUMP, RAS_PUSH, 1);
    end
    for (int k = 0; k < 12; k++) begin
      pc = stack.size() != 0 ? stack[stack.size()-1] : 64'hdead0;
      transaction(64'h3000, 64'h3004, pc, CF_JUMP, RAS_POP, 1, 2);
    end
    for (int k = 0; k < 5; k++)
      transaction(64'h3100, 64'h3102, 64'h3200, CF_JUMP, RAS_POP_PUSH, 1, 1);

    transaction(64'h4000, 64'h4004, 64'h4100, CF_JUMP, RAS_PUSH, 1);
    begin_prediction(64'h4000, 64'h4002, old_token);
    flush = 1;
    @(negedge clk); flush = 0; cancellations++;
    finish_prediction(old_token, CF_JUMP, RAS_PUSH, 1, 64'h4100, 64'h4100);
    begin_prediction(64'h4200, 64'h4204, token);
    finish_prediction(token ^ 32'h80000000, CF_BRANCH, RAS_NONE, 1, 64'h4300, 64'h4300);
    finish_prediction(token, CF_BRANCH, RAS_NONE, 1, 64'h4300, 64'h4300);
    finish_prediction(token, CF_BRANCH, RAS_NONE, 1, 64'h4300, 64'h4300);
    begin_prediction(64'h4000, 64'h4004, old_token);
    invalidate = 1;
    @(negedge clk); invalidate = 0; cancellations++;
    finish_prediction(old_token, CF_NONE, RAS_NONE, 0, 64'h4004, 64'h4004);
    transaction(64'h4000, 64'h4004, 64'h4100, CF_JUMP, RAS_PUSH, 1);
    transaction(64'h4000, 64'h4004, 64'h4004, CF_NONE, RAS_NONE, 0); // stale BTB type.

    begin_prediction(64'h4000, 64'h4004, token);
    rst_n = 0;
    repeat (2) @(negedge clk);
    rst_n = 1;
    resets++;
    for (int k = 0; k < 256; k++) begin
      gshare = 1'(k >> 6);
      pc = 64'h5000 + (64'(k) % 64'd32) * 64'd2;
      kind = k % 7 == 0 ? CF_NONE : k % 3 == 0 ? CF_JUMP : CF_BRANCH;
      action = kind == CF_JUMP ? ras_action_t'(k % 4) : RAS_NONE;
      taken = kind == CF_JUMP || (kind == CF_BRANCH && ((k ^ (k >> 3)) % 2 == 0));
      transaction(pc, pc + (k % 2 == 0 ? 2 : 4), pc + 128, kind, action, taken, k % 5);
    end
    predictor_crosses();
    assert (reasons_seen == 8'hff && total_lookups > 450 && total_resolutions > 450 && total_stale >= 4)
      else $fatal(1, "CPU07_UNIT_STRENGTH");
    $display("CPU07_UNIT_PASS pairing_checks=%0d pairing_cross_cells=%0d predictor_checks=%0d hint_checks=%0d lookups=%0d resolutions=%0d stale=%0d cancellations=%0d resets=%0d bimodal_cross_cells=%0d history_cross_cells=%0d",
      pairing_checks, pairing_cross_cells, predictor_checks, hint_checks, total_lookups, total_resolutions, total_stale, cancellations, resets,bimodal_cross_cells,history_cross_cells);
    $display("CPU07_BACKLOG5_METRICS branches=%0d direction_misses=%0d predicted_taken_actual_taken=%0d target_misses=%0d",total_branches,total_direction_misses,total_target_attempts,total_target_misses);
    $finish;
  end
  initial begin
    #10000000;
    $fatal(1, "CPU07_UNIT_TIMEOUT");
  end
endmodule
