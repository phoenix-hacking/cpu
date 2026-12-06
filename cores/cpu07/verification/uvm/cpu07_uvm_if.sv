`timescale 1ns/1ps
// The physical fixture is driven by UVM transactions or the standalone suite.
// Its class-only observation fields are intentionally unused in standalone mode.
/* verilator lint_off UNUSEDSIGNAL */
interface cpu07_uvm_if;
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  import cpu07_pkg::*;
  logic clk, rst_n;
  logic request = 0, start = 0, abort_request = 0;
  logic ready, prepared, finished, aborted;
  int unsigned scenario = 0, seed = 1, max_delay = 7;
  logic dual = 1, predict = 1, gshare = 0, smp = 0;
  byte unsigned image[65536];
  logic [63:0] elapsed_cycles, retired_count;
  logic physical_pending;
  retire_t retire0[2], retire1[2];
  core_debug_t core_debug[2];
  coherence_event_t coherence;
  logic [1:0] candidate_valid[2];
  logic [1:0][63:0] candidate_pc[2];
  logic [1:0][31:0] candidate_insn[2];
  logic [1:0][2:0] candidate_len[2];
  logic pair_allowed[2];
  pair_reason_t pair_reason[2];
  prediction_t prediction[2];
  logic lookup_accept[2], cancel[2], invalidate[2], resolve_valid[2], resolve_taken[2], resolve_trap[2], recovery[2];
  logic [63:0] resolve_next[2], resolve_target[2];
  logic [31:0] resolve_insn[2];
  predictor_debug_t predictor_debug[2];
endinterface
/* verilator lint_on UNUSEDSIGNAL */
