`timescale 1ns/1ps
interface cpu04_state_if(input logic clk);
  logic rst_n;
  cpu04_pkg::csr_state_t state;
endinterface
