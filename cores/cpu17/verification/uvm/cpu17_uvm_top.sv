`timescale 1ns/1ps
interface cpu17_trace(input bit clk);
  bit rst_n,finished;
  int unsigned epoch;
  cpu08_pkg::issue_t op[2][5];
  cpu08_pkg::result_t result[2][5];
  cpu17_pkg::owner_t owner[2][5];
  logic [4:0] accepted[2],ready[2];
endinterface

package cpu17_uvm_pkg;
  import uvm_pkg::*;
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  `include "uvm_macros.svh"

  class port_event extends uvm_sequence_item;
    int unsigned cycle,epoch;
    int hart,port_id;
    bit allocation;
    issue_t op;
    result_t result;
    owner_t owner;
    function new(string name="port_event");
      super.new(name);
    endfunction
  endclass

  class port_monitor extends uvm_monitor;
    virtual cpu17_trace vif;
    uvm_analysis_port #(port_event) events;
    function new(string name,uvm_component parent);
      super.new(name,parent);
      events=new("events",this);
    endfunction
    task run_phase(uvm_phase phase);
      int unsigned cycle;
      forever begin
        @(posedge vif.clk);
        cycle++;
        if(vif.rst_n) for(int h=0;h<2;h++) for(int p=0;p<FU_COUNT;p++) begin
          if(vif.accepted[h][p] || (vif.result[h][p].valid && vif.ready[h][p])) begin
            port_event t=new();
            t.cycle=cycle;
            t.hart=h;
            t.port_id=p;
            t.epoch=vif.epoch;
            t.allocation=vif.accepted[h][p];
            t.op=vif.op[h][p];
            t.result=vif.result[h][p];
            t.owner=vif.owner[h][p];
            events.write(t);
          end
        end
      end
    endtask
  endclass

  // The subscriber sees no trial numbers or requested coverage cells.
  // It derives the cross from accepted instructions and completion edges.
  class identity_scoreboard extends uvm_subscriber #(port_event);
    port_event issued[2],done[2];
    int hits[24],pairs;
    covergroup identity with function sample(bit pc,bit tag,int kind,bit together);
      pc_cp: coverpoint pc { bins states[] = {[0:1]}; }
      tag_cp: coverpoint tag { bins states[] = {[0:1]}; }
      class_cp: coverpoint kind { bins classes[] = {[0:2]}; }
      time_cp: coverpoint together { bins states[] = {[0:1]}; }
      collisions: cross pc_cp,tag_cp,class_cp,time_cp;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      identity=new();
    endfunction
    function void write(port_event t);
      int h=t.hart;
      if(t.allocation) begin
        if(issued[h]!=null || !t.op.valid) $fatal(1,"CPU17_UVM_OVERLAP");
        issued[h]=t;
      end else begin
        issue_t x;
        if(issued[h]==null || done[h]!=null) $fatal(1,"CPU17_UVM_ORPHAN");
        x=issued[h].op;
        if(t.port_id!=issued[h].port_id || t.owner.hart!=bit'(h) ||
           t.owner.epoch!=issued[h].epoch || t.epoch!=issued[h].epoch ||
           t.owner.token!=x.token || t.result.token!=x.token || t.owner.pc!=x.uop.pc ||
           t.owner.rd!=x.uop.insn[11:7] || t.result.next_pc!=x.uop.pc+4 ||
           !t.owner.writes || t.owner.fp!=(t.port_id==FU_FP) || t.result.fault)
          $fatal(1,"CPU17_UVM_IDENTITY");
        done[h]=t;
        if(done[0]!=null && done[1]!=null) begin
          bit pc,tag,together;
          int k,index;
          if(done[0].port_id!=done[1].port_id) $fatal(1,"CPU17_UVM_MIXED_PAIR");
          case(t.port_id)
            FU_ALU0:k=0;
            FU_FP:k=1;
            FU_SERIAL:begin
              if(issued[0].op.uop.insn[6:0]!=7'h57 || issued[1].op.uop.insn[6:0]!=7'h57)
                $fatal(1,"CPU17_UVM_NOT_RVV");
              k=2;
            end
            default:$fatal(1,"CPU17_UVM_CLASS");
          endcase
          pc=issued[0].op.uop.pc==issued[1].op.uop.pc;
          tag=issued[0].op.token==issued[1].op.token;
          together=done[0].cycle==done[1].cycle;
          index=k*8+int'({pc,tag,together});
          hits[index]++;
          pairs++;
          identity.sample(pc,tag,k,together);
          $display("CPU17_CELL V001.class%0d.samepc%0b.sametag%0b.together%0b 1",k,pc,tag,together);
          for(int i=0;i<2;i++) begin issued[i]=null;done[i]=null;end
        end
      end
    endfunction
  endclass

  class collision_test extends uvm_test;
    `uvm_component_utils(collision_test)
    port_monitor monitor;
    identity_scoreboard scoreboard;
    function new(string name,uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      monitor=new("monitor",this);
      scoreboard=new("scoreboard",this);
      if(!uvm_config_db#(virtual cpu17_trace)::get(this,"","vif",monitor.vif))
        `uvm_fatal("TRACE","No CPU17 port interface")
    endfunction
    function void connect_phase(uvm_phase phase);
      monitor.events.connect(scoreboard.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      wait(monitor.vif.finished);
      foreach(scoreboard.hits[i]) if(scoreboard.hits[i]!=1) $fatal(1,"CPU17_UVM_HOLE %d",i);
      if(scoreboard.pairs!=24 || scoreboard.issued[0]!=null || scoreboard.issued[1]!=null)
        $fatal(1,"CPU17_UVM_BALANCE");
      $display("CPU17_UVM_PASS pairs=%0d",scoreboard.pairs);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu17_uvm_top;
  import uvm_pkg::*;
  import cpu17_uvm_pkg::*;
  cpu17_tb #(.USE_UVM(1)) bench();
  cpu17_trace trace(bench.clk);
  assign trace.rst_n=bench.rst_n;
  assign trace.finished=bench.finished;
  assign trace.epoch=bench.epoch;
  assign trace.op=bench.op;
  assign trace.accepted=bench.fire;
  assign trace.result=bench.result;
  assign trace.owner=bench.owner;
  assign trace.ready=bench.take;
  initial begin
    uvm_config_db#(virtual cpu17_trace)::set(null,"*","vif",trace);
    run_test("collision_test");
  end
endmodule
