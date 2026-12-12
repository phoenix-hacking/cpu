`timescale 1ns/1ps
// Independent passive view of a four-lane, one-bank run. The observer
// receives the issue and resolution wires, never the driver's trial IDs.
interface window_trace(input bit clk);
  import cpu16_pkg::*;
  bit finished, reset, issue, chain, resolve, retire, producer, descendant, leaf;
  bit collect, save, rr, wr;
  logic [1:0] reason, sew;
  logic [7:0] demand;
  command_t cmd, child, addi;
  completion_t result;
  logic [31:0] epoch;
  logic [63:0] tag;
endinterface

package cpu16_window_uvm;
  import uvm_pkg::*;
  import cpu16_pkg::*;
  `include "uvm_macros.svh"
  class window_sample extends uvm_sequence_item;
    bit reset, issue, chain, resolve, retire, producer, descendant, leaf;
    bit collect, save, rr, wr;
    logic [1:0] reason, sew;
    logic [7:0] demand;
    command_t cmd, child, addi;
    completion_t result;
    logic [31:0] epoch;
    logic [63:0] tag;
    function new(string name="window_sample");
      super.new(name);
    endfunction
  endclass

  class window_monitor extends uvm_monitor;
    virtual window_trace vif;
    uvm_analysis_port #(window_sample) events;
    function new(string name, uvm_component parent);
      super.new(name,parent);
      events=new("events",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        window_sample s;
        @(posedge vif.clk);
        if (vif.reset || vif.issue || vif.resolve || vif.retire || vif.producer ||
            vif.descendant || vif.leaf || vif.collect || vif.save) begin
          s=new();
          s.reset=vif.reset; s.issue=vif.issue; s.chain=vif.chain; s.resolve=vif.resolve;
          s.retire=vif.retire; s.producer=vif.producer; s.descendant=vif.descendant;
          s.leaf=vif.leaf; s.collect=vif.collect; s.save=vif.save; s.rr=vif.rr; s.wr=vif.wr;
          s.reason=vif.reason; s.sew=vif.sew; s.demand=vif.demand;
          s.cmd=vif.cmd; s.child=vif.child; s.addi=vif.addi; s.result=vif.result;
          s.epoch=vif.epoch; s.tag=vif.tag;
          events.write(s);
        end
      end
    endtask
  endclass

  class window_scoreboard extends uvm_subscriber #(window_sample);
    command_t owners[3];
    int count, next, beats, children, leaves, cuts, releases, slots, groups;
    bit paired, scalar, approved;
    covergroup banked with function sample(int size, int op, bit wr, bit held, int degree);
      width_cp: coverpoint size { bins widths[] = {[0:2]}; }
      op_cp: coverpoint op { bins ops[] = {[0:3]}; }
      dir_cp: coverpoint wr { bins dirs[] = {[0:1]}; }
      hold_cp: coverpoint held { bins holds[] = {[0:1]}; }
      lanes_cp: coverpoint degree { bins lanes[] = {[0:2]}; }
      ports: cross width_cp, op_cp, dir_cp, hold_cp, lanes_cp;
    endgroup
    covergroup replayed with function sample(int cut, int why, bit integer_path);
      position: coverpoint cut { bins beats[] = {[0:2]}; }
      recovery: coverpoint why { bins reasons[] = {[0:2]}; }
      path: coverpoint integer_path { bins paths[] = {[0:1]}; }
      kills: cross position, recovery, path;
    endgroup
    function new(string name, uvm_component parent);
      super.new(name,parent);
      banked=new();
      replayed=new();
    endfunction
    function void write(window_sample t);
      if (t.reset) begin count=0; return; end
      if (t.issue) begin
        if (count!=0) $fatal(1,"WINDOW_UVM_OVERLAP");
        owners[0]=t.cmd; owners[1]=t.child; owners[2]=t.addi;
        paired=t.chain;
        scalar=t.child.insn[14:12]==2;
        count=paired ? (scalar ? 3:2) : 1;
        beats=0; children=0; leaves=0; next=0; approved=0;
      end
      if (!paired && (t.collect || t.save) && $countones(t.demand)>1) begin
        int lanes;
        lanes=0;
        for (int k=0;k<4;k++) if (|t.demand[2*k+:2]) lanes++;
        if (lanes inside {1,2,4}) begin
          banked.sample(t.sew,owners[0].insn[27:26],t.save,!(t.save ? t.wr:t.rr),
                        lanes==4 ? 2:lanes-1);
          groups++;
        end
      end
      if (t.producer) beats++;
      if (t.descendant) children++;
      if (t.leaf) leaves++;
      if (t.resolve) begin
        if (!paired || count==0 || approved || t.epoch!=owners[0].epoch || t.tag!=owners[0].tag)
          $fatal(1,"WINDOW_UVM_ID");
        if (t.reason==0) begin
          if (beats!=8) $fatal(1,"WINDOW_UVM_SHORT");
          approved=1;
          releases++;
        end else begin
          if (beats!=0) begin
            if (!(beats inside {1,4,8}) || children!=(scalar ? 1:beats) || leaves!=int'(scalar))
              $fatal(1,"WINDOW_UVM_CUT");
            replayed.sample(beats==1 ? 0:beats==4 ? 1:2,int'(t.reason)-1,scalar);
            cuts++;
          end
          count=0;
        end
      end
      if (t.retire) begin
        if (count==0 || (paired && !approved && !t.result.trap) ||
            t.result.epoch!=owners[next].epoch || t.result.tag!=owners[next].tag ||
            t.result.pc!=owners[next].pc) $fatal(1,"WINDOW_UVM_ORDER");
        if (approved) slots++;
        if (t.result.trap || next+1==count) count=0;
        else next++;
      end
    endfunction
  endclass

  class window_test extends uvm_test;
    `uvm_component_utils(window_test)
    window_monitor mon;
    window_scoreboard sb;
    function new(string name, uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon=new("mon",this);
      sb=new("sb",this);
      if (!uvm_config_db#(virtual window_trace)::get(this,"","vif",mon.vif))
        `uvm_fatal("TRACE","Missing issue trace")
    endfunction
    function void connect_phase(uvm_phase phase);
      mon.events.connect(sb.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      wait(mon.vif.finished);
      if (sb.count!=0 || sb.cuts!=18 || sb.releases!=20 || sb.slots!=50 || sb.groups==0)
        `uvm_fatal("WINDOW","Incomplete group or missing observations")
      $display("WINDOW_UVM_PASS cuts=%0d approvals=%0d slots=%0d conflicts=%0d",
               sb.cuts,sb.releases,sb.slots,sb.groups);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu16_window_uvm_top;
  import uvm_pkg::*;
  import cpu16_window_uvm::*;
  cpu16_window_tb #(.LANES(4),.BANKS(1),.USE_UVM(1)) bench();
  window_trace trace(bench.clk);
  assign trace.finished=bench.finished;
  assign trace.reset=!bench.rst_n;
  assign trace.issue=bench.send && bench.ready;
  assign trace.cmd=bench.cmd;
  assign trace.child=bench.child;
  assign trace.addi=bench.leaf;
  assign trace.chain=bench.chain;
  assign trace.resolve=bench.resolve && bench.allowed;
  assign trace.reason=bench.reason;
  assign trace.epoch=bench.epoch;
  assign trace.tag=bench.tag;
  assign trace.retire=bench.valid && bench.accept;
  assign trace.result=bench.done;
  assign trace.producer=bench.dut.execute_parent;
  assign trace.descendant=bench.dut.execute_child;
  assign trace.leaf=bench.dut.state_q==bench.dut.SCALAR_EXEC && !bench.canceled;
  assign trace.collect=bench.dut.collecting;
  assign trace.save=bench.dut.saving;
  assign trace.demand=bench.dut.reads | bench.dut.writes;
  assign trace.sew=bench.typ[4:3];
  assign trace.rr=bench.rr[0];
  assign trace.wr=bench.wr[0];
  initial begin
    uvm_config_db#(virtual window_trace)::set(null,"*","vif",trace);
    run_test("window_test");
  end
endmodule
