`timescale 1ns/1ps
// Three masters, one transaction owner and round-robin admission. Arbitration
// advances after completion; a continuously requesting master waits for at most
// two other completed transactions, assuming each slave/response consumer makes
// progress. A granted request is retained even while its target stalls.
module cpu04_fabric (
  input logic clk_i, rst_ni,
  input cpu04_pkg::bus_req_t master_req_i[3],
  output logic [2:0] master_req_ready_o,
  output cpu04_pkg::bus_rsp_t master_rsp_o[3],
  input logic [2:0] master_rsp_ready_i,
  output cpu04_pkg::bus_req_t mem_req_o,
  input logic mem_req_ready_i,
  input cpu04_pkg::bus_rsp_t mem_rsp_i,
  output logic mem_rsp_ready_o,
  output cpu04_pkg::bus_req_t mmio_req_o,
  input logic mmio_req_ready_i,
  input cpu04_pkg::bus_rsp_t mmio_rsp_i,
  output logic mmio_rsp_ready_o,
  output cpu04_pkg::bus_observe_t observe_o
);
  import cpu04_pkg::*;
  typedef enum logic [1:0] {BUS_IDLE,BUS_ISSUE,BUS_WAIT,BUS_ERROR} bus_state_e;
  bus_state_e state_q;
  bus_req_t request_q;
  logic [1:0] owner_q,round_robin_q,chosen;
  logic found,ram_target,mmio_target,fire,done;
  logic [63:0] grants_q[3];
  integer candidate;

  assign ram_target = request_q.addr < RAM_BASE+RAM_BYTES || in_shared(request_q.addr);
  assign mmio_target = request_q.addr >= UART_BASE && request_q.addr < DMA_BASE+32'h1000;
  assign mem_req_o = state_q == BUS_ISSUE && ram_target && request_q.addr[1:0] == 0 &&
                    (owner_q != 2 || in_shared(request_q.addr)) ? request_q : '0;
  assign mmio_req_o = state_q == BUS_ISSUE && mmio_target && request_q.addr[1:0] == 0 &&
                     owner_q != 2 ? request_q : '0;
  always_comb begin
    found = 1'b0;
    chosen = round_robin_q;
    candidate = 0;
    for (int offset=0; offset<3; offset++) begin
      candidate = int'(round_robin_q)+offset;
      if (candidate >= 3) candidate -= 3;
      if (!found && master_req_i[candidate].valid) begin
        chosen = 2'(candidate);
        found = 1'b1;
      end
    end
    master_req_ready_o = '0;
    for (int m=0; m<3; m++) master_rsp_o[m] = '0;
    mem_rsp_ready_o = 1'b0;
    mmio_rsp_ready_o = 1'b0;
    fire = 1'b0;
    done = 1'b0;
    if (state_q == BUS_IDLE && found) master_req_ready_o[chosen] = 1'b1;
    if (state_q == BUS_ISSUE) begin
      // A second firewall at the actual DMA master boundary is independent of
      // the programmable CPU PMP and of DMA descriptor validation.
      if ((owner_q == 2 && !in_shared(request_q.addr)) || |request_q.addr[1:0]) fire = 1'b1;
      else if (ram_target) begin
        fire = mem_req_o.valid && mem_req_ready_i;
      end else if (mmio_target && owner_q != 2) begin
        fire = mmio_req_o.valid && mmio_req_ready_i;
      end else fire = 1'b1;
    end
    if (state_q == BUS_WAIT) begin
      if (ram_target) begin
        master_rsp_o[owner_q] = mem_rsp_i;
        mem_rsp_ready_o = master_rsp_ready_i[owner_q];
      end else begin
        master_rsp_o[owner_q] = mmio_rsp_i;
        mmio_rsp_ready_o = master_rsp_ready_i[owner_q];
      end
      done = master_rsp_o[owner_q].valid && master_rsp_ready_i[owner_q];
    end
    if (state_q == BUS_ERROR) begin
      master_rsp_o[owner_q].valid = 1'b1;
      master_rsp_o[owner_q].error = 1'b1;
      done = master_rsp_ready_i[owner_q];
    end
    observe_o = '0;
    observe_o.grant = fire;
    observe_o.master = owner_q;
    observe_o.addr = request_q.addr;
    observe_o.write = request_q.write;
    observe_o.wdata = request_q.wdata;
    observe_o.wstrb = request_q.wstrb;
    observe_o.error = state_q == BUS_ERROR ||
                      (state_q == BUS_WAIT && master_rsp_o[owner_q].error);
    observe_o.grants_i = grants_q[0];
    observe_o.grants_d = grants_q[1];
    observe_o.grants_dma = grants_q[2];
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      state_q <= BUS_IDLE;
      request_q <= '0;
      owner_q <= 0;
      round_robin_q <= 0;
      for (int m=0; m<3; m++) grants_q[m] <= 0;
    end else begin
      if (state_q == BUS_IDLE && found) begin
        request_q <= master_req_i[chosen];
        owner_q <= chosen;
        state_q <= BUS_ISSUE;
      end
      if (fire) begin
        grants_q[owner_q] <= grants_q[owner_q]+64'd1;
        if ((owner_q == 2 && !in_shared(request_q.addr)) || |request_q.addr[1:0] ||
            (!ram_target && !mmio_target)) state_q <= BUS_ERROR;
        else state_q <= BUS_WAIT;
      end
      if (done) begin
        state_q <= BUS_IDLE;
        request_q.valid <= 1'b0;
        round_robin_q <= owner_q == 2 ? 2'd0 : owner_q+2'd1;
      end
    end
  end

`ifndef SYNTHESIS
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    $onehot0(master_req_ready_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mem_req_o.valid && !mem_req_ready_i |=> mem_req_o.valid && $stable(mem_req_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mmio_req_o.valid && !mmio_req_ready_i |=> mmio_req_o.valid && $stable(mmio_req_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    mem_req_o.valid && owner_q == 2 |-> in_shared(mem_req_o.addr));
`endif
endmodule
