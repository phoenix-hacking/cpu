`timescale 1ns/1ps
module cpu12_smp_tb;
  cpu11_smp_tb #(.STAGE(12),.WIDTH(4),.ENTRIES(16)) campaign();
endmodule
