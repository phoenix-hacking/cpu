`timescale 1ns/1ps
package cpu10_uvm_pkg;
  import uvm_pkg::*;
  import cpu08_uvm_pkg::*;
  `include "uvm_macros.svh"
  class cpu10_smoke_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;endfunction
  endclass
  class cpu10_integer_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_integer_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=1;count=4;endfunction
  endclass
  class cpu10_atomic_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_atomic_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=2;count=4;endfunction
  endclass
  class cpu10_compressed_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_compressed_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=3;count=4;endfunction
  endclass
  class cpu10_fp_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_fp_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=4;count=5;endfunction
  endclass
  class cpu10_csr_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_csr_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=5;count=4;endfunction
  endclass
  class cpu10_memory_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_memory_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=6;count=4;endfunction
  endclass
  class cpu10_fault_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=7;count=6;endfunction
  endclass
  class cpu10_reset_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=3;reset_work=1;endfunction
  endclass
  class cpu10_versions_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=2;endfunction
  endclass
  class cpu10_recovery_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_recovery_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=9;count=2;endfunction
  endclass
  class cpu10_pressure_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_pressure_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=10;count=2;endfunction
  endclass
  class cpu10_fp_versions_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_fp_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=11;count=2;endfunction
  endclass
  class cpu10_serial_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_serial_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=12;count=2;endfunction
  endclass
  class cpu10_precise_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_precise_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=13;count=2;endfunction
  endclass
  class cpu10_straddle_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_straddle_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=14;count=2;endfunction
  endclass
  class cpu10_arch_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=1;endfunction
  endclass
  class cpu10_source_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu10_source_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=2;endfunction
  endclass
endpackage
