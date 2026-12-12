`timescale 1ns/1ps
package cpu15_ra_observer_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  class observation extends uvm_sequence_item;
    `uvm_object_utils(observation)
    bit test_barrier,arch_store_fire,pseudo,poison,prefetch,temporary;
    bit[63:0] pc,address,store_data;
    bit[4:0] rd;
    function new(string name="observation");super.new(name);endfunction
  endclass
  class passive_monitor extends uvm_monitor;
    `uvm_component_utils(passive_monitor)
    virtual cpu15_ra_observer_if vif;
    uvm_analysis_port#(observation) out;
    function new(string name,uvm_component parent);
      super.new(name,parent);out=new("out",this);
    endfunction
    function void build_phase(uvm_phase phase);
      if(!uvm_config_db#(virtual cpu15_ra_observer_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_RA_UVM_VIF","Missing passive runahead monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      observation t;
      forever begin
        @(posedge vif.clk);
        if(vif.valid_cycle&&(vif.pseudo||vif.arch_store_fire))begin
          t=observation::type_id::create("sample");
          t.test_barrier=vif.test_barrier;t.arch_store_fire=vif.arch_store_fire;
          t.pseudo=vif.pseudo;t.poison=vif.poison;t.prefetch=vif.prefetch;t.temporary=vif.temporary;
          t.pc=vif.pc;t.address=vif.address;t.store_data=vif.store_data;t.rd=vif.rd;
          out.write(t);
        end
      end
    endtask
  endclass
  class visibility_scoreboard extends uvm_subscriber#(observation);
    `uvm_component_utils(visibility_scoreboard)
    int poison_alu,poison_pointer,poison_load,temporary_bytes,normal_writes;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void write(observation t);
      if(t.arch_store_fire)begin
        if(t.test_barrier)`uvm_fatal("CPU15_RA_UVM_STORE_VISIBILITY","Actual coherent write during runahead")
        normal_writes++;
      end
      if(t.pseudo)begin
        if(!t.test_barrier)`uvm_fatal("CPU15_RA_UVM_BOUNDARY","Pseudo result outside runahead")
        case(t.pc)
          64'h80000204: begin
            if(!t.poison||t.rd!=6)`uvm_fatal("CPU15_RA_UVM_POISON_ALU","Trigger dependence lost")
            poison_alu++;
          end
          64'h80000208: begin
            if(!t.poison||t.rd!=9)`uvm_fatal("CPU15_RA_UVM_POISON_POINTER","Address-producer dependence lost")
            poison_pointer++;
          end
          64'h8000020c: begin
            if(!t.poison||t.prefetch||t.rd!=17)`uvm_fatal("CPU15_RA_UVM_POISON_LOAD","Poisoned address surfaced or prefetched")
            poison_load++;
          end
          64'h80000210: begin
            if(!t.temporary||t.poison||t.address!=64'h80004400||t.store_data!=85)
              `uvm_fatal("CPU15_RA_UVM_TEMP_BYTES","Temporary store bytes did not reflect committed operands")
            temporary_bytes++;
          end
          default:begin end
        endcase
      end
    endfunction
    function void check_phase(uvm_phase phase);
      if(poison_alu<4||poison_pointer!=poison_alu||poison_load!=poison_alu||
         temporary_bytes!=poison_alu||normal_writes!=24)
        `uvm_fatal("CPU15_RA_UVM_INVENTORY",$sformatf("incomplete observations %0d/%0d/%0d %0d stores %0d",poison_alu,poison_pointer,poison_load,temporary_bytes,normal_writes))
      $display("CPU15_RA_UVM_PASS alu=%0d pointer=%0d load=%0d temporary=%0d coherent_writes=%0d",poison_alu,poison_pointer,poison_load,temporary_bytes,normal_writes);
    endfunction
  endclass
  class cpu15_ra_observer_test extends uvm_test;
    `uvm_component_utils(cpu15_ra_observer_test)
    virtual cpu15_ra_observer_if vif;
    passive_monitor monitor;
    visibility_scoreboard scoreboard;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      if(!uvm_config_db#(virtual cpu15_ra_observer_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_RA_UVM_TEST_VIF","Missing runahead interface")
      monitor=passive_monitor::type_id::create("monitor",this);
      scoreboard=visibility_scoreboard::type_id::create("scoreboard",this);
    endfunction
    function void connect_phase(uvm_phase phase);monitor.out.connect(scoreboard.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      wait(vif.finished);
      @(negedge vif.clk);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
