`timescale 1ns/1ps
module cpu10_uvm_top;
  import cpu10_uvm_pkg::*;
  cpu08_uvm_harness #(.STAGE(10)) harness();
endmodule
