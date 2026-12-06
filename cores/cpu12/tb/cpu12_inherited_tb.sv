`timescale 1ns/1ps
module cpu12_inherited_tb;
  cpu11_fullcore_tb #(.STAGE(12),.WIDTH(4),.ENTRIES(16)) campaign();
endmodule
