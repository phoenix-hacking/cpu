`timescale 1ns/1ps
module cpu09_uvm_top;
  import cpu09_uvm_pkg::*;
  cpu08_uvm_harness #(.STAGE(9)) harness();
endmodule
