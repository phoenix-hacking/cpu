`timescale 1ns/1ps
module cpu07_tb #(parameter bit EXTERNAL_CONTROL = 0);
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  import cpu07_pkg::*;
  import cpu07_integer_ref_pkg::*;
  cpu07_uvm_if control();
  localparam logic [63:0] BASE = 64'h80000000;
  localparam int RAM_BYTES = 65536;
  localparam int PRIVATE_LINES = 8;
  logic clk;
  initial begin clk = 0; forever #5 clk = !clk; end
  logic rst_n = 0;
  logic [1:0] dual_enable = 0, prediction_enable = 0, gshare_enable = 0;
  logic [1:0][11:0] irq = '0;
  logic [63:0] timer = 0;
  logic [1:0] quiesce = 0, quiesce_done, quiesce_error, halted;
  logic dma_ready, dma_valid;
  mem_rsp_t dma_rsp;
  logic req_valid, req_ready = 0, rsp_valid = 0, rsp_ready;
  mem_req_t req;
  mem_rsp_t rsp = '0;
  retire_t retire0[2], retire1[2];
  csr_state_t csr_state[2];
  core_debug_t debug_state[2];
  coherence_event_t coherence;
  cache_entry_t cache[2][PRIVATE_LINES];
  logic [63:0] l2_hits, l2_misses, l2_writebacks;
  assign control.clk = clk;
  assign control.rst_n = rst_n;
  assign control.elapsed_cycles = 64'(cycles);
  assign control.retired_count = debug_state[0].retired + debug_state[1].retired;
  assign control.physical_pending = bus_pending;
  assign control.coherence = coherence;
  for (genvar h = 0; h < 2; h++) begin: observation
    assign control.retire0[h] = retire0[h];
    assign control.retire1[h] = retire1[h];
    assign control.core_debug[h] = debug_state[h];
    assign control.candidate_valid[h] = dut.harts[h].core.candidate_valid;
    assign control.candidate_pc[h] = dut.harts[h].core.candidate_pc;
    assign control.candidate_insn[h] = dut.harts[h].core.candidate_insn;
    assign control.candidate_len[h] = dut.harts[h].core.candidate_len;
    assign control.pair_allowed[h] = dut.harts[h].core.pair_allow;
    assign control.pair_reason[h] = dut.harts[h].core.pair_reason;
    assign control.prediction[h] = dut.harts[h].core.prediction;
    assign control.lookup_accept[h] = dut.harts[h].core.prediction_accept;
    assign control.cancel[h] = dut.harts[h].core.prediction_cancel;
    assign control.invalidate[h] = dut.harts[h].core.invalidate_predictor;
    assign control.resolve_valid[h] = dut.harts[h].core.resolve_valid;
    assign control.resolve_taken[h] = dut.harts[h].core.resolve_taken;
    assign control.resolve_trap[h] = dut.harts[h].core.resolve_trap;
    assign control.recovery[h] = dut.harts[h].core.predictor_recovery;
    assign control.resolve_next[h] = dut.harts[h].core.resolve_next_pc;
    assign control.resolve_target[h] = dut.harts[h].core.resolve_target;
    assign control.resolve_insn[h] = dut.harts[h].core.resolve_insn;
    assign control.predictor_debug[h] = dut.harts[h].core.predictor_debug;
  end
  cpu07_soc #(.RESET_PC0(BASE), .RESET_PC1(BASE + 8192), .L1_LINES(PRIVATE_LINES), .L2_LINES(32)) dut (
    .clk_i(clk), .rst_ni(rst_n), .dual_issue_enable_i(dual_enable),
    .prediction_enable_i(prediction_enable), .gshare_i(gshare_enable), .irq_i(irq), .time_i(timer),
    .quiesce_i(quiesce), .quiesce_done_o(quiesce_done), .quiesce_error_o(quiesce_error),
    .dma_req_valid_i(1'b0), .dma_req_ready_o(dma_ready), .dma_req_i('0),
    .dma_rsp_valid_o(dma_valid), .dma_rsp_ready_i(1'b1), .dma_rsp_o(dma_rsp),
    .mem_req_valid_o(req_valid), .mem_req_ready_i(req_ready), .mem_req_o(req),
    .mem_rsp_valid_i(rsp_valid), .mem_rsp_ready_o(rsp_ready), .mem_rsp_i(rsp),
    .retire0_o(retire0), .retire1_o(retire1), .csr_state_o(csr_state), .halted_o(halted),
    .debug_o(debug_state), .coherence_o(coherence), .cache_o(cache),
    .l2_hits_o(l2_hits), .l2_misses_o(l2_misses), .l2_writebacks_o(l2_writebacks)
  );
  logic unused_outputs;
  logic [1:0] unused_csr;
  assign unused_csr[0] = ^csr_state[0];
  assign unused_csr[1] = ^csr_state[1];
  assign unused_outputs = ^{dma_ready, dma_valid, dma_rsp, unused_csr, quiesce_done,
    quiesce_error, l2_hits, l2_misses, l2_writebacks, coherence, accepted_request};

  byte unsigned memory[RAM_BYTES], ledger[RAM_BYTES];
  integer_stream_model model[2];
  mem_req_t accepted_request;
  logic bus_pending = 0;
  int bus_delay = 0;
  int unsigned seed = 1, random_state = 1, max_delay = 7;
  bit no_stalls = 0;
  logic [1:0] done = 0;
  mem_req_t pending_stores0[$], pending_stores1[$];
  logic [63:0] coherence_order = 0;
  int unsigned case_number = 0, cases = 0, total_events = 0, total_pairs = 0;
  int unsigned total_predictions = 0, total_recoveries = 0, total_branches = 0;
  int unsigned total_compressed = 0, total_straddles = 0, total_loads = 0, total_stores = 0, total_m = 0, total_traps = 0;
  int unsigned bus_checks = 0, permission_checks = 0, held_requests = 0, physical_errors = 0;
  int unsigned cycles = 0;
  logic [63:0] done_cycle[2];
  logic [63:0] narrow_independent, wide_independent, narrow_chain, wide_chain;
  logic [63:0] narrow_signature[32];
  logic held_last = 0;
  mem_req_t held_payload;
  // Optional architectural transcript for the deliberately wrong predictor
  // experiment. Files contain semantic events and state, never timing/pairing.
  string arch_trace_prefix;
  integer arch_trace[2], memory_trace;
  bit trace_enabled = 0;
  logic [1:0] observed_prediction_live = 0;
  logic [63:0] observed_predicted_pc[2];
  int unsigned observed_wrong_predictions[2], observed_recoveries[2];

  function automatic int unsigned random_word();
    random_state ^= random_state << 13;
    random_state ^= random_state >> 17;
    random_state ^= random_state << 5;
    return random_state;
  endfunction
  function automatic logic [63:0] ledger_word(input logic [63:0] address);
    logic [63:0] result, aligned;
    result = 0; aligned = address & ~64'd7;
    for (int k = 0; k < 8; k++)
      if (aligned + 64'(k) >= BASE && aligned + 64'(k) < BASE + 64'(RAM_BYTES))
        result[k*8+:8] = ledger[int'(aligned + 64'(k) - BASE)];
    return result;
  endfunction

  // The physical memory endpoint mutates backing RAM only when its response
  // is accepted. Dirty private-cache data is checked by a distinct ledger at
  // the coherence serialization point, rather than assumed to be in RAM.
  initial begin : physical_memory
    logic [63:0] aligned;
    forever begin
      @(negedge clk);
      if (!rst_n) begin
        req_ready = 0; rsp_valid = 0; rsp = '0; bus_pending = 0; bus_delay = 0;
        accepted_request = '0;
      end else begin
        if (!bus_pending) rsp_valid = 0;
        req_ready = !bus_pending && (no_stalls || random_word() % 4 != 0);
        if (bus_pending && !rsp_valid) begin
          if (bus_delay != 0) bus_delay--;
          else begin
            rsp = '0;
            rsp.id = accepted_request.id;
            aligned = accepted_request.addr & ~64'd7;
            rsp.error = aligned < BASE || aligned > BASE + 64'(RAM_BYTES) - 8;
            if (!rsp.error && accepted_request.kind == MEM_READ)
              for (int k = 0; k < 8; k++) rsp.rdata[k*8+:8] = memory[int'(aligned - BASE) + k];
            rsp_valid = 1;
          end
        end
      end
      @(posedge clk);
      if (rst_n) begin
        if (rsp_valid && rsp_ready) begin
          if (rsp.error) physical_errors++;
          else if (accepted_request.kind == MEM_WRITE) begin
            aligned = accepted_request.addr & ~64'd7;
            for (int k = 0; k < 8; k++) if (accepted_request.wstrb[k])
              memory[int'(aligned - BASE) + k] = accepted_request.wdata[k*8+:8];
          end
          bus_pending = 0;
          // Clear only at the next falling edge; DUT samples this response now.
        end
        if (req_valid && req_ready) begin
          assert (!bus_pending) else $fatal(1, "CPU07_PHYSICAL_OVERLAP");
          accepted_request = req;
          bus_pending = 1;
          bus_delay = no_stalls ? 0 : int'(random_word() % (max_delay + 1));
        end
      end
    end
  end

  task automatic compare_retirement(input int hart_id, input retire_t event_data);
    mem_req_t store_request;
    retire_t architectural_event;
    logic unused_store_metadata;
    unused_store_metadata = 0;
    if (event_data.valid) begin
      assert (!done[hart_id]) else $fatal(1, "CPU07_RETIRED_AFTER_WFI");
      model[hart_id].step(event_data);
      total_events++;
      if (event_data.mem_valid && event_data.mem_write) begin
        if (hart_id == 0) begin
          assert (pending_stores0.size() != 0) else $fatal(1, "CPU07_MISSING_STORE_EVENT");
          store_request = pending_stores0.pop_front();
        end else begin
          assert (pending_stores1.size() != 0) else $fatal(1, "CPU07_MISSING_STORE_EVENT");
          store_request = pending_stores1.pop_front();
        end
        unused_store_metadata = ^store_request;
        assert (store_request.addr == event_data.mem_addr && store_request.wstrb == event_data.mem_mask &&
            ((store_request.wdata ^ event_data.mem_wdata) & model[hart_id].byte_mask(event_data.mem_mask)) == 0)
          else $fatal(1, "CPU07_STORE_OWNERSHIP");
      end
      if (trace_enabled) begin
        architectural_event = event_data;
        // Unused payload bits are not architectural state. Preserve every
        // meaningful field, including order, PC, trap and byte-mask semantics.
        if (!event_data.rd_write) begin architectural_event.rd = 0; architectural_event.rd_data = 0; end
        if (!event_data.fp_write) begin architectural_event.fd = 0; architectural_event.fd_data = 0; end
        if (!event_data.mem_valid) begin
          architectural_event.mem_write = 0; architectural_event.mem_addr = 0;
          architectural_event.mem_rdata = 0; architectural_event.mem_wdata = 0;
          architectural_event.mem_mask = 0;
        end else begin
          architectural_event.mem_rdata = event_data.mem_write ? 0 :
            event_data.mem_rdata & model[hart_id].byte_mask(event_data.mem_mask);
          architectural_event.mem_wdata = event_data.mem_write ?
            event_data.mem_wdata & model[hart_id].byte_mask(event_data.mem_mask) : 0;
        end
        if (!event_data.trap) begin architectural_event.cause = 0; architectural_event.tval = 0; end
        $fdisplay(arch_trace[hart_id], "EVENT case=%0d bits=%h", case_number, architectural_event);
      end
      if (event_data.insn == 32'h10500073 && !event_data.trap) begin
        done[hart_id] = 1;
        done_cycle[hart_id] = 64'(cycles);
      end
    end
  endtask

  initial begin : passive_checkers
    logic [63:0] old_value, new_value, aligned;
    forever begin
      @(posedge clk);
      if (!rst_n) begin
        cycles = 0; timer = 0; held_last = 0; coherence_order = 0;
        observed_prediction_live = 0;
        foreach (observed_wrong_predictions[h]) begin
          observed_wrong_predictions[h] = 0; observed_recoveries[h] = 0;
          observed_predicted_pc[h] = 0;
        end
      end else begin
        cycles++;
        timer++;
        if (!EXTERNAL_CONTROL) begin
        if (trace_enabled) begin
          // Observe the actual accepted prediction and its later resolution;
          // the experiment does not infer redirects from the injected value.
          for (int h = 0; h < 2; h++) begin
            if (control.cancel[h] || control.invalidate[h]) observed_prediction_live[h] = 0;
            else if (control.resolve_valid[h] && observed_prediction_live[h]) begin
              if (observed_predicted_pc[h] != control.resolve_next[h]) begin
                observed_wrong_predictions[h]++;
                assert (control.recovery[h]) else $fatal(1, "CPU07_OBSERVED_RECOVERY_MISSING");
              end
              if (control.recovery[h]) observed_recoveries[h]++;
              observed_prediction_live[h] = 0;
            end else if (control.lookup_accept[h] && control.prediction[h].valid) begin
              assert (!observed_prediction_live[h]) else $fatal(1, "CPU07_OBSERVED_PREDICTION_OVERLAP");
              observed_prediction_live[h] = 1;
              observed_predicted_pc[h] = control.prediction[h].next_pc;
            end
          end
        end
        if (held_last) assert (req_valid && req == held_payload) else $fatal(1, "CPU07_HELD_MEMORY_REQUEST");
        held_last = req_valid && !req_ready;
        if (held_last) begin held_payload = req; held_requests++; end
        end
        #1;
        if (EXTERNAL_CONTROL) begin
          for (int h = 0; h < 2; h++) begin
            if (retire0[h].valid && !retire0[h].trap && retire0[h].insn == 32'h10500073) done[h] = 1;
            if (retire1[h].valid && !retire1[h].trap && retire1[h].insn == 32'h10500073) done[h] = 1;
          end
        end else begin
        if (coherence.valid) begin
          assert (coherence.serial == coherence_order && coherence.master < 2)
            else $fatal(1, "CPU07_COHERENCE_IDENTITY");
          coherence_order++;
          if (!coherence.response.error) begin
            old_value = ledger_word(coherence.request.addr);
            assert (coherence.old_word == old_value && coherence.response.rdata == old_value)
              else $fatal(1, "CPU07_COHERENCE_VALUE case=%0d master=%0d address=%h actual=%h expected=%h",
                case_number, coherence.master, coherence.request.addr, coherence.old_word, old_value);
            new_value = old_value;
            if (coherence.request.kind == MEM_WRITE) begin
              aligned = coherence.request.addr & ~64'd7;
              for (int k = 0; k < 8; k++) if (coherence.request.wstrb[k]) begin
                new_value[k*8+:8] = coherence.request.wdata[k*8+:8];
                ledger[int'(aligned - BASE) + k] = coherence.request.wdata[k*8+:8];
              end
              if (coherence.master == 0) pending_stores0.push_back(coherence.request);
              else pending_stores1.push_back(coherence.request);
            end
            assert (coherence.new_word == new_value) else $fatal(1, "CPU07_COHERENCE_UPDATE");
          end
          bus_checks++;
        end
        for (int i = 0; i < PRIVATE_LINES; i++) begin
          for (int j = 0; j < PRIVATE_LINES; j++) begin
            if (cache[0][i].state != MSI_I && cache[1][j].state != MSI_I && cache[0][i].base == cache[1][j].base)
              assert (cache[0][i].state == MSI_S && cache[1][j].state == MSI_S)
                else $fatal(1, "CPU07_MULTIPLE_CACHE_OWNERS");
          end
        end
        permission_checks++;
        for (int h = 0; h < 2; h++) begin
          if (retire1[h].valid) begin
            assert (retire0[h].valid && !retire0[h].trap && !retire1[h].trap)
              else $fatal(1, "CPU07_PASSIVE_RETIRE_PREFIX");
            total_pairs++;
          end
          compare_retirement(h, retire0[h]);
          compare_retirement(h, retire1[h]);
        end
        end
      end
    end
  end

  function automatic logic [31:0] ei(input int opcode, rd, f3, rs1, immediate);
    assert (opcode >= 0 && opcode < 128 && rd >= 0 && rd < 32 && f3 >= 0 && f3 < 8 &&
      rs1 >= 0 && rs1 < 32 && immediate >= -2048 && immediate < 4096) else $fatal(1, "bad I encoding");
    return {12'(immediate), 5'(rs1), 3'(f3), 5'(rd), 7'(opcode)};
  endfunction
  function automatic logic [31:0] er(input int opcode, rd, f3, rs1, rs2, f7 = 0);
    assert (opcode >= 0 && opcode < 128 && rd >= 0 && rd < 32 && f3 >= 0 && f3 < 8 &&
      rs1 >= 0 && rs1 < 32 && rs2 >= 0 && rs2 < 32 && f7 >= 0 && f7 < 128) else $fatal(1, "bad R encoding");
    return {7'(f7), 5'(rs2), 5'(rs1), 3'(f3), 5'(rd), 7'(opcode)};
  endfunction
  function automatic logic [31:0] es(input int f3, rs1, rs2, immediate);
    logic [11:0] value;
    assert (f3 >= 0 && f3 < 8 && rs1 >= 0 && rs1 < 32 && rs2 >= 0 && rs2 < 32 &&
      immediate >= -2048 && immediate < 4096) else $fatal(1, "bad S encoding");
    value = 12'(immediate);
    return {value[11:5], 5'(rs2), 5'(rs1), 3'(f3), value[4:0], 7'h23};
  endfunction
  function automatic logic [31:0] eb(input int f3, rs1, rs2, displacement);
    logic [12:0] value;
    value = 13'(displacement);
    assert (f3 >= 0 && f3 < 8 && rs1 >= 0 && rs1 < 32 && rs2 >= 0 && rs2 < 32 &&
      displacement >= -4096 && displacement < 4096 && value[0] == 0) else $fatal(1, "bad B encoding");
    return {value[12], value[10:5], 5'(rs2), 5'(rs1), 3'(f3), value[4:1], value[11], 7'h63};
  endfunction
  function automatic logic [31:0] ej(input int rd, displacement);
    logic [20:0] value;
    value = 21'(displacement);
    assert (rd >= 0 && rd < 32 && displacement >= -1048576 && displacement < 1048576 && value[0] == 0)
      else $fatal(1, "bad J encoding");
    return {value[20], value[10:1], value[11], value[19:12], 5'(rd), 7'h6f};
  endfunction
  task automatic emit32(ref int cursor, input logic [31:0] instruction);
    for (int k = 0; k < 4; k++) memory[cursor+k] = instruction[k*8+:8];
    cursor += 4;
  endtask
  task automatic emit16(ref int cursor, input logic [15:0] instruction);
    memory[cursor] = instruction[7:0]; memory[cursor+1] = instruction[15:8]; cursor += 2;
  endtask
  task automatic compressed_add(ref int cursor, input int rd, immediate, operation = 0);
    logic [5:0] value;
    assert (rd >= 0 && rd < 32 && immediate >= -32 && immediate < 32 && operation >= 0 && operation < 8)
      else $fatal(1, "bad C encoding");
    value = 6'(immediate);
    emit16(cursor, {3'(operation), value[5], 5'(rd), value[4:0], 2'b01});
  endtask

  task automatic build_program(input int hart_id, scenario, input bit active);
    int cursor, start, loop_pc, target, temporary, function_pc, second_function;
    int random_kind, random_rd, random_rs1, random_rs2, random_f3;
    logic [31:0] replacement;
    start = hart_id * 8192;
    cursor = start;
    if (!active) begin emit32(cursor, 32'h10500073); return; end
    emit32(cursor, 32'h00001f97); // AUIPC x31,+4096: this hart's trap handler.
    emit32(cursor, ei('h73, 0, 1, 31, 'h305));
    emit32(cursor, 32'h0000ca17); // AUIPC x20,+49152.
    emit32(cursor, ei('h13, 20, 0, 20, -8));
    emit32(cursor, ei('h73, 21, 2, 0, 'hf14));
    emit32(cursor, ei('h13, 0, 0, 0, 0));
    emit32(cursor, ei('h13, 5, 0, 0, -7));
    emit32(cursor, ei('h13, 6, 0, 0, 3));
    // Populate a real control-flow tag before each directed architectural
    // fault, so trap invalidation must remove existing predictor context.
    if (scenario inside {10, 11, 12}) begin
      emit32(cursor, eb(0, 5, 5, 8));
      emit32(cursor, ei('h13, 29, 0, 0, 123));
    end
    case (scenario)
      0: for (int k = 0; k < 64; k++) begin
        emit32(cursor, ei('h13, 8, 0, 5, k));
        emit32(cursor, ei('h13, 9, 0, 6, k+1));
      end
      1: for (int k = 0; k < 64; k++) begin
        emit32(cursor, ei('h13, 5, 0, 5, 1));
        emit32(cursor, er('h33, 6, 0, 5, 6));
      end
      2: for (int k = 0; k < 32; k++) begin
        emit32(cursor, ei('h13, 8, 0, 5, k));
        emit32(cursor, ei('h13, 8, 0, 6, k+1));
      end
      3: for (int k = 0; k < 32; k++) begin
        emit32(cursor, er('h33, 8, 0, 5, 6));
        emit32(cursor, ei('h13, 5, 0, 0, k));
      end
      4: begin
        // Shift the repeating mixed-length block by four bytes. Each 32-bit
        // instruction then begins at offset six and crosses a fetch word.
        emit32(cursor, ei('h13, 0, 0, 0, 0));
        for (int k = 0; k < 24; k++) begin
        compressed_add(cursor, 7, k % 16, 2);
        emit32(cursor, ei('h1b, 8, 0, 6, k));
        compressed_add(cursor, 7, 1);
        compressed_add(cursor, 9, -1, 2);
        emit32(cursor, er('h3b, 10, 0, 5, 6));
        compressed_add(cursor, 9, 1, 1);
        end
      end
      5: for (int k = 0; k < 24; k++) begin
        emit32(cursor, er('h33, 8, k % 8, 5, 6, 1));
        emit32(cursor, ei('h13, 9, 0, 6, k));
        emit32(cursor, er('h3b, 10, k % 5 == 0 ? 0 : 3 + k % 5, 5, k % 3 == 0 ? 0 : 6, 1));
      end
      6: begin
        emit32(cursor, es(0, 20, 5, 0)); emit32(cursor, ei('h03, 8, 0, 20, 0));
        emit32(cursor, es(1, 20, 5, 2)); emit32(cursor, ei('h03, 9, 1, 20, 2));
        emit32(cursor, es(2, 20, 5, 4)); emit32(cursor, ei('h03, 10, 2, 20, 4));
        emit32(cursor, es(3, 20, 5, 8)); emit32(cursor, ei('h03, 11, 3, 20, 8));
        emit32(cursor, ei('h03, 12, 4, 20, 0)); emit32(cursor, ei('h03, 13, 5, 20, 2));
        emit32(cursor, ei('h03, 14, 6, 20, 4));
      end
      7: begin
        emit32(cursor, ei('h13, 7, 0, 0, 20)); loop_pc = cursor;
        emit32(cursor, ei('h13, 8, 0, 8, 3)); emit32(cursor, ei('h13, 9, 0, 9, 5));
        emit32(cursor, ei('h13, 7, 0, 7, -1)); emit32(cursor, eb(1, 7, 0, loop_pc-cursor));
        emit32(cursor, eb(0, 5, 5, 8)); emit32(cursor, es(3, 20, 5, 0));
        emit32(cursor, ej(0, 8)); emit32(cursor, es(3, 20, 6, 0));
      end
      8: begin
        function_pc = start + 'h800; second_function = start + 'h900;
        emit32(cursor, ei('h13, 7, 0, 0, 12)); loop_pc = cursor;
        emit32(cursor, ej(1, function_pc-cursor));
        emit32(cursor, ei('h13, 7, 0, 7, -1)); emit32(cursor, eb(1, 7, 0, loop_pc-cursor));
        temporary = function_pc;
        emit32(temporary, ei('h13, 12, 0, 12, 1)); emit32(temporary, ei('h13, 13, 0, 13, 2));
        emit32(temporary, ej(5, second_function-temporary)); emit32(temporary, ei('h67, 0, 0, 1, 0));
        temporary = second_function;
        emit32(temporary, ei('h13, 15, 0, 15, 3)); emit16(temporary, 16'h8282); // C.JR x5.
        // Exercise every finite RAS depth and overflow in the real core.
        // Each nested frame saves the architectural link in a different GPR;
        // correctness remains independent of whether the predictor retains it.
        emit32(cursor, ej(1, start+'ha00-cursor));
        for(int depth=0;depth<9;depth++)begin
          temporary=start+'ha00+depth*'h40;
          if(depth<8)begin
            emit32(temporary, ei('h13, 8+depth, 0, 1, 0));
            emit32(temporary, ej(1, start+'ha00+(depth+1)*'h40-temporary));
            emit32(temporary, ei('h13, 1, 0, 8+depth, 0));
          end
          emit32(temporary, ei('h67, 0, 0, 1, 0));
        end
      end
      9: begin
        emit32(cursor, ei('h13, 7, 0, 0, 16)); loop_pc = cursor;
        for (int k = 0; k < 4; k++) begin
          emit32(cursor, eb(k % 2, 5, 5, 8)); emit32(cursor, ei('h13, 8, 0, 8, 1));
          repeat (6) emit32(cursor, ei('h13, 0, 0, 0, 0));
        end
        emit32(cursor, ei('h13, 7, 0, 7, -1)); emit32(cursor, eb(1, 7, 0, loop_pc-cursor));
        // A binary de Bruijn pattern visits every four-bit committed history.
        // The skipped instruction makes taken/not-taken behavior observable to
        // the architectural PC oracle; history is never sampled synthetically.
        for(int k=0;k<32;k++)begin
          emit32(cursor, eb(((16'h09af>>(15-k%16))&16'h1)!=0?0:1, 0, 0, 8));
          emit32(cursor, ei('h13, 8, 0, 8, 1));
        end
      end
      10: begin
        while (cursor % 8 != 0) emit16(cursor, 16'h0001);
        emit32(cursor, ei('h13, 8, 0, 0, 55)); emit32(cursor, 32'hffffffff);
        emit32(cursor, es(3, 20, 5, 0));
      end
      11: begin
        while (cursor % 8 != 0) emit16(cursor, 16'h0001);
        emit32(cursor, 32'hffffffff); emit32(cursor, ei('h13, 8, 0, 0, 99));
        emit32(cursor, es(3, 20, 5, 0));
      end
      12: begin
        emit32(cursor, ei('h13, 8, 0, 0, 44)); emit32(cursor, es(3, 20, 5, 1));
        emit32(cursor, es(3, 20, 6, 0));
      end
      13: begin
        replacement = ei('h13, 8, 0, 0, 77);
        emit32(cursor, {replacement[31:12], 5'd5, 7'h37});
        emit32(cursor, ei('h13, 5, 0, 5, int'({20'b0, replacement[11:0]})));
        temporary = cursor;
        emit32(cursor, {20'd0, 5'd17, 7'h17});
        target = start + 'h700;
        emit32(cursor, ei('h13, 17, 0, 17, target-temporary));
        emit32(cursor, es(2, 17, 5, 0)); emit32(cursor, 32'h0000100f);
        emit32(cursor, ej(0, target-cursor));
        temporary = target;
        emit32(temporary, ei('h13, 8, 0, 0, 11)); emit32(temporary, 32'h10500073);
      end
      14: for (int k = 0; k < 160; k++) begin
        random_kind = int'(random_word() % 4);
        random_rd = 5 + int'(random_word() % 15);
        random_rs1 = 5 + int'(random_word() % 15);
        random_rs2 = 5 + int'(random_word() % 15);
        random_f3 = int'(random_word() % 8);
        if (random_kind == 0) emit32(cursor, er('h33, random_rd, random_f3, random_rs1, random_rs2));
        else if (random_kind == 1) emit32(cursor, ei('h13, random_rd, 0, random_rs1, int'(random_word() % 4096)));
        else if (random_kind == 2) emit32(cursor, ei('h1b, random_rd, 0, random_rs1, int'(random_word() % 4096)));
        else emit32(cursor, er('h3b, random_rd, k % 3 == 0 ? 0 : k % 3 == 1 ? 1 : 5, random_rs1, random_rs2));
      end
      15: begin
        target = RAM_BYTES - 4 - hart_id * 16;
        temporary = target;
        emit32(temporary, ej(0, cursor+4-target));
        emit32(cursor, ej(0, target-cursor));
      end
      default: $fatal(1, "unknown CPU7 scenario");
    endcase
    if (!(scenario inside {10, 11, 12, 13})) begin
      emit32(cursor, es(3, 20, 8, 16));
      emit32(cursor, 32'h0000100f);
    end
    emit32(cursor, 32'h10500073);
    temporary = start + 'h1000;
    emit32(temporary, ei('h13, 30, 0, 0, 99));
    emit32(temporary, 32'h10500073);
  endtask

  task automatic run_case(input int scenario, input bit wide, predicting, use_gshare, both_harts);
    csr_state_t architectural_csr;
    logic [63:0] architectural_register;
    @(negedge clk);
    rst_n = 0;
    done = 0; quiesce = 0;
    pending_stores0.delete(); pending_stores1.delete();
    foreach (memory[k]) memory[k] = 0;
    // Make the optional metamorphic campaign's program stream independent of
    // any number of memory/prediction cycles in the preceding case.
    if (trace_enabled) random_state = seed ^ (32'h9e3779b9 * (case_number + 1));
    build_program(0, scenario, 1);
    build_program(1, scenario, both_harts);
    foreach (memory[k]) ledger[k] = memory[k];
    for (int h = 0; h < 2; h++) begin
      model[h].reset(BASE + 64'(h * 8192), 64'(h));
      for (int k = 0; k < RAM_BYTES; k++) if (memory[k] != 0)
        model[h].memory[BASE + 64'(k)] = memory[k];
      done_cycle[h] = 0;
    end
    dual_enable = {2{wide}};
    prediction_enable = {2{predicting}};
    gshare_enable = {2{use_gshare}};
    repeat (4) @(negedge clk);
    rst_n = 1;
    for (int watchdog = 0; watchdog < 300000; watchdog++) begin
      @(negedge clk);
      if (&done && &halted) break;
      if (watchdog == 299999) $fatal(1, "CPU07_WATCHDOG case=%0d pc0=%h pc1=%h done=%b", case_number, model[0].pc, model[1].pc, done);
    end
    assert (pending_stores0.size() == 0 && pending_stores1.size() == 0)
      else $fatal(1, "CPU07_UNRETIRED_STORE_EFFECT");
    for (int h = 0; h < 2; h++) begin
      total_predictions += int'(debug_state[h].predictor.lookups);
      total_recoveries += int'(debug_state[h].predictor.recoveries);
      total_branches += model[h].branches;
      total_compressed += model[h].compressed;
      total_straddles += model[h].straddles;
      total_loads += model[h].loads;
      total_stores += model[h].stores;
      total_m += model[h].multiplies;
      total_traps += model[h].traps;
      if (!wide) assert (debug_state[h].pairs == 0) else $fatal(1, "CPU07_DISABLED_PAIR");
    end
    if (scenario == 0 && !both_harts && !predicting) begin
      if (!wide) begin
        narrow_independent = done_cycle[0];
        foreach (narrow_signature[k]) narrow_signature[k] = model[0].x[k];
      end else begin
        wide_independent = done_cycle[0];
        foreach (narrow_signature[k]) assert (narrow_signature[k] == model[0].x[k]) else $fatal(1, "CPU07_WIDTH_METAMORPHIC");
        assert (debug_state[0].pairs >= 60) else $fatal(1, "CPU07_PAIR_STRENGTH");
      end
    end
    if (scenario == 1 && !both_harts && !predicting) begin
      if (!wide) narrow_chain = done_cycle[0];
      else wide_chain = done_cycle[0];
    end
    if (trace_enabled) begin
      for (int h = 0; h < 2; h++) begin
        architectural_csr = csr_state[h];
        // Performance counters intentionally change under bad prediction.
        // minstret is retained; mcycle is the only omitted CSR field.
        architectural_csr.mcycle = 0;
        $fwrite(arch_trace[h], "STATE case=%0d events=%0d pc=%h csr=%h registers=",
          case_number, model[h].events, model[h].pc, architectural_csr);
        for (int r = 0; r < 32; r++) begin
          architectural_register = h == 0 ? dut.harts[0].core.engine.x[r] : dut.harts[1].core.engine.x[r];
          assert (architectural_register == model[h].x[r]) else $fatal(1, "CPU07_FINAL_REGISTER_MISMATCH");
          $fwrite(arch_trace[h], "%h", architectural_register);
        end
        $fwrite(arch_trace[h], "\n");
        assert (observed_wrong_predictions[h] == observed_recoveries[h] &&
          64'(observed_recoveries[h]) == debug_state[h].predictor.recoveries)
          else $fatal(1, "CPU07_RECOVERY_OBSERVATION_MISMATCH");
      end
      // The coherent byte ledger includes dirty private-cache bytes that have
      // not reached backing RAM; its updates are independently checked above.
      $fwrite(memory_trace, "MEMORY case=%0d bytes=", case_number);
      foreach (ledger[k]) $fwrite(memory_trace, "%02x", ledger[k]);
      $fwrite(memory_trace, "\n");
      $display("CPU07_ARCH_TRACE case=%0d wrong_predictions=%0d observed_recoveries=%0d",
        case_number, observed_wrong_predictions[0] + observed_wrong_predictions[1],
        observed_recoveries[0] + observed_recoveries[1]);
    end
    $display("CPU07_CASE_PASS case=%0d scenario=%0d wide=%0d prediction=%0d gshare=%0d smp=%0d events=%0d pairs=%0d cycles0=%0d cycles1=%0d recoveries=%0d",
      case_number, scenario, wide, predicting, use_gshare, both_harts,
      model[0].events+model[1].events, debug_state[0].pairs+debug_state[1].pairs,
      done_cycle[0], done_cycle[1], debug_state[0].predictor.recoveries+debug_state[1].predictor.recoveries);
    cases++; case_number++;
  endtask

  initial begin
    for (int h = 0; h < 2; h++) model[h] = new;
    if (!EXTERNAL_CONTROL) begin
    control.ready = 0; control.prepared = 0; control.finished = 0; control.aborted = 0;
    void'($value$plusargs("SEED=%d", seed));
    void'($value$plusargs("MAX_DELAY=%d", max_delay));
    no_stalls = $test$plusargs("NO_STALLS");
    trace_enabled = $value$plusargs("ARCH_TRACE=%s", arch_trace_prefix);
    if (trace_enabled) begin
      for (int h = 0; h < 2; h++) begin
        arch_trace[h] = $fopen($sformatf("%s.hart%0d.trace", arch_trace_prefix, h), "w");
        assert (arch_trace[h] != 0) else $fatal(1, "CPU07_TRACE_FILE_OPEN");
      end
      memory_trace = $fopen({arch_trace_prefix, ".memory.trace"}, "w");
      assert (memory_trace != 0) else $fatal(1, "CPU07_TRACE_FILE_OPEN");
    end
    random_state = seed == 0 ? 1 : seed;
    run_case(0, 0, 0, 0, 0);
    run_case(0, 1, 0, 0, 0);
    run_case(1, 0, 0, 0, 0);
    run_case(1, 1, 0, 0, 0);
    for (int scenario = 0; scenario < 16; scenario++) begin
      run_case(scenario, 1, 1, 0, 0);
      run_case(scenario, 1, 1, 1, 1);
    end
    assert (cases == 36 && total_pairs > 200 && total_predictions > 500 && total_recoveries > 10 &&
        total_compressed > 100 && total_straddles >= 144 && total_loads >= 21 && total_m >= 100 && total_traps == 9)
      else $fatal(1, "CPU07_CAMPAIGN_STRENGTH cases=%0d pairs=%0d predictions=%0d recoveries=%0d C=%0d straddles=%0d loads=%0d M=%0d traps=%0d",
        cases, total_pairs, total_predictions, total_recoveries, total_compressed, total_straddles, total_loads, total_m, total_traps);
    $display("CPU07_WIDTH_EXPERIMENT independent_cycles_one=%0d independent_cycles_two=%0d dependency_cycles_one=%0d dependency_cycles_two=%0d",
      narrow_independent, wide_independent, narrow_chain, wide_chain);
    $display("CPU07_FAST_PASS cases=%0d events=%0d pairs=%0d predictions=%0d recoveries=%0d branches=%0d compressed=%0d straddles=%0d loads=%0d stores=%0d muldiv=%0d traps=%0d bus_checks=%0d permission_checks=%0d held=%0d physical_errors=%0d seed=%0d",
      cases, total_events, total_pairs, total_predictions, total_recoveries, total_branches,
      total_compressed, total_straddles, total_loads, total_stores, total_m, total_traps, bus_checks, permission_checks,
      held_requests, physical_errors, seed);
    if (trace_enabled) begin
      foreach (arch_trace[h]) $fclose(arch_trace[h]);
      $fclose(memory_trace);
    end
    $finish;
    end
  end

  initial begin : external_driver_endpoint
    if (EXTERNAL_CONTROL) begin
      control.ready = 1; control.prepared = 0; control.finished = 0; control.aborted = 0;
      forever begin
        @(negedge clk);
        if (control.request && control.ready) begin
          control.ready = 0;
          rst_n = 0; done = 0; quiesce = 0;
          random_state = control.seed == 0 ? 1 : control.seed;
          max_delay = control.max_delay; no_stalls = 0;
          dual_enable = {2{control.dual}};
          prediction_enable = {2{control.predict}};
          gshare_enable = {2{control.gshare}};
          foreach (memory[k]) memory[k] = 0;
          build_program(0, int'(control.scenario), 1);
          build_program(1, int'(control.scenario), control.smp);
          foreach (memory[k]) control.image[k] = memory[k];
          repeat (4) @(negedge clk);
          control.prepared = 1;
          while (!control.start) @(negedge clk);
          control.prepared = 0;
          rst_n = 1;
          for (int watchdog = 0; watchdog < 300000; watchdog++) begin
            @(negedge clk);
            // The driver may have observed an earlier pending request. Hold
            // its abort until memory is actually outstanding at this edge.
            if (control.abort_request && bus_pending) begin
              control.aborted = 1;
              rst_n = 0;
              break;
            end
            if (&done && &halted) break;
            if (watchdog == 299999) $fatal(1, "CPU07_UVM_FIXTURE_TIMEOUT");
          end
          control.finished = 1;
          while (control.request) @(negedge clk);
          rst_n = 0;
          control.finished = 0; control.aborted = 0; control.ready = 1;
        end
      end
    end
  end
endmodule
