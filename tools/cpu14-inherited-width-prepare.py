#!/usr/bin/env python3
"""Prepare a separately compiled external-input width coverage supplement."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
BASE=ROOT/'cores/cpu14/verification/inherited'
OUT=BASE/'width'

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    text=(BASE/'adapters/cpu13_uvm_harness.sv').read_text()
    text=text.replace('module cpu13_uvm_harness;','module cpu14_inherited_width_harness;')
    text=text.replace('.single_step_i(vif.single_step)', '.single_step_i(width_single_step)')
    text=text.replace('.commit_ready_i(vif.commit_ready)', '.commit_ready_i(width_commit_ready)')
    marker='  cpu13_core #('
    controls='''  // Only the public commit-ready/single-step controls vary. Program bytes,
  // scoreboards, random memory timing and all internal DUT state are unchanged.
  int width_cycle=0;
  logic width_commit_ready=0,width_single_step=0;
  always @(negedge clk)begin
    if(!vif.rst_n||!vif.active)begin width_cycle=0;width_commit_ready=0;width_single_step=0;end
    else begin
      width_cycle++;
      width_commit_ready=(width_cycle%53)>=25;
      width_single_step=(width_cycle%53)>=25&&(width_cycle%53)<32;
    end
  end
'''
    assert marker in text;text=text.replace(marker,controls+marker)
    (OUT/'cpu14_inherited_width_harness.sv').write_text(text)
    (OUT/'cpu14_inherited_width_pkg.sv').write_text('''`timescale 1ns/1ps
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
''')
    (OUT/'cpu14_inherited_width_top.sv').write_text('''`timescale 1ns/1ps
module cpu14_inherited_width_top;
  import cpu14_inherited_width_pkg::*;
  cpu14_inherited_width_harness harness();
endmodule
''')
    print('Prepared separately compiled CPU14 width supplement inputs')
if __name__=='__main__':main()
