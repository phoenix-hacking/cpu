`timescale 1ns/1ps
interface cpu15_wave1_if;
  import cpu15_wave1_types_pkg::*;
  bit clk = 0;
  always #5 clk = ~clk;
  stimulus_t drive = '0;
  observation_t observed;
endinterface
