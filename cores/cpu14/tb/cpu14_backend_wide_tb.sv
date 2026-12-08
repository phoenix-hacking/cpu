`timescale 1ns/1ps
module cpu14_backend_wide_tb #(
  parameter int WIDTH=6, ENTRIES=16, INTEGER_REGS=48, FP_REGS=48
);
  cpu14_backend_tb #(.WIDTH(WIDTH),.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) campaign();
endmodule
