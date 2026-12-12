`timescale 1ns/1ps
module cpu11_backend_wide_tb;
  cpu11_backend_tb #(.WIDTH(4),.ENTRIES(8),.INTEGER_REGS(36),.FP_REGS(36)) campaign();
endmodule
