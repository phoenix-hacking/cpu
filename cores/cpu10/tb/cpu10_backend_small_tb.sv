`timescale 1ns/1ps
// Only one speculative destination per namespace: free-list pressure can
// occur while the eight-entry completion queue still has ample capacity.
module cpu10_backend_small_tb;
  cpu10_backend_tb #(.ENTRIES(8),.INTEGER_REGS(33),.FP_REGS(33)) campaign();
endmodule
