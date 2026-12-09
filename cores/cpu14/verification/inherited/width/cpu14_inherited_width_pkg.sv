`timescale 1ns/1ps
package cpu14_inherited_width_pkg;
  import uvm_pkg::*;import cpu13_base_uvm_pkg::*;import cpu13_uvm_pkg::*;
  `include "uvm_macros.svh"
  class cpu14_width_arch_mutation_test extends cpu13_base_test;
    `uvm_component_utils(cpu14_width_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=27;count=2;policy=2;mutation_mode=1;endfunction
  endclass
  class cpu14_width_operand_mutation_test extends cpu13_base_test;
    `uvm_component_utils(cpu14_width_operand_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=27;count=2;policy=2;mutation_mode=100;endfunction
  endclass
endpackage
