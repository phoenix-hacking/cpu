`timescale 1ns/1ps
`ifndef CPU15_PRED_ENTRIES
`define CPU15_PRED_ENTRIES 4
`endif
`ifndef CPU15_THRESHOLD
`define CPU15_THRESHOLD 2
`endif
`ifndef CPU15_TRACK_ENTRIES
`define CPU15_TRACK_ENTRIES 4
`endif
`ifndef CPU15_AGE_W
`define CPU15_AGE_W 4
`endif
package cpu15_wave1_types_pkg;
  localparam int PRED_ENTRIES = `CPU15_PRED_ENTRIES;
  localparam int THRESHOLD = `CPU15_THRESHOLD;
  localparam int TRACK_ENTRIES = `CPU15_TRACK_ENTRIES;
  localparam int AGE_W = `CPU15_AGE_W;
  localparam int COUNT_W = $clog2(TRACK_ENTRIES+1);
  typedef bit [127:0] owner_t;
  typedef bit [AGE_W-1:0] age_t;
  typedef struct packed {
    bit rst_n;
    bit p_enable, p_lookup, p_train, p_committed, p_actual, p_order, p_squashed;
    bit p_flush_all, p_flush_domain;
    bit [63:0] p_lookup_pc, p_train_pc, p_value;
    bit [15:0] p_lookup_domain, p_train_domain, p_flush_domain_id;
    bit link_train;
    bit t_flush, alloc_valid, value_valid, order_valid, commit_valid, replay_ready;
    owner_t alloc_owner, value_owner, order_owner, commit_owner;
    age_t alloc_age, store_age;
    bit [63:0] alloc_pc, prediction, value_data;
    bit [15:0] alloc_domain;
    bit value_fault, order_ok;
  } stimulus_t;
  typedef struct packed {
    logic p_hit, p_predict, p_train_accepted;
    logic [63:0] p_value;
    logic [1:0] p_confidence;
    logic alloc_ready, value_ready, order_ready, commit_ready, store_allow;
    logic value_accepted, value_rejected, order_accepted, order_rejected;
    logic replay_valid;
    owner_t replay_restart_owner, replay_failed_owner;
    age_t replay_restart_age;
    logic [63:0] replay_restart_pc;
    logic [1:0] replay_reason;
    logic train_valid;
    owner_t train_owner;
    logic [63:0] train_pc, train_value;
    logic [15:0] train_domain;
    logic [COUNT_W-1:0] live_count;
  } observation_t;
endpackage
