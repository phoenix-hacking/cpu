`timescale 1ns/1ps
interface cpu21_link(input bit clk);
  import cpu21_pkg::*;
  logic run,finished,permit,accept,retire,reset_n;
  req_t req;
  cmd_t cmd[CH];
  rsp_t rsp;
endinterface

package cpu21_uvm_pkg;
  import uvm_pkg::*;
  import cpu21_pkg::*;
  `include "uvm_macros.svh"

  class pressure_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual cpu21_link vif;
    function new(string name="pressure_sequence"); super.new(name); endfunction
    task body();
      int n;
      vif.run=1;
      while(!vif.finished) begin
        @(negedge vif.clk);
        n++;
        vif.permit=n%17>=6 && n%31>=3;
      end
    endtask
  endclass
  class event_item extends uvm_sequence_item;
    key_t key;
    int kind,ch,bank,rank;
    bit wr,err;
    function new(string name="event_item"); super.new(name); endfunction
  endclass
  class bus_monitor extends uvm_monitor;
    virtual cpu21_link vif;
    uvm_analysis_port #(event_item) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);
      ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.reset_n) begin
          if(vif.accept) begin
            event_item e=new();
            e.kind=0; e.key=vif.req.key; e.wr=vif.req.write; ap.write(e);
          end
          for(int c=0;c<CH;c++) if(vif.cmd[c].op inside {READ,WRITE}) begin
            event_item e=new();
            e.kind=1; e.ch=c; e.bank=int'(vif.cmd[c].bank);
            e.rank=int'(vif.cmd[c].rank); e.key=vif.cmd[c].key;
            e.wr=vif.cmd[c].op==WRITE; ap.write(e);
          end
          if(vif.retire) begin
            event_item e=new();
            e.kind=2; e.key=vif.rsp.key; e.err=vif.rsp.error; ap.write(e);
          end
        end
      end
    endtask
  endclass
  class command_scoreboard extends uvm_subscriber #(event_item);
    int pending[key_t],samples[64],accepted,completed,errors;
    bit direction[key_t];
    covergroup transfers with function sample(int ch,int rank,int bank,bit wr);
      channels: coverpoint ch {bins ports[]={[0:1]};}
      ranks: coverpoint rank {bins chips[]={[0:1]};}
      banks: coverpoint bank {bins units[]={[0:7]};}
      operation: coverpoint wr {bins ops[]={[0:1]};}
      geometry: cross channels,ranks,banks,operation;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      transfers=new();
    endfunction
    function void write(event_item t);
      case(t.kind)
        0: begin
          if(pending.exists(t.key)) $fatal(1,"C21_UVM_DUPLICATE");
          pending[t.key]=0; direction[t.key]=t.wr; accepted++;
        end
        1: begin
          if(!pending.exists(t.key) || direction[t.key]!=t.wr) $fatal(1,"C21_UVM_DIRECTION");
          pending[t.key]++;
          samples[t.ch*32+t.rank*16+t.bank*2+int'(t.wr)]++;
          transfers.sample(t.ch,t.rank,t.bank,t.wr);
        end
        2: begin
          if(!pending.exists(t.key) || (pending[t.key]==0)!=t.err || pending[t.key]>3)
            $fatal(1,"C21_UVM_OUTCOME");
          pending.delete(t.key); direction.delete(t.key);
          if(t.err) errors++;
          completed++;
        end
      endcase
    endfunction
  endclass
  class dram_test extends uvm_test;
    `uvm_component_utils(dram_test)
    bus_monitor monitor;
    command_scoreboard ledger;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      monitor=new("monitor",this); ledger=new("ledger",this);
      if(!uvm_config_db#(virtual cpu21_link)::get(this,"","vif",monitor.vif))
        `uvm_fatal("LINK","missing cpu21 interface")
    endfunction
    function void connect_phase(uvm_phase phase);
      monitor.ap.connect(ledger.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      pressure_sequence seq=new();
      phase.raise_objection(this);
      seq.vif=monitor.vif;
      seq.start(null);
      foreach(ledger.samples[i]) begin
        if(ledger.samples[i]==0) $fatal(1,"C21_UVM_HOLE bin=%0d",i);
        $display("C21_UVM_BIN n=%0d hits=%0d",i,ledger.samples[i]);
      end
      if(ledger.pending.num()!=0 || ledger.completed!=ledger.accepted ||
         ledger.completed<1024 || ledger.errors!=5) $fatal(1,"C21_UVM_DRAIN");
      $display("C21_UVM_PASS completed=%0d bins=64",ledger.completed);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
module cpu21_uvm_top;
  import uvm_pkg::*;
  import cpu21_uvm_pkg::*;
  cpu21_tb #(.USE_UVM(1)) bench();
  cpu21_link link(bench.clk);
  assign bench.run=link.run;
  assign bench.permit=link.permit;
  assign link.reset_n=bench.rst_n && !bench.cfg_error;
  assign link.finished=bench.finished;
  assign link.req=bench.req;
  assign link.rsp=bench.rsp;
  assign link.cmd=bench.cmd;
  assign link.accept=bench.req_valid && bench.req_ready;
  assign link.retire=bench.rsp_valid && bench.rsp_ready;
  initial begin
    uvm_config_db#(virtual cpu21_link)::set(null,"*","vif",link);
    run_test("dram_test");
  end
endmodule
