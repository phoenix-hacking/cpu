`timescale 1ns/1ps
// Verification transport only. CPU11 never imports CPU12 implementation types.
package cpu11_verif_pkg;
  typedef struct packed {
    logic valid;
    logic[4:0] kind;
    logic[63:0] id,epoch,token,pc,next_pc,value;
    logic[15:0] mask;
    logic[1:0] provider;
    logic fault,prefetch,taken,late;
  } front_sample_t;
endpackage
