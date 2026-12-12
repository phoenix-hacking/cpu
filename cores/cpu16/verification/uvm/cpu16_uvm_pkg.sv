`timescale 1ns/1ps
package cpu16_uvm_pkg;
  import uvm_pkg::*;
  import cpu16_test_pkg::*;
  `include "uvm_macros.svh"

  class vector_item extends uvm_sequence_item;
    `uvm_object_utils(vector_item)
    step_t step;
    function new(string name="vector_item"); super.new(name); endfunction
  endclass

  class vector_sequence extends uvm_sequence #(vector_item);
    `uvm_object_utils(vector_sequence)
    campaign plan;
    function new(string name="vector_sequence"); super.new(name); endfunction
    task body();
      vector_item it;
      foreach (plan.items[i]) begin
        it = vector_item::type_id::create("it");
        start_item(it);
        it.step = plan.items[i];
        finish_item(it);
      end
    endtask
  endclass

  class vector_driver extends uvm_driver #(vector_item);
    `uvm_component_utils(vector_driver)
    virtual cpu16_if vif;
    function new(string name, uvm_component parent); super.new(name,parent); endfunction
    task run_phase(uvm_phase phase);
      vector_item it;
      vif.initialize();
      forever begin
        seq_item_port.get_next_item(it);
        vif.execute(it.step);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class vector_sample extends uvm_sequence_item;
    `uvm_object_utils(vector_sample)
    sample_t pins;
    function new(string name="vector_sample"); super.new(name); endfunction
  endclass

  class vector_monitor extends uvm_monitor;
    `uvm_component_utils(vector_monitor)
    virtual cpu16_if vif;
    uvm_analysis_port #(vector_sample) events;
    function new(string name, uvm_component parent);
      super.new(name,parent);
      events = new("events",this);
    endfunction
    task run_phase(uvm_phase phase);
      vector_sample event_item;
      forever begin
        @(posedge vif.clk);
        event_item = new();
        event_item.pins = vif.observe();
        events.write(event_item);
      end
    endtask
  endclass

  class vector_scoreboard extends uvm_subscriber #(vector_sample);
    `uvm_component_utils(vector_scoreboard)
    reference model;
    bit [63:0] shapes;
    bit [15:0] positions;
    covergroup vec_shape with function sample(bit [1:0] sew, bit [1:0] group, bit [1:0] policy);
      element_width: coverpoint sew { bins sizes[] = {[0:3]}; }
      register_group: coverpoint group { bins groups[] = {[0:3]}; }
      inactive_policy: coverpoint policy { bins policies[] = {[0:3]}; }
      config_cross: cross element_width, register_group, inactive_policy;
    endgroup
    covergroup exception_path with function sample(bit store, bit [2:0] element);
      direction: coverpoint store { bins load={0}; bins write_mem={1}; }
      position: coverpoint element { bins indices[] = {[0:7]}; }
      restart_cross: cross direction, position;
    endgroup
    function new(string name, uvm_component parent);
      super.new(name,parent);
      vec_shape = new();
      exception_path = new();
    endfunction
    function void write(vector_sample t);
      sample_t s;
      s = t.pins;
      model.tick(s);
      if (s.complete && !s.done.trap && s.step.cmd.insn[6:0]==7'h57 &&
          s.step.cmd.insn[14:12]==0 && !s.step.cmd.insn[25] && s.vl!=0) begin
        vec_shape.sample(s.vtype[4:3],s.vtype[1:0],s.vtype[7:6]);
        shapes[{s.vtype[4:3],s.vtype[1:0],s.vtype[7:6]}] = 1;
      end
      if (s.complete && s.done.trap && s.done.cause!=2) begin
        exception_path.sample(s.step.cmd.insn[5],s.vstart[2:0]);
        positions[{s.step.cmd.insn[5],s.vstart[2:0]}] = 1;
      end
    endfunction
  endclass

  class cpu16_test extends uvm_test;
    `uvm_component_utils(cpu16_test)
    virtual cpu16_if vif;
    uvm_sequencer #(vector_item) sequencer;
    vector_monitor monitor;
    vector_driver driver;
    vector_scoreboard scoreboard;
    function new(string name, uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual cpu16_if)::get(this,"","vif",vif))
        `uvm_fatal("VIF","Missing vector interface")
      sequencer = new("sequencer",this);
      driver = vector_driver::type_id::create("driver",this);
      monitor = vector_monitor::type_id::create("monitor",this);
      scoreboard = vector_scoreboard::type_id::create("scoreboard",this);
      driver.vif = vif;
      monitor.vif = vif;
      scoreboard.model = new(vif.vlen);
    endfunction
    function void connect_phase(uvm_phase phase);
      driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.events.connect(scoreboard.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      vector_sequence seq;
      phase.raise_objection(this);
      seq = vector_sequence::type_id::create("seq");
      seq.plan = new(vif.vlen,vif.seed);
      seq.plan.build();
      seq.start(sequencer);
      scoreboard.model.finish(seq.plan.items.size());
      if (!(&scoreboard.shapes) || !(&scoreboard.positions))
        `uvm_fatal("COVERAGE","Missing active shape or restart position")
      `uvm_info("CPU16_UVM_PASS","64 masked configurations and 16 fault positions checked",UVM_NONE)
      phase.drop_objection(this);
    endtask
  endclass
endpackage
