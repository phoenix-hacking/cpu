`timescale 1ns/1ps
package cpu15_runahead_system_pkg;
  localparam int CONTEXT_W=cpu15_integration_pkg::PREDICTION_OWNER_W;
  typedef struct packed {
    cpu15_integration_pkg::value_prediction_owner_t parent;
    logic[63:0] serial;
  } request_owner_t;
  localparam int REQUEST_OWNER_W=$bits(request_owner_t);
  typedef struct packed {
    logic valid,killed;
    logic[1:0] class_id;
    request_owner_t owner;
    cpu05_pkg::mem_req_t request;
    cpu05_pkg::mem_rsp_t response;
    logic[63:0] version;
  } transport_event_t;
  typedef struct packed {
    logic active,entry,capture,acknowledged,trigger_return,restore;
    logic prediction_busy,barrier,fill_accepted,fill_rejected;
    logic[2:0] state,exit_reason;
    cpu15_integration_pkg::value_prediction_owner_t owner;
    logic[63:0] pc,address;
    logic[63:0] entry_count,restore_count,pseudo_count,fill_count,drop_count;
    logic[15:0] adapter_occupancy,exploration_occupancy;
  } runahead_debug_t;
endpackage
