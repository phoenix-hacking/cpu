`timescale 1ns/1ps
package cpu14_completion_pkg;
  typedef struct packed {
    logic[63:0] cycles,ingress,durable,discarded,backpressure;
    logic[15:0] occupancy,max_occupancy;
  } completion_debug_t;
endpackage
