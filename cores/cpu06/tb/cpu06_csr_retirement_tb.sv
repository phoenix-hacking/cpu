`timescale 1ns/1ps
// Execute fixed instruction streams through the actual core.
// Direct architectural expectations are independent of the shared ISA model.
module cpu06_csr_retirement_tb;
  localparam int STAGE = 6;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  localparam logic [63:0] BASE = 64'h8000_0000;
  bit clk;
  initial begin clk = 0; forever #5 clk = !clk; end
  logic rst_n = 0, active = 0, done = 0, external_seip = 0;
  logic [63:0] time_value;
  logic req_valid, req_ready, rsp_valid, rsp_ready, reservation_clear, halted;
  mem_req_t request, pending_request;
  mem_rsp_t response;
  retire_t first, second;
  csr_state_t csr_state;
  logic [11:0] irq;
  logic [1:0][11:0] hart_irq;
  int active_hart = 0, family = 0, form = 0;
  int unsigned seed = 1, max_delay = 7, cycles, delay_left;
  int unsigned cases = 0, events = 0, requests, checks = 0;
  int word_count, expected_step;
  logic [63:0] expected_order;
  logic [31:0] words[128];
  byte unsigned memory[1024];
  bit pending;
  logic [63:0] tested_pc, readback_pc, final_pc;
  logic [63:0] expected_readback;
  logic [5:0] sip_forms_seen[2], seip_forms_seen[2], software_forms_seen[2];
  logic [1:0] priority_seen;

  always_comb begin
    irq = 0; irq[9] = external_seip;
    hart_irq = 0; hart_irq[active_hart] = irq;
  end
  logic [1:0] hart_reset, quiesce_done, quiesce_error, hhalted, msip;
  retire_t retired[2];
  csr_state_t states[2];
  cpu06_pkg::coherence_event_t coherence;
  cpu06_pkg::cache_entry_t entries[2][2];
  logic [63:0] l2_hits, l2_misses, l2_writebacks;
  assign hart_reset = active_hart == 0 ? 2'b10 : 2'b01;
  cpu06_core #(.RESET_PC(BASE), .L1_LINES(2), .L2_LINES(4)) dut (
    .clk_i(clk), .rst_ni(rst_n), .irq_i(hart_irq), .time_i(time_value),
    .hart_reset_i(hart_reset), .quiesce_i(2'b00), .quiesce_done_o(quiesce_done),
    .quiesce_error_o(quiesce_error), .dma_req_valid_i(1'b0), .dma_req_ready_o(),
    .dma_req_i('0), .dma_rsp_valid_o(), .dma_rsp_ready_i(1'b1), .dma_rsp_o(),
    .mem_req_valid_o(req_valid), .mem_req_ready_i(req_ready), .mem_req_o(request),
    .mem_rsp_valid_i(rsp_valid), .mem_rsp_ready_o(rsp_ready), .mem_rsp_i(response),
    .retire_o(retired), .csr_state_o(states), .halted_o(hhalted), .msip_o(msip),
    .event_o(coherence), .cache_o(entries), .l2_hits_o(l2_hits),
    .l2_misses_o(l2_misses), .l2_writebacks_o(l2_writebacks)
  );
  assign first = retired[active_hart];
  assign second = '0;
  assign csr_state = states[active_hart];
  assign halted = hhalted[active_hart];
  assign reservation_clear = 0;
  always @(negedge clk) if (rst_n && active)
    assert (!retired[1-active_hart].valid)
      else $fatal(1, "INHERITED_CSR_HELD_HART");

  function automatic logic [31:0] csr_insn(input int address, operation, rd, source);
    return (32'(address) << 20) | (32'(source) << 15) | (32'(operation) << 12) |
           (32'(rd) << 7) | 32'h73;
  endfunction
  function automatic logic [31:0] addi(input int rd, rs1, immediate);
    return (32'(immediate & 4095) << 20) | (32'(rs1) << 15) | (32'(rd) << 7) | 32'h13;
  endfunction
  task automatic emit(input logic [31:0] insn);
    words[word_count] = insn;
    for (int b = 0; b < 4; b++) memory[4*word_count+b] = insn[8*b+:8];
    word_count++;
  endtask
  task automatic require(input bit condition, input string failure);
    checks++;
    if (!condition) $fatal(1, "%s stage=%0d hart=%0d family=%0d form=%0d step=%0d",
                          failure, STAGE, active_hart, family, form, expected_step);
  endtask

  task automatic check_retirement(input retire_t r);
    logic [63:0] expected_pc;
    if (!r.valid) return;
    events++;
    require(!done && r.order == expected_order, "INHERITED_CSR_ORDER");
    expected_order++;
    require(!r.mem_valid && !r.mem_write && !r.fp_write, "INHERITED_CSR_UNEXPECTED_EFFECT");
    if (family == 2 && r.trap) begin
      require(expected_step == word_count && r.pc == BASE+128 && r.interrupt_taken &&
              r.cause == 64'h8000_0000_0000_0001 && r.next_pc == BASE+256 &&
              r.privilege == PRIV_S && !r.rd_write &&
              csr_state.privilege == PRIV_M && csr_state.mepc == BASE+128 &&
              csr_state.mcause == 64'h8000_0000_0000_0001,
              "INHERITED_CSR_INTERRUPT_PRIVILEGE_PRIORITY");
      priority_seen[active_hart] = 1;
      done = 1;
      return;
    end
    expected_pc = BASE + 64'(4*expected_step);
    require(expected_step < word_count && r.pc == expected_pc &&
            r.insn == words[expected_step] && r.length == 4,
            "INHERITED_CSR_INSTRUCTION_STREAM");
    if (r.pc == final_pc) begin
      require(family != 2 && r.trap && !r.interrupt_taken && r.cause == 3 && !r.rd_write,
              "INHERITED_CSR_FINAL_TRAP");
      done = 1;
    end else begin
      require(!r.trap && !r.interrupt_taken, "INHERITED_CSR_UNEXPECTED_TRAP");
      if (r.pc == tested_pc) begin
        require(r.rd_write && r.rd == 3, "INHERITED_CSR_OLD_VALUE_OWNER");
        if (family == 0)
          require(r.rd_data == 0, "INHERITED_CSR_UNDELEGATED_SIP_READ");
        else begin
          require(r.rd_data == 512, "INHERITED_CSR_EXTERNAL_SEIP_READ");
          // The read value observes the external level. Its disappearance must
          // not reveal a software-pending bit accidentally latched by RMW.
          external_seip = 0;
        end
      end
      if (r.pc == readback_pc) begin
        require(r.rd_write && r.rd == 4 && r.rd_data == expected_readback,
                family == 0 ? "INHERITED_CSR_HIDDEN_SSIP_PRESERVATION" :
                family == 1 ? "INHERITED_CSR_SEIP_RMW_NO_LATCH" :
                              "INHERITED_CSR_SEIP_SOURCE_BIT");
        if (family == 0) sip_forms_seen[active_hart][form] = 1;
        else if (family == 1) seip_forms_seen[active_hart][form] = 1;
        else software_forms_seen[active_hart][form] = 1;
      end
    end
    expected_step++;
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      pending = 0; delay_left = 0; time_value = 0; response = '0;
    end else if (active) begin
      cycles++; time_value++;
      if (req_valid && req_ready) begin
        require(!pending && request.kind == MEM_READ && request.addr >= BASE &&
                request.addr < BASE+1024, "INHERITED_CSR_MEMORY_REQUEST");
        pending_request = request;
        pending = 1;
        delay_left = max_delay == 0 ? 0 : (cycles*7 + seed) % (max_delay+1);
        response = '0; response.id = request.id;
        for (int b = 0; b < 8; b++)
          response.rdata[8*b+:8] = memory[int'((request.addr & ~64'd7)-BASE)+b];
        requests++;
      end
      if (rsp_valid && rsp_ready) begin
        require(pending && response.id == pending_request.id, "INHERITED_CSR_MEMORY_RESPONSE");
        pending = 0;
      end
      #1;
      check_retirement(first);
      check_retirement(second);
    end
  end
  always @(negedge clk) begin
    if (!rst_n || !active) begin req_ready = 0; rsp_valid = 0; end
    else begin
      req_ready = !pending && (max_delay == 0 || cycles % 5 != 1);
      if (pending && delay_left != 0) delay_left--;
      rsp_valid = pending && delay_left == 0;
    end
  end

  task automatic prepare_program(input int selected_family, selected_form);
    int operation;
    family = selected_family; form = selected_form;
    operation = form < 3 ? form+1 : form+2;
    word_count = 0; expected_step = 0; expected_order = 0;
    tested_pc = '1; readback_pc = '1; final_pc = '1;
    foreach (memory[i]) memory[i] = 0;
    if (family == 0) begin
      emit(addi(1, 0, 4)); emit(addi(2, 0, 2));
      emit(csr_insn('h303, 1, 0, 0)); // No interrupt delegation.
      emit(csr_insn('h344, 1, 0, 2)); // Set software SSIP in MIP.
      tested_pc = BASE+64'(4*word_count);
      emit(csr_insn('h144, operation, 3, form < 3 ? 1 : 4));
      readback_pc = BASE+64'(4*word_count);
      emit(csr_insn('h344, 2, 4, 0));
      expected_readback = 2;
    end else if (family == 1) begin
      emit(addi(1, 0, 2));
      emit(csr_insn('h344, 1, 0, 0)); // Clear software pending bits.
      tested_pc = BASE+64'(4*word_count);
      emit(csr_insn('h344, operation, 3, form < 3 ? 1 : 2));
      readback_pc = BASE+64'(4*word_count);
      emit(csr_insn('h344, 2, 4, 0));
      expected_readback = operation == 3 || operation == 7 ? 0 : 2;
    end else if (family == 2) begin
      emit(32'h00000097); // AUIPC x1,0 => BASE.
      emit(addi(2, 1, 256)); emit(csr_insn('h305, 1, 0, 2));
      emit(addi(2, 1, 512)); emit(csr_insn('h105, 1, 0, 2));
      emit(addi(2, 1, 128)); emit(csr_insn('h341, 1, 0, 2));
      emit(addi(2, 0, 512)); emit(csr_insn('h303, 1, 0, 2)); // Delegate SEI only.
      emit(addi(2, 0, 514)); emit(csr_insn('h304, 1, 0, 2)); // Enable SSI and SEI.
      emit(addi(2, 0, 2)); emit(csr_insn('h344, 1, 0, 2)); // Machine-target SSI pending.
      emit(32'h000011b7); // LUI x3,1.
      emit(32'h0011d193); // SRLI x3,x3,1 => MPP=S.
      emit(32'h0021e193); // ORI x3,x3,2 => SIE=1.
      emit(csr_insn('h300, 1, 0, 3));
      emit(32'h30200073); // MRET: now both target privileges are eligible.
    end else begin
      // Register operations can explicitly set/clear source bit 9. Use both
      // old software-pending values and rd==rs1; the source (514) differs from
      // the old CSR read (512), so architectural read/write aliasing matters.
      operation = 1 + form % 3;
      emit(addi(3, 0, 514));
      emit(addi(2, 0, form >= 3 ? 512 : 0));
      emit(csr_insn('h344, 1, 0, 2));
      tested_pc = BASE+64'(4*word_count);
      emit(csr_insn('h344, operation, 3, 3));
      readback_pc = BASE+64'(4*word_count);
      emit(csr_insn('h344, 2, 4, 0));
      expected_readback = operation == 3 ? 0 : 514;
    end
    if (family != 2) begin
      final_pc = BASE+64'(4*word_count);
      emit(32'h00100073); // EBREAK gives a precise end-of-case event.
    end
  endtask

  task automatic run_case(input int hart, selected_family, selected_form);
    int watchdog;
    @(negedge clk); rst_n = 0; active = 0; done = 0; external_seip = 0;
    // Changing the held hart is always inside the joint cold-reset domain.
    active_hart = hart;
    prepare_program(selected_family, selected_form);
    repeat (4) @(negedge clk);
    external_seip = family != 0;
    rst_n = 1; active = 1; watchdog = 0;
    while (!done && watchdog < 10000) begin @(negedge clk); watchdog++; end
    require(done, "INHERITED_CSR_CASE_TIMEOUT");
    active = 0; cases++;
    $display("INHERITED_CSR_CASE_PASS stage=%0d hart=%0d family=%0d form=%0d", STAGE, hart, family, form);
  endtask

  initial begin
    cycles = 0; requests = 0;
    req_ready = 0; rsp_valid = 0; response = '0; pending = 0;
    priority_seen = 0;
    foreach (sip_forms_seen[i]) begin
      sip_forms_seen[i] = 0; seip_forms_seen[i] = 0; software_forms_seen[i] = 0;
    end
    void'($value$plusargs("SEED=%d", seed));
    void'($value$plusargs("MAX_DELAY=%d", max_delay));
    for (int hart = 0; hart < (STAGE == 6 ? 2 : 1); hart++) begin
      for (int f = 0; f < 6; f++) run_case(hart, 0, f);
      for (int f = 0; f < 6; f++) run_case(hart, 1, f);
      run_case(hart, 2, 0);
      for (int f = 0; f < 6; f++) run_case(hart, 3, f);
      require(sip_forms_seen[hart] == 6'h3f && seip_forms_seen[hart] == 6'h3f &&
              software_forms_seen[hart] == 6'h3f && priority_seen[hart],
              "INHERITED_CSR_MATRIX_INCOMPLETE");
    end
    require(cases == (STAGE == 6 ? 38 : 19), "INHERITED_CSR_CASE_COUNT");
    $display("INHERITED_CSR_PASS stage=%0d cases=%0d events=%0d requests=%0d checks=%0d seed=%0d max_delay=%0d",
             STAGE, cases, events, requests, checks, seed, max_delay);
    $finish;
  end
endmodule
