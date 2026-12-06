`timescale 1ns/1ps
package cpu12_uvm_pkg;
  import uvm_pkg::*;
  import cpu11_uvm_pkg::*;
  `include "uvm_macros.svh"
  class cpu12_coverage extends cpu11_coverage;
    `uvm_component_utils(cpu12_coverage)
    covergroup wide_cg with function sample(int dispatches,int commits);
      dispatch_width:coverpoint dispatches {bins idle={0};bins one={1};bins two={2};bins three={3};bins four={4};illegal_bins invalid=default;}
      retirement_width:coverpoint commits {bins idle={0};bins one={1};bins two={2};bins three={3};bins four={4};illegal_bins invalid=default;}
    endgroup
    covergroup lane_cg with function sample(int position,int length_value);
      lane:coverpoint position {bins each_lane[]={[0:3]};illegal_bins invalid=default;}
      instruction_bytes:coverpoint length_value {bins compressed={2};bins full={4};ignore_bins injected_interrupt={0};illegal_bins invalid=default;}
      lane_length:cross lane,instruction_bytes;
    endgroup
    covergroup ftq_cg with function sample(int kind);
      ownership:coverpoint kind {
        bins allocated={1};bins dispatch={2};bins retired={3};bins recovered={10};
        bins released={12};bins decoded={16};bins committed={17};
        ignore_bins other=default;
      }
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);wide_cg=new();lane_cg=new();ftq_cg=new();endfunction
    function void write(cpu11_observation t);
      super.write(t);
      if(t.kind==6)begin
        int count;count=0;
        for(int l=0;l<4;l++)if(t.allocated[l].valid)begin count++;lane_cg.sample(l,int'(t.allocated[l].uop.length));end
        wide_cg.sample(count,t.retire_width);
        for(int n=0;n<32;n++)if(t.front[n].valid)ftq_cg.sample(int'(t.front[n].kind));
      end
    endfunction
  endclass
  class cpu12_base_test extends cpu11_base_test;
    `uvm_component_utils(cpu12_base_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu11_coverage::type_id::set_type_override(cpu12_coverage::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu12_smoke_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;policy=2;endfunction
  endclass
  class cpu12_integer_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_integer_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=1;count=4;policy=2;endfunction
  endclass
  class cpu12_atomic_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_atomic_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=2;count=4;policy=2;endfunction
  endclass
  class cpu12_compressed_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_compressed_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=3;count=4;policy=2;endfunction
  endclass
  class cpu12_fp_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_fp_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=4;count=5;policy=2;endfunction
  endclass
  class cpu12_csr_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_csr_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=5;count=4;policy=2;endfunction
  endclass
  class cpu12_memory_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=6;count=4;policy=2;endfunction
  endclass
  class cpu12_fault_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=7;count=6;policy=2;endfunction
  endclass
  class cpu12_versions_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=2;policy=2;endfunction
  endclass
  class cpu12_recovery_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_recovery_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=9;count=2;policy=2;endfunction
  endclass
  class cpu12_pressure_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_pressure_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=10;count=2;policy=2;endfunction
  endclass
  class cpu12_fp_versions_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_fp_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=11;count=2;policy=2;endfunction
  endclass
  class cpu12_serial_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_serial_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=12;count=2;policy=2;endfunction
  endclass
  class cpu12_precise_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_precise_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=13;count=2;policy=2;endfunction
  endclass
  class cpu12_straddle_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_straddle_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=14;count=2;policy=2;endfunction
  endclass
  class cpu12_independent_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_independent_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=15;count=2;policy=0;endfunction
  endclass
  class cpu12_independent_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_independent_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=15;count=2;policy=1;endfunction
  endclass
  class cpu12_independent_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_independent_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=15;count=2;policy=2;endfunction
  endclass
  class cpu12_violation_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_violation_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=16;count=2;policy=0;endfunction
  endclass
  class cpu12_violation_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_violation_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=16;count=2;policy=1;endfunction
  endclass
  class cpu12_violation_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_violation_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=16;count=2;policy=2;endfunction
  endclass
  class cpu12_byte_forward_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_byte_forward_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=17;count=2;policy=0;endfunction
  endclass
  class cpu12_byte_forward_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_byte_forward_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=17;count=2;policy=1;endfunction
  endclass
  class cpu12_byte_forward_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_byte_forward_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=17;count=2;policy=2;endfunction
  endclass
  class cpu12_split_ready_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_split_ready_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=18;count=2;policy=0;endfunction
  endclass
  class cpu12_split_ready_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_split_ready_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=18;count=2;policy=1;endfunction
  endclass
  class cpu12_split_ready_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_split_ready_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=18;count=2;policy=2;endfunction
  endclass
  class cpu12_store_sets_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_store_sets_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=19;count=2;policy=0;endfunction
  endclass
  class cpu12_store_sets_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_store_sets_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=19;count=2;policy=1;endfunction
  endclass
  class cpu12_store_sets_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_store_sets_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=19;count=2;policy=2;endfunction
  endclass
  class cpu12_ordering_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_ordering_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=20;count=2;policy=0;endfunction
  endclass
  class cpu12_ordering_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_ordering_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=20;count=2;policy=1;endfunction
  endclass
  class cpu12_ordering_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_ordering_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=20;count=2;policy=2;endfunction
  endclass
  class cpu12_mshr_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_mshr_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=21;count=2;policy=0;endfunction
  endclass
  class cpu12_mshr_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_mshr_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=21;count=2;policy=1;endfunction
  endclass
  class cpu12_mshr_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_mshr_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=21;count=2;policy=2;endfunction
  endclass
  class cpu12_memory_recovery_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_recovery_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=22;count=2;policy=0;endfunction
  endclass
  class cpu12_memory_recovery_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_recovery_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=22;count=2;policy=1;endfunction
  endclass
  class cpu12_memory_recovery_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_recovery_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=22;count=2;policy=2;endfunction
  endclass
  class cpu12_memory_fault_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_fault_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=23;count=2;policy=0;endfunction
  endclass
  class cpu12_memory_fault_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_fault_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=23;count=2;policy=1;endfunction
  endclass
  class cpu12_memory_fault_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_memory_fault_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=23;count=2;policy=2;endfunction
  endclass
  class cpu12_aliases_p0_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_aliases_p0_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=24;count=2;policy=0;endfunction
  endclass
  class cpu12_aliases_p1_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_aliases_p1_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=24;count=2;policy=1;endfunction
  endclass
  class cpu12_aliases_p2_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_aliases_p2_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=24;count=2;policy=2;endfunction
  endclass
  class cpu12_wide_versions_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_wide_versions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=25;count=2;policy=2;endfunction
  endclass
  class cpu12_branch_positions_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_branch_positions_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=26;count=2;policy=2;endfunction
  endclass
  class cpu12_wide_straddle_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_wide_straddle_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=27;count=2;policy=2;endfunction
  endclass
  class cpu12_lookahead_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_lookahead_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=28;count=2;policy=2;endfunction
  endclass
  class cpu12_wide_fault_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_wide_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=29;count=4;policy=2;endfunction
  endclass
  class cpu12_arch_mutation_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=25;count=1;policy=2;mutation_mode=1;endfunction
  endclass
  class cpu12_source_mutation_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_source_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=25;count=1;policy=2;mutation_mode=2;endfunction
  endclass
  class cpu12_byte_age_mutation_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_byte_age_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=17;count=1;policy=1;mutation_mode=3;endfunction
  endclass
  class cpu12_replay_mutation_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_replay_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=16;count=1;policy=1;mutation_mode=4;endfunction
  endclass
  class cpu12_ftq_mutation_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_ftq_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=25;count=1;policy=2;mutation_mode=5;endfunction
  endclass
  class cpu12_reset_test extends cpu12_base_test;
    `uvm_component_utils(cpu12_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=25;count=3;reset_work=1;endfunction
  endclass
endpackage
