`timescale 1ns/1ps
package cpu14_qualification_pkg;
  typedef enum logic[2:0] {
    PREDICT_NONE,PREDICT_KILLED,PREDICT_MISSING,PREDICT_FAULT,PREDICT_OWNER
  } prediction_cancel_kind_t;
  // A reservation has no value. Its producer must return on result_cycle;
  // only that checked result can launch data toward the promised capture edge.
  typedef struct packed {
    logic valid;
    logic[2:0] port_id;
    logic[63:0] result_cycle;
    prediction_cancel_kind_t reason;
    cpu14_scalable_pkg::route_event_t route;
  } prediction_event_t;
  typedef struct packed {
    logic[63:0] reserved,fulfilled,cancelled;
    logic[15:0] pending;
  } prediction_debug_t;
  typedef struct packed {
    logic outstanding,exhausted;
    logic[63:0] accepted,completed,stale,warm_resets;
    logic[16:0] allocated_tags;
  } reset_debug_t;
endpackage
