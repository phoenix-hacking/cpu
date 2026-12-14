`timescale 1ns/1ps
// Attach the timer to the CPU13 shell's shared fabric backing interface.
// All non-timer traffic proceeds unchanged to the rest of the platform.
module backlog5_boot_timer_route (
  input logic clk_i, rst_ni,
  input logic req_valid_i,
  output logic req_ready_o,
  input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o,
  output logic other_req_valid_o,
  input logic other_req_ready_i,
  output cpu05_pkg::mem_req_t other_req_o,
  input logic other_rsp_valid_i,
  output logic other_rsp_ready_o,
  input cpu05_pkg::mem_rsp_t other_rsp_i,
  output logic [63:0] time_o,
  output logic [1:0] mtip_o
);
  import cpu05_pkg::*;
  typedef enum logic [1:0] {IDLE, FROM_TIMER, FROM_OTHER} state_t;
  state_t state_q;
  logic selects_timer, timer_req_ready, timer_rsp_valid;
  mem_rsp_t timer_rsp;
  assign selects_timer = (req_i.addr >= 64'h0200_4000 && req_i.addr < 64'h0200_4010) ||
                         (req_i.addr >= 64'h0200_bff8 && req_i.addr < 64'h0200_c000);
  assign req_ready_o = state_q == IDLE && (selects_timer ? timer_req_ready : other_req_ready_i);
  assign other_req_valid_o = state_q == IDLE && req_valid_i && !selects_timer;
  assign other_req_o = req_i;
  assign other_rsp_ready_o = state_q == FROM_OTHER && rsp_ready_i;
  always_comb begin
    rsp_o = '0;
    rsp_valid_o = 0;
    case (state_q)
      FROM_TIMER: begin rsp_o = timer_rsp; rsp_valid_o = timer_rsp_valid; end
      FROM_OTHER: begin rsp_o = other_rsp_i; rsp_valid_o = other_rsp_valid_i; end
      default: ;
    endcase
  end
  always_ff @(posedge clk_i) begin
    if (!rst_ni) state_q <= IDLE;
    else if (req_valid_i && req_ready_o) state_q <= selects_timer ? FROM_TIMER : FROM_OTHER;
    else if (rsp_valid_o && rsp_ready_i) state_q <= IDLE;
  end
  backlog5_boot_timer timer_device (
    .clk_i, .rst_ni, .req_i, .req_valid_i(state_q == IDLE && req_valid_i && selects_timer),
    .req_ready_o(timer_req_ready), .rsp_valid_o(timer_rsp_valid), .rsp_o(timer_rsp),
    .rsp_ready_i(state_q == FROM_TIMER && rsp_ready_i), .time_o, .mtip_o
  );
endmodule
