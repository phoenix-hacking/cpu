module cpu07_backlog3_predictor_tb;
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

  string mutation="";
  int cells=0;
  logic[15:0] compressed=1;
  logic[31:0] expanded;
  logic illegal_compressed;
  rv64c_decode decompressor(.insn_i(compressed),.insn_o(expanded),.illegal_o(illegal_compressed));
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
      if(mutation=="target"&&prediction.valid&&hit)next_pc^=2;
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
    for(int j=0;j<stack.size();j++)begin
      logic[63:0] observed;
      observed=predictor.ras_q.entries[j];
      if(mutation=="stack")observed^=1;
      assert(observed==stack[j])else $fatal(1,"CPU07_B3_STACK");
    end
    for(int j=0;j<committed_stack.size();j++)assert(predictor.committed_ras_q.entries[j]==committed_stack[j])else $fatal(1,"CPU07_B3_COMMITTED_STACK");
    assert (debug_state == expected_debug)
      else $fatal(1, "CPU07_PREDICTOR_STATE cycle=%0d history=%0d/%0d ras=%0d/%0d counters=%h/%h",
        predictor_checks, debug_state.history, expected_debug.history, debug_state.ras_count,
        expected_debug.ras_count, debug_state.counters, expected_debug.counters);
    end
  end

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

  function automatic ras_action_t independent_hint(input int rd,rs1,input bit jal);
    bit d,s;d=rd==1||rd==5;s=rs1==1||rs1==5;
    if(jal)return d?RAS_PUSH:RAS_NONE;
    if(d&&s)return rd==rs1?RAS_PUSH:RAS_POP_PUSH;
    if(d)return RAS_PUSH;
    if(s)return RAS_POP;
    return RAS_NONE;
  endfunction
  task automatic btb_matrix;
    logic[63:0] pc,training,target;
    logic[31:0] token,instruction;
    control_kind_t kind,old_kind;
    for(int index=0;index<16;index++)for(int length=2;length<=4;length+=2)
      for(int previous=0;previous<3;previous++)for(int alias_kind=0;alias_kind<3;alias_kind++)
        for(int actual=0;actual<3;actual++)for(int outcome=0;outcome<2;outcome++)
          if((actual==0&&outcome==0)||(actual==1)||(actual==2&&outcome==1))
          for(int wrong_target=0;wrong_target<2;wrong_target++)begin
            reset_predictor();pc=64'h8000+64'(index*2);training=pc+(alias_kind==1?32:0);
            old_kind=control_kind_t'(previous);kind=control_kind_t'(actual);
            repeat(2)transaction(training,training+4,64'ha000,old_kind,RAS_NONE,previous!=0);
            if(alias_kind==2)begin invalidate=1;@(negedge clk);invalidate=0;end
            if(length==2)begin
              compressed=actual==0?16'h0001:(actual==1?16'hc001:16'ha001);#1;
              assert(!illegal_compressed&&expanded[6:0]==(actual==0?7'h13:(actual==1?7'h63:7'h6f)))
                else $fatal(1,"CPU07_B3_COMPRESSED_CLASS");
              instruction=expanded;
            end else instruction=actual==0?32'h13:(actual==1?32'h63:32'h6f);
            assert(ras_hint(instruction)==RAS_NONE)else $fatal(1,"CPU07_B3_NONCALL_HINT");
            target=wrong_target!=0?64'hb020:64'ha000;
            begin_prediction(pc,pc+64'(length),token);
            assert(saved_next==(saved_taken?64'ha000:pc+64'(length)))else $fatal(1,"CPU07_B3_OLD_PREDICTION");
            finish_prediction(token,kind,RAS_NONE,outcome!=0,target,outcome!=0?target:pc+64'(length));
            // A second lookup checks learned kind/target or stale-control
            // invalidation at the exact halfword position and full tag.
            transaction(pc,pc+64'(length),target,kind,RAS_NONE,outcome!=0);
            cells++;
            $display("CPU07_BACKLOG3_PREDICTOR_CELL id=CPU07-V009 key=index=%0d:length=%0d:old=%0d:alias=%0d:actual=%0d:outcome=%0d:target=%0d checks=%0d lookups=%0d resolutions=%0d",
              index,length,previous,alias_kind,actual,outcome,wrong_target,predictor_checks,total_lookups,total_resolutions);
          end
  endtask
  task automatic ras_matrix;
    logic[63:0] pc,target,return_pc;
    logic[31:0] token,instruction;
    ras_action_t action;
    int rd,rs1;
    for(int depth=0;depth<=10;depth++)for(int jal=0;jal<2;jal++)
      for(int rd_class=0;rd_class<4;rd_class++)for(int rs_class=0;rs_class<4;rs_class++)if(jal==0||rs_class==0)
        for(int length=2;length<=4;length+=2)
        if(length==4||(jal==0&&(rd_class==0||rd_class==1)&&rs_class!=0)||(jal==1&&rd_class==0))
        for(int cancel=0;cancel<4;cancel++)begin
          reset_predictor();pc=64'h801c;
          rd=rd_class==0?0:(rd_class==1?1:(rd_class==2?5:7));
          rs1=rs_class==0?0:(rs_class==1?1:(rs_class==2?5:7));
          instruction=(32'(rd)<<7)|(jal!=0?32'h6f:((32'(rs1)<<15)|32'h67));
          if(length==2)begin
            compressed=jal!=0?16'ha001:(rd==1?16'h9002:16'h8002)|(16'(rs1)<<7);#1;
            assert(!illegal_compressed&&expanded==instruction)else $fatal(1,"CPU07_B3_COMPRESSED_LINK");
            instruction=expanded;
          end
          action=independent_hint(rd,rs1,jal!=0);
          assert(ras_hint(instruction)==action)else $fatal(1,"CPU07_B3_RAS_DECODE");
          // Train this call/return site, then build the exact requested depth
          // through other indices. No DUT state is deposited by the test.
          transaction(pc,pc+64'(length),64'hc000,CF_JUMP,ras_hint(instruction),1);
          while(stack.size()!=0)transaction(64'h901a,64'h901e,stack[stack.size()-1],CF_JUMP,RAS_POP,1);
          for(int n=0;n<depth;n++)begin
            return_pc=64'ha000+64'(n*2)+(n%2==0?2:4);
            transaction(64'ha000+64'(n*2),return_pc,64'hd000,CF_JUMP,RAS_PUSH,1);
          end
          assert(stack.size()==(depth>8?8:depth))else $fatal(1,"CPU07_B3_RAS_DEPTH");
          begin_prediction(pc,pc+64'(length),token);target=saved_next;
          if(cancel<2)begin
            if(cancel==1)target^=64'h1000;
            finish_prediction(token,CF_JUMP,ras_hint(instruction),1,target,target);
          end else begin
            flush=cancel==2;invalidate=cancel==3;@(negedge clk);flush=0;invalidate=0;
            finish_prediction(token,CF_JUMP,ras_hint(instruction),1,64'hbad0,64'hbad0);
            assert(!debug_state.pending)else $fatal(1,"CPU07_B3_CANCELLED_CALL");
          end
          // Drain all retained addresses through predictions, not merely a
          // count comparison: overflow and pop/push content matter.
          while(stack.size()!=0)transaction(64'h901a,64'h901e,stack[stack.size()-1],CF_JUMP,RAS_POP,1);
          transaction(64'h901a,64'h901e,64'hdead,CF_JUMP,RAS_POP,1);
          cells++;
          $display("CPU07_BACKLOG3_PREDICTOR_CELL id=CPU07-V010 key=depth=%0d:jal=%0d:rd=%0d:rs1=%0d:length=%0d:cancel=%0d checks=%0d lookups=%0d resolutions=%0d",
            depth,jal,rd_class,rs_class,length,cancel,predictor_checks,total_lookups,total_resolutions);
        end
  endtask
  initial begin
    void'($value$plusargs("MUTATE=%s",mutation));
    if(mutation!="")begin
      reset_predictor();transaction(64'h801c,64'h8020,64'h9000,CF_JUMP,mutation=="stack"?RAS_PUSH:RAS_NONE,1);
      transaction(64'h801c,64'h8020,64'h9000,CF_JUMP,RAS_NONE,1);
      $fatal(1,"CPU07_B3_NEGATIVE_SURVIVED");
    end
    btb_matrix();ras_matrix();
    $display("CPU07_BACKLOG3_PREDICTOR_PASS cells=%0d checks=%0d lookups=%0d resolutions=%0d stale=%0d",cells,predictor_checks,total_lookups,total_resolutions,total_stale);$finish;
  end
  initial begin #100000000;$fatal(1,"CPU07_B3_TIMEOUT");end
endmodule
