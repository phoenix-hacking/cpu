`timescale 1ns/1ps
// The shared public-port service driver runs unchanged under CPU12 provenance.
module cpu12_service_matrix_tb;
  cpu11_service_matrix_tb #(.CPU_ID(12)) test();
endmodule
