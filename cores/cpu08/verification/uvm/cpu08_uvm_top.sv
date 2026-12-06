`timescale 1ns/1ps
module cpu08_uvm_top;
  import cpu08_uvm_pkg::*;
  cpu08_uvm_harness #(.STAGE(8)) harness();
endmodule
