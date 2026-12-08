`timescale 1ns/1ps
package cpu14_operand_pkg;
  localparam int OPERANDS=3;
  typedef enum logic[1:0] {SOURCE_ZERO,SOURCE_IMMEDIATE,SOURCE_PRF,SOURCE_BYPASS} source_kind_t;
  typedef struct packed {
    logic used;
    source_kind_t kind;
    logic[7:0] physical;
    logic[63:0] generation,value;
  } operand_source_t;
  typedef struct packed {
    logic[63:0] token;
    operand_source_t[OPERANDS-1:0] source;
  } collector_request_t;
  typedef struct packed {
    logic valid;
    logic[63:0] consumer_token;
    logic[7:0] physical;
    logic[63:0] generation;
  } bank_request_t;
  typedef struct packed {
    logic valid;
    logic[63:0] consumer_token;
    logic[7:0] physical;
    logic[63:0] generation,value;
  } bank_response_t;
  typedef struct packed {
    logic valid;
    logic[7:0] physical;
    logic[63:0] generation,value;
  } operand_bypass_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token;
    logic[OPERANDS-1:0] used,captured;
    logic[OPERANDS-1:0][7:0] physical;
    logic[OPERANDS-1:0][63:0] generation,value;
  } operand_packet_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token,generation;
  } writeback_owner_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token;
    logic[7:0] physical;
    logic[63:0] generation,value;
  } writeback_result_t;
endpackage
