`timescale 1ns/1ps
package cpu15_integration_pkg;
  // The unchanged transport guard drains every warm-reset epoch before ROB
  // token reuse. Cold reset covers the complete external reset domain.
  // Neither the token nor epoch may wrap while an old response can recur.
  typedef struct packed {
    logic [63:0] epoch;
    logic [63:0] hart;
    logic [63:0] token;
    logic [63:0] generation;
    logic [15:0] domain;
    logic [7:0] physical;
  } value_prediction_owner_t;
  localparam int PREDICTION_OWNER_W = $bits(value_prediction_owner_t);
  localparam cpu14_scalable_pkg::route_kind_t ROUTE_VALUE_PREDICTION =
      cpu14_scalable_pkg::route_kind_t'(2'd3);

  typedef struct packed {
    logic valid, eligible, done;
    value_prediction_owner_t owner;
    logic [63:0] pc;
  } prediction_head_t;
  typedef struct packed {
    logic valid;
    logic [63:0] token, pc, pa;
  } prediction_candidate_t;
  typedef struct packed {
    logic valid;
    logic [63:0] token, pc, value;
  } training_observation_t;
  typedef struct packed {
    logic valid;
    value_prediction_owner_t owner;
    logic [63:0] pc, value;
  } speculative_value_t;
  // Pre-edge event for an actual operand-fabric capture. Accepted issue and
  // execution results remain separate public core events.
  typedef struct packed {
    logic valid;
    value_prediction_owner_t owner;
    logic [63:0] consumer_token;
    logic [1:0] source_index;
    logic [63:0] value;
  } value_prediction_use_t;
  typedef struct packed {
    logic active, admitted, lookup_hit, prediction_eligible;
    logic actual_validated, actual_match, actual_fault;
    logic order_validated, order_revoked;
    logic replay_requested, replay_accepted;
    logic retirement_blocked, store_blocked, trained, retry_suppressed;
    logic tracker_commit, tracker_train;
    value_prediction_owner_t owner;
    logic [63:0] pc, predicted_value, actual_value;
    logic [63:0] train_token, train_pc, train_value;
    logic [1:0] confidence, replay_reason;
    logic [63:0] predictions, uses, validations, matched_values, mismatches;
    logic [63:0] order_failures, replays, trains;
  } value_prediction_debug_t;
endpackage
