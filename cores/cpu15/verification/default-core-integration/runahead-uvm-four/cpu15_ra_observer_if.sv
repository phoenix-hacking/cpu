`timescale 1ns/1ps
interface cpu15_ra_observer_if;
 logic clk,valid_cycle,finished,test_barrier,arch_store_fire,pseudo,poison,prefetch,temporary;
 logic[63:0] pc,address,store_data;
 logic[4:0] rd;
endinterface
