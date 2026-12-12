`timescale 1ns/1ps
// Finite error/retry qualification of the real fabric and private/shared caches.
// Expectations come from accepted writes and the external memory model, never
// from the fabric's diagnostic old/new data fields.
module cpu06_quiesce_retry_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  localparam int L1_LINES = 2, L2_LINES = 2;
  localparam logic [63:0] X = 64'h8000_0000, Y = X + 64'd32;
  localparam logic [63:0] XLO = 64'h1122_3344_5566_7788;
  localparam logic [63:0] XHI = 64'h8877_6655_4433_2211;
  localparam logic [63:0] YLO = 64'h0123_4567_89ab_cdef;
  localparam logic [63:0] YHI = 64'hfedc_ba98_7654_3210;
  bit clk;
  initial begin clk = 0; forever #5 clk = !clk; end
  logic rst_n = 0;
  logic [1:0] req_valid = 0, req_ready, rsp_valid, rsp_ready = 0;
  logic [1:0] quiesce = 0, quiesce_done, quiesce_error, snoop_pause = 0, msip;
  mem_req_t req[2];
  mem_rsp_t rsp[2];
  logic dma_req_ready, dma_rsp_valid;
  mem_rsp_t dma_rsp;
  logic mem_req_valid, mem_req_ready, mem_rsp_valid, mem_rsp_ready;
  mem_req_t mem_req, saved_request;
  mem_rsp_t mem_rsp;
  coherence_event_t event_data;
  cache_entry_t cache_state[2][L1_LINES];
  logic [63:0] l2_hits, l2_misses, l2_writebacks;
  byte unsigned memory[64];
  bit memory_pending, armed, saved_error;
  logic [63:0] fail_address;
  int unsigned delay_left, cycles, max_delay = 7, seed = 1;
  int unsigned transfers, failed_beats, cases = 0, hold_checks = 0;
  int unsigned next_id = 0;
  logic [3:0] cases_seen = 0;

  cpu06_fabric #(.L1_LINES(L1_LINES), .L2_LINES(L2_LINES)) dut (
    .clk_i(clk), .rst_ni(rst_n), .req_valid_i(req_valid), .req_ready_o(req_ready), .req_i(req),
    .rsp_valid_o(rsp_valid), .rsp_ready_i(rsp_ready), .rsp_o(rsp),
    .reservation_clear_i(2'b00), .quiesce_i(quiesce),
    .quiesce_done_o(quiesce_done), .quiesce_error_o(quiesce_error), .snoop_pause_i(snoop_pause),
    .dma_req_valid_i(1'b0), .dma_req_ready_o(dma_req_ready), .dma_req_i('0),
    .dma_rsp_valid_o(dma_rsp_valid), .dma_rsp_ready_i(1'b0), .dma_rsp_o(dma_rsp),
    .msip_o(msip), .mem_req_valid_o(mem_req_valid), .mem_req_ready_i(mem_req_ready),
    .mem_req_o(mem_req), .mem_rsp_valid_i(mem_rsp_valid), .mem_rsp_ready_o(mem_rsp_ready),
    .mem_rsp_i(mem_rsp), .event_o(event_data), .cache_o(cache_state),
    .l2_hits_o(l2_hits), .l2_misses_o(l2_misses), .l2_writebacks_o(l2_writebacks)
  );

  function automatic logic [63:0] physical_word(input logic [63:0] address);
    logic [63:0] result;
    result = 0;
    for (int b = 0; b < 8; b++) result[8*b+:8] = memory[int'(address-X)+b];
    return result;
  endfunction

  always @(negedge clk)
    mem_req_ready = rst_n && !memory_pending && !mem_rsp_valid &&
      (max_delay == 0 || cycles % 5 != 1);
  always @(posedge clk) begin
    if (!rst_n) begin
      memory_pending = 0;
      mem_rsp_valid <= 0;
      mem_rsp <= '0;
      saved_request = '0;
      delay_left = 0;
      saved_error = 0;
    end else begin
      cycles++;
      if (mem_rsp_valid && mem_rsp_ready) mem_rsp_valid <= 0;
      if (mem_req_valid && mem_req_ready) begin
        assert (!memory_pending && !mem_rsp_valid && mem_req.addr >= X && mem_req.addr < X+64)
          else $fatal(1, "CPU06_QUIESCE_MEMORY_OWNER");
        saved_request = mem_req;
        memory_pending = 1;
        delay_left = max_delay == 0 ? 0 : (cycles * 7 + seed) % (max_delay + 1);
        saved_error = armed && mem_req.kind == MEM_WRITE && mem_req.addr == fail_address;
        if (saved_error) begin armed = 0; failed_beats++; end
        transfers++;
      end else if (memory_pending && !mem_rsp_valid) begin
        if (delay_left != 0) delay_left--;
        else begin
          mem_rsp <= '0;
          mem_rsp.id <= saved_request.id;
          mem_rsp.error <= saved_error;
          mem_rsp.rdata <= physical_word(saved_request.addr);
          if (saved_request.kind == MEM_WRITE && !saved_error)
            for (int b = 0; b < 8; b++) if (saved_request.wstrb[b])
              memory[int'(saved_request.addr-X)+b] = saved_request.wdata[8*b+:8];
          mem_rsp_valid <= 1;
          memory_pending = 0;
        end
      end
    end
  end

  task automatic access(input int hart, input mem_kind_t kind,
                        input logic [63:0] address, value, output mem_rsp_t result);
    mem_req_t request;
    int count;
    request = '0;
    request.id = 16'(next_id++);
    request.kind = kind;
    request.addr = address;
    request.size = 3;
    request.wstrb = kind == MEM_WRITE ? 8'hff : 8'h00;
    request.wdata = value;
    @(negedge clk);
    req[hart] = request;
    req_valid[hart] = 1;
    count = 0;
    do begin
      @(posedge clk);
      if (count++ > 5000) $fatal(1, "CPU06_QUIESCE_REQUEST_TIMEOUT");
    end while (!req_ready[hart]);
    @(negedge clk); req_valid[hart] = 0;
    count = 0;
    do begin
      @(negedge clk);
      if (count++ > 5000) $fatal(1, "CPU06_QUIESCE_RESPONSE_TIMEOUT");
    end while (!rsp_valid[hart]);
    result = rsp[hart];
    repeat (3) begin
      @(negedge clk);
      assert (rsp_valid[hart] && rsp[hart] == result)
        else $fatal(1, "CPU06_QUIESCE_RESPONSE_HOLD");
    end
    assert (result.id == request.id && !result.error && !result.sc_success)
      else $fatal(1, "CPU06_QUIESCE_ACCESS_RESULT");
    rsp_ready[hart] = 1;
    @(negedge clk); rsp_ready[hart] = 0;
  endtask

  task automatic put(input int hart, input logic [63:0] address, value);
    mem_rsp_t result;
    access(hart, MEM_WRITE, address, value, result);
  endtask
  task automatic read_check(input int hart, input logic [63:0] address, expected);
    mem_rsp_t result;
    access(hart, MEM_READ, address, 0, result);
    assert (result.rdata == expected) else $fatal(1, "CPU06_QUIESCE_RETRY_DATA");
  endtask
  task automatic await_quiesce(input int hart);
    int count = 0;
    do begin
      @(negedge clk);
      if (count++ > 10000) $fatal(1, "CPU06_QUIESCE_WAIT_TIMEOUT");
    end while (!quiesce_done[hart] && !quiesce_error[hart]);
  endtask
  task automatic owner_is_current(input int hart);
    assert (cache_state[hart][0].state == MSI_M && cache_state[hart][0].base == X &&
            cache_state[hart][0].data == {XHI, XLO})
      else $fatal(1, "CPU06_QUIESCE_DIRTY_OWNER_LOST");
  endtask
  task automatic cold_reset();
    @(negedge clk);
    rst_n = 0; req_valid = 0; rsp_ready = 0; quiesce = 0; snoop_pause = 0; armed = 0;
    repeat (3) @(negedge clk);
    foreach (memory[i]) memory[i] = 8'(i ^ 8'h5a);
    rst_n = 1;
    @(negedge clk);
  endtask

  task automatic exercise(input int hart, beat);
    int peer, transfers_before, failures_before;
    logic [63:0] prior_xlo, prior_xhi;
    peer = 1 - hart;
    cold_reset();
    prior_xlo = physical_word(X); prior_xhi = physical_word(X+8);
    put(hart, X, XLO); put(hart, X+8, XHI);
    // A same-index line in the other hart displaces the clean L2 copy of X.
    // Quiescing that peer leaves Y dirty in L2 while X is authoritative in L1.
    put(peer, Y, YLO); put(peer, Y+8, YHI);
    @(negedge clk); quiesce[peer] = 1;
    await_quiesce(peer);
    assert (quiesce_done[peer] && !quiesce_error[peer])
      else $fatal(1, "CPU06_QUIESCE_PREPARATION");
    owner_is_current(hart);
    assert (physical_word(X) == prior_xlo && physical_word(X+8) == prior_xhi)
      else $fatal(1, "CPU06_QUIESCE_DIRTY_PRECONDITION");
    failures_before = int'(failed_beats);
    @(negedge clk);
    armed = 1; fail_address = Y + 64'(beat*8);
    snoop_pause[hart] = 1; quiesce[hart] = 1;
    // Hold the real private-cache acknowledgment; there must be no writeback
    // or completion before that acknowledgment is allowed to transfer.
    transfers_before = int'(transfers);
    repeat (8) begin
      @(negedge clk);
      owner_is_current(hart);
      assert (!quiesce_done[hart] && !quiesce_error[hart] && int'(transfers) == transfers_before)
        else $fatal(1, "CPU06_QUIESCE_ACK_ORDER");
      hold_checks++;
    end
    snoop_pause[hart] = 0;
    await_quiesce(hart);
    assert (quiesce_error[hart] && !quiesce_done[hart])
      else $fatal(1, "CPU06_QUIESCE_FALSE_COMPLETE");
    assert (!armed && int'(failed_beats) == failures_before+1)
      else $fatal(1, "CPU06_QUIESCE_ERROR_NOT_INJECTED");
    owner_is_current(hart);
    assert (physical_word(X) == prior_xlo && physical_word(X+8) == prior_xhi)
      else $fatal(1, "CPU06_QUIESCE_ERROR_VISIBILITY");
    transfers_before = int'(transfers);
    repeat (12) begin
      @(negedge clk);
      owner_is_current(hart);
      assert (quiesce_error[hart] && !quiesce_done[hart] && int'(transfers) == transfers_before)
        else $fatal(1, "CPU06_QUIESCE_ERROR_HOLD");
      hold_checks++;
    end
    // The documented retry boundary is a deassert/reassert, not a new cold reset.
    quiesce[hart] = 0;
    repeat (2) @(negedge clk);
    assert (!quiesce_error[hart] && !quiesce_done[hart])
      else $fatal(1, "CPU06_QUIESCE_ERROR_CLEAR");
    quiesce[hart] = 1;
    await_quiesce(hart);
    assert (quiesce_done[hart] && !quiesce_error[hart])
      else $fatal(1, "CPU06_QUIESCE_RETRY_FAILED");
    for (int n = 0; n < L1_LINES; n++)
      assert (cache_state[hart][n].state == MSI_I)
        else $fatal(1, "CPU06_QUIESCE_RETRY_OWNER");
    // Retry must also preserve Y across a partially successful dirty writeback.
    assert (physical_word(Y) == YLO && physical_word(Y+8) == YHI)
      else $fatal(1, "CPU06_QUIESCE_VICTIM_RETRY_DATA");
    quiesce[peer] = 0;
    repeat (2) @(negedge clk);
    read_check(peer, X, XLO); read_check(peer, X+8, XHI);
    read_check(peer, Y, YLO); read_check(peer, Y+8, YHI);
    assert (physical_word(X) == XLO && physical_word(X+8) == XHI)
      else $fatal(1, "CPU06_QUIESCE_FINAL_MEMORY");
    cases_seen[2*hart+beat] = 1;
    cases++;
    $display("CPU06_QUIESCE_CASE_PASS hart=%0d failed_beat=%0d seed=%0d max_delay=%0d", hart, beat, seed, max_delay);
  endtask

  initial begin
    cycles = 0; transfers = 0; failed_beats = 0;
    memory_pending = 0; mem_rsp_valid = 0; armed = 0; saved_error = 0;
    req[0] = '0; req[1] = '0; mem_rsp = '0; fail_address = 0;
    void'($value$plusargs("SEED=%d", seed));
    void'($value$plusargs("MAX_DELAY=%d", max_delay));
    for (int hart = 0; hart < 2; hart++)
      for (int beat = 0; beat < 2; beat++) exercise(hart, beat);
    assert (cases_seen == 4'hf && cases == 4 && failed_beats == 4 && hold_checks == 80)
      else $fatal(1, "CPU06_QUIESCE_MATRIX_INCOMPLETE");
    $display("CPU06_QUIESCE_RETRY_PASS cases=%0d injected_errors=%0d hold_checks=%0d seed=%0d max_delay=%0d",
      cases, failed_beats, hold_checks, seed, max_delay);
    $finish;
  end
  initial begin
    #10000000;
    $fatal(1, "CPU06_QUIESCE_GLOBAL_TIMEOUT");
  end
endmodule
