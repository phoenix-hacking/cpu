`timescale 1ns/1ps
package cpu07_pkg;
  typedef enum logic [3:0] {
    PAIR_ACCEPT = 4'd0,
    PAIR_MISSING = 4'd1,
    PAIR_OLDER_FAULT = 4'd2,
    PAIR_YOUNGER_FAULT = 4'd3,
    PAIR_CLASS = 4'd4,
    PAIR_RAW = 4'd5,
    PAIR_WAW = 4'd6,
    PAIR_RESOURCE = 4'd7
  } pair_reason_t;

  typedef enum logic [1:0] {
    CF_NONE = 2'd0, CF_BRANCH = 2'd1, CF_JUMP = 2'd2
  } control_kind_t;

  // Bit zero pops; bit one pushes. POP_PUSH implements coroutine hints.
  typedef enum logic [1:0] {
    RAS_NONE = 2'b00, RAS_POP = 2'b01,
    RAS_PUSH = 2'b10, RAS_POP_PUSH = 2'b11
  } ras_action_t;

  typedef struct packed {
    logic valid;
    logic hit;
    logic taken;
    logic [63:0] next_pc;
    logic [31:0] token;
    logic [3:0] index;
    logic [3:0] history;
    control_kind_t kind;
    ras_action_t ras_action;
  } prediction_t;

  typedef struct packed {
    logic [63:0] lookups;
    logic [63:0] hits;
    logic [63:0] resolutions;
    logic [63:0] recoveries;
    logic [63:0] direction_misses;
    logic [63:0] target_misses;
    logic [63:0] stale_resolutions;
    logic [63:0] ras_underflows;
    logic [63:0] ras_overflows;
    logic pending;
    logic [3:0] history;
    logic [3:0] ras_count;
    logic [31:0] pending_token;
    logic [3:0] pending_index;
    logic [15:0][1:0] counters;
    logic [15:0] btb_valid;
  } predictor_debug_t;

  typedef struct packed {
    logic [63:0] cycles;
    logic [63:0] retired;
    logic [63:0] pairs;
    logic [63:0] groups;
    logic [7:0][63:0] pairing_reasons;
    predictor_debug_t predictor;
  } core_debug_t;

  function automatic ras_action_t ras_hint(input logic [31:0] instruction);
    logic rd_link, rs1_link;
    logic unused_immediate;
    unused_immediate = ^instruction[31:20];
    rd_link = instruction[11:7] == 5'd1 || instruction[11:7] == 5'd5;
    rs1_link = instruction[19:15] == 5'd1 || instruction[19:15] == 5'd5;
    ras_hint = RAS_NONE;
    if (instruction[6:0] == 7'h6f) begin
      if (rd_link) ras_hint = RAS_PUSH;
    end else if (instruction[6:0] == 7'h67 && instruction[14:12] == 0) begin
      if (rd_link && rs1_link)
        ras_hint = instruction[11:7] == instruction[19:15] ? RAS_PUSH : RAS_POP_PUSH;
      else if (rd_link) ras_hint = RAS_PUSH;
      else if (rs1_link) ras_hint = RAS_POP;
    end
  endfunction
endpackage
