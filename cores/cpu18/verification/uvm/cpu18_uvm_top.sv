`timescale 1ns/1ps
interface cpu18_link(input bit clk);
  logic rst_n,finished;
  cpu18_pkg::event_t ev[8];
  cpu18_pkg::rsp_t rsp[8];
  logic [7:0] done,permit;
endinterface

package cpu18_uvm_pkg;
  import uvm_pkg::*;
  import cpu18_pkg::*;
  `include "uvm_macros.svh"
  // The sequence controls independent publication stalls at all eight
  // homes. The common SV program drives requests and its own byte oracle.
  class service_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual cpu18_link vif;
    function new(string name="service_sequence");
      super.new(name);
    endfunction
    virtual task body();
      int n;
      vif.permit='0;
      while(!vif.finished) begin
        @(negedge vif.clk);
        for(int i=0;i<8;i++) vif.permit[i]=(i+n)%5>=2;
        n++;
      end
    endtask
  endclass
  class observation extends uvm_sequence_item;
    key_t key;
    op_t op;
    bit dirty,partial;
    int kind;
    function new(string name="observation");
      super.new(name);
    endfunction
  endclass
  class link_monitor extends uvm_monitor;
    virtual cpu18_link vif;
    uvm_analysis_port #(observation) samples;
    function new(string name,uvm_component parent);
      super.new(name,parent);
      samples=new("samples",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n) for(int i=0;i<8;i++) begin
          if(vif.ev[i].start || vif.ev[i].grant) begin
            observation t=new();
            t.kind=vif.ev[i].grant ? 1 : 0;
            t.key=vif.ev[i].work.key;t.op=vif.ev[i].work.req.op;
            t.dirty=vif.ev[i].before_state.modified;
            t.partial=vif.ev[i].work.req.bytes!=8'hff;
            samples.write(t);
          end
          if(vif.done[i]) begin
            observation t=new();
            t.kind=2;t.key=vif.rsp[i].key;
            samples.write(t);
          end
        end
      end
    endtask
  endclass
  class grant_checker extends uvm_subscriber #(observation);
    int state[8],bins_hit[64],completed,writes;
    key_t live[8];
    covergroup grants with function sample(int agent,bit remote,bit dirty,bit partial);
      a: coverpoint agent {bins tiles[]={[0:7]};}
      r: coverpoint remote {bins locality[]={[0:1]};}
      d: coverpoint dirty {bins prior[]={[0:1]};}
      b: coverpoint partial {bins mask[]={[0:1]};}
      ownership: cross a,r,d,b;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      grants=new();
    endfunction
    function void write(observation t);
      int i,n;
      bit remote;
      i=int'(t.key.src);
      if(state[i]!=t.kind || (t.kind!=0 && live[i]!=t.key)) $fatal(1,"C18_UVM_TRANSACTION");
      case(t.kind)
        0: begin state[i]=1; live[i]=t.key; end
        1: begin
          state[i]=2;
          if(t.op==GETM) begin
            remote=t.key.src!=t.key.home;
            n=8*i+int'({remote,t.dirty,t.partial});
            writes++;bins_hit[n]++;
            grants.sample(i,remote,t.dirty,t.partial);
          end
        end
        2: begin completed++;state[i]=0;end
      endcase
    endfunction
  endclass
  class directory_test extends uvm_test;
    `uvm_component_utils(directory_test)
    link_monitor monitor;
    grant_checker scoreboard;
    function new(string name,uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      monitor=new("monitor",this);scoreboard=new("scoreboard",this);
      if(!uvm_config_db#(virtual cpu18_link)::get(this,"","vif",monitor.vif))
        `uvm_fatal("LINK","Missing directory observation interface")
    endfunction
    function void connect_phase(uvm_phase phase);
      monitor.samples.connect(scoreboard.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      service_sequence sequence_driver=new();
      phase.raise_objection(this);
      sequence_driver.vif=monitor.vif;
      sequence_driver.start(null);
      foreach(scoreboard.bins_hit[i]) begin
        if(scoreboard.bins_hit[i]<=0) $fatal(1,"C18_UVM_HOLE");
        $display("C18_UVM_BIN n=%0d count=%0d",i,scoreboard.bins_hit[i]);
      end
      foreach(scoreboard.state[i]) if(scoreboard.state[i]!=0) $fatal(1,"C18_UVM_PENDING");
      if(scoreboard.completed!=160 || scoreboard.writes!=96) $fatal(1,"C18_UVM_COUNTS");
      $display("C18_UVM_PASS completions=160 writes=96 bins=64");
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu18_uvm_top;
  import uvm_pkg::*;
  import cpu18_uvm_pkg::*;
  cpu18_tb #(.USE_UVM(1)) bench();
  cpu18_link link(bench.clk);
  assign link.rst_n=bench.rst_n;
  assign link.finished=bench.finished;
  assign link.ev=bench.ev;
  assign link.rsp=bench.rsp;
  assign link.done=bench.reply & bench.accept;
  assign bench.service_permit=link.permit;
  initial begin
    uvm_config_db#(virtual cpu18_link)::set(null,"*","vif",link);
    run_test("directory_test");
  end
endmodule
