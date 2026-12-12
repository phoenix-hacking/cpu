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
    bit [127:0] addresses;
    bit [15:0] widths, first_faults;
    bit [7:0] reductions;
    bit [3:0] compressed;
    covergroup accesses with function sample(bit wr, bit [1:0] mop, bit [2:0] nf, bit vm);
      operation: coverpoint wr { bins direction[] = {[0:1]}; }
      addressing: coverpoint mop { bins modes[] = {[0:3]}; }
      segment: coverpoint nf { bins fields[] = {[0:7]}; }
      masking: coverpoint vm { bins enabled[] = {[0:1]}; }
      memory_cross: cross operation, addressing, segment, masking;
    endgroup
    covergroup geometry with function sample(bit [1:0] sew, bit [1:0] eew);
      base_width: coverpoint sew { bins sizes[] = {[0:3]}; }
      encoded_width: coverpoint eew { bins sizes[] = {[0:3]}; }
      width_cross: cross base_width, encoded_width;
    endgroup
    covergroup fault_first with function sample(bit trap, bit [2:0] nf);
      result_kind: coverpoint trap { bins trim={0}; bins exception={1}; }
      field_count: coverpoint nf { bins sizes[] = {[0:7]}; }
      ff_cross: cross result_kind, field_count;
    endgroup
    covergroup integer_reduce with function sample(bit [2:0] fn);
      reduction_op: coverpoint fn { bins operations[] = {[0:7]}; }
    endgroup
    covergroup integer_pack with function sample(bit [1:0] sew);
      compress_width: coverpoint sew { bins sizes[] = {[0:3]}; }
    endgroup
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
      accesses = new();
      geometry = new();
      fault_first = new();
      integer_reduce = new();
      integer_pack = new();
      vec_shape = new();
      exception_path = new();
    endfunction
    function void write(vector_sample t);
      sample_t s;
      logic [31:0] raw;
      s = t.pins;
      raw = s.step.cmd.insn;
      model.tick(s);
      // Count only accepted ordinary transfers. Whole register and packed
      // mask transfers do not have segment semantics.
      if (s.request && (raw[27:26]!=0 || raw[24:20]==0)) begin
        accesses.sample(s.req.write,raw[27:26],raw[31:29],raw[25]);
        addresses[{s.req.write,raw[27:26],raw[31:29],raw[25]}] = 1;
        geometry.sample(s.vtype[4:3],raw[13:12]);
        widths[{s.vtype[4:3],raw[13:12]}] = 1;
      end
      if (s.complete && raw[6:0]==7'h07 && raw[27:26]==0 &&
          raw[24:20]==16 && s.step.fault!=0 && !s.step.illegal) begin
        fault_first.sample(s.done.trap,raw[31:29]);
        first_faults[{s.done.trap,raw[31:29]}] = 1;
      end
      if (s.complete && !s.done.trap && raw[6:0]==7'h57 && raw[14:12]==2 && s.vl!=0) begin
        if (raw[31:26]==23) begin
          integer_pack.sample(s.vtype[4:3]);
          compressed[s.vtype[4:3]]=1;
        end else if (raw[31:29]==0) begin
          integer_reduce.sample(raw[28:26]);
          reductions[raw[28:26]]=1;
        end
      end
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
      if (!(&scoreboard.addresses) || !(&scoreboard.widths) || !(&scoreboard.first_faults) ||
          !(&scoreboard.reductions) || !(&scoreboard.compressed))
        `uvm_fatal("COVERAGE","Missing memory, fault-only-first, reduction or compression bin")
      `uvm_info("CPU16_UVM_PASS","Checked 64 shapes, 16 restarts, 128 accesses, 16 widths, 16 FF outcomes, 8 reductions and 4 compression widths",UVM_NONE)
      phase.drop_objection(this);
    endtask
  endclass
endpackage
