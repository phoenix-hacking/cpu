`timescale 1ns/1ps
package cpu09_uvm_pkg;
  import uvm_pkg::*;
  import cpu08_uvm_pkg::*;
  `include "uvm_macros.svh"
  class cpu09_smoke_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;endfunction
  endclass
  class cpu09_integer_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_integer_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=1;count=4;endfunction
  endclass
  class cpu09_atomic_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_atomic_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=2;count=4;endfunction
  endclass
  class cpu09_compressed_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_compressed_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=3;count=4;endfunction
  endclass
  class cpu09_fp_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_fp_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=4;count=5;endfunction
  endclass
  class cpu09_csr_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_csr_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=5;count=4;endfunction
  endclass
  class cpu09_memory_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_memory_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=6;count=4;endfunction
  endclass
  class cpu09_fault_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=7;count=6;endfunction
  endclass
  class cpu09_reset_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=3;reset_work=1;endfunction
  endclass
  class cpu09_versions_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=2;endfunction
  endclass
  class cpu09_recovery_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_recovery_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=9;count=2;endfunction
  endclass
  class cpu09_pressure_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_pressure_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=10;count=2;endfunction
  endclass
  class cpu09_fp_versions_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_fp_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=11;count=2;endfunction
  endclass
  class cpu09_serial_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_serial_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=12;count=2;endfunction
  endclass
  class cpu09_precise_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_precise_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=13;count=2;endfunction
  endclass
  class cpu09_straddle_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_straddle_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=14;count=2;endfunction
  endclass
  class cpu09_arch_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=1;endfunction
  endclass
  class cpu09_source_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu09_source_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=2;endfunction
  endclass
endpackage
