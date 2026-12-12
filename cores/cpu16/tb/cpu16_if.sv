`timescale 1ns/1ps
interface cpu16_if(input logic clk);
  import cpu16_pkg::*;
  import cpu16_test_pkg::*;
  logic rst_n, offer, ready, req_valid, req_ready, rsp_valid, rsp_ready;
  logic done_valid, done_ready, stale;
  logic [63:0] vtype;
  logic [15:0] vl, vstart;
  step_t item;
  request_t req;
  response_t rsp, late;
  completion_t done;
  bit late_valid;
  // Little-endian persistent memory for context saves, aliases and warm reset.
  byte unsigned backing[4096];
  int unsigned seed, lfsr, vlen;

  function automatic sample_t observe();
    sample_t s;
    s.reset = !rst_n;
    s.accept = ready && offer;
    s.request = req_valid && req_ready;
    s.response = rsp_valid && rsp_ready;
    s.complete = done_valid && done_ready;
    s.stale = stale;
    s.busy = !ready;
    s.stalled = (req_valid && !req_ready) || (done_valid && !done_ready);
    s.step = item;
    s.req = req;
    s.rsp = rsp;
    s.done = done;
    s.vtype = vtype;
    s.vl = vl;
    s.vstart = vstart;
    return s;
  endfunction

  function automatic int unsigned random_word();
    lfsr ^= lfsr << 13;
    lfsr ^= lfsr >> 17;
    lfsr ^= lfsr << 5;
    return lfsr;
  endfunction

  function automatic response_t produce(request_t r);
    response_t reply;
    reply = '0;
    reply.id = r.id;
    reply.fault = item.fault != 0 && r.id.element == item.fault_index && r.id.field == item.fault_field;
    reply.cause = item.fault;
    case (item.pattern)
      1: reply.data = 0;
      2: reply.data = '1;
      3: reply.data = 64'haa;
      4: reply.data = 64'(random_word());
      6: for (int b=0;b<(1<<r.size);b++)
           reply.data[8*b+:8]=backing[12'(r.addr+b)];
      5: reply.data = r.id.element % 3 == 0 ? 255 : r.id.element / 2;
      default: reply.data = {random_word(),random_word()} ^ r.addr;
    endcase
    return reply;
  endfunction

  task automatic initialize();
    rst_n = 0;
    offer = 0;
    done_ready = 0;
    req_ready = 0;
    rsp_valid = 0;
    rsp = '0;
    item = '0;
    late_valid = 0;
    lfsr = seed | 32'h8000_0000;
    repeat (3) @(negedge clk);
    rst_n = 1;
  endtask

  task automatic execute(input step_t step);
    response_t reply;
    request_t accepted;
    int delay_cycles;
    // Drive only on falling edges. Monitor transfers on rising edges.
    if (!ready) @(negedge clk);
    item = step;
    offer = 1;
    @(posedge clk);
    if (!ready) $fatal(1,"CPU16_COMMAND_STUCK");
    @(negedge clk);
    offer = 0;
    while (!done_valid) begin
      if (!req_valid) begin
        @(negedge clk);
        continue;
      end
      delay_cycles = random_word()%3;
      repeat (delay_cycles) @(negedge clk);
      req_ready = 1;
      @(posedge clk);
      if (!req_valid) $fatal(1,"CPU16_DROPPED_REQUEST");
      reply = produce(req);
      accepted = req;
      @(negedge clk);
      req_ready = 0;
      if (step.cancel && reply.id.element==step.fault_index && reply.id.field==step.fault_field) begin
        late = reply;
        late_valid = 1;
        rst_n = 0;
        @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        return;
      end
      if (late_valid) begin
        rsp = late;
        rsp_valid = 1;
        @(negedge clk);
        rsp_valid = 0;
        late_valid = 0;
      end
      if ((random_word()%16)==0) begin
        rsp = reply;
        case (random_word()%4)
          0: rsp.id.epoch ^= 1;
          1: rsp.id.tag ^= 1;
          2: rsp.id.element ^= 1;
          3: rsp.id.field ^= 1;
        endcase
        rsp.data = ~reply.data;
        rsp.fault = 1;
        rsp_valid = 1;
        @(negedge clk);
        rsp_valid = 0;
      end
      delay_cycles = random_word()%3;
      repeat (delay_cycles) @(negedge clk);
      rsp = reply;
      rsp_valid = 1;
      @(posedge clk);
      if (!rsp_ready) $fatal(1,"CPU16_RESPONSE_STUCK");
      if (step.pattern==6 && accepted.write && !reply.fault)
        for (int b=0;b<(1<<accepted.size);b++)
          backing[12'(accepted.addr+b)]=accepted.data[8*b+:8];
      @(negedge clk);
      rsp_valid = 0;
    end
    delay_cycles = random_word()%3;
    repeat (delay_cycles) @(negedge clk);
    done_ready = 1;
    @(negedge clk);
    done_ready = 0;
  endtask
endinterface
