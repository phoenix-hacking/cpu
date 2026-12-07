`timescale 1ns/1ps
module cpu13_backend_wide_tb;
  cpu13_backend_tb #(.WIDTH(4),.ENTRIES(8),.INTEGER_REGS(36),.FP_REGS(36)) campaign();
endmodule
