`timescale 1ns/1ps
interface cpu19_bus(input bit clk);
  import cpu19_pkg::*;
  bit done;
  logic [15:0] service;
  mask_t sent[16],delivered[16];
  msg_t [3:0] offered[16],returned[16];
endinterface

package cpu19_uvm_pkg;
  import uvm_pkg::*;
  import cpu19_pkg::*;
  `include "uvm_macros.svh"
  class backpressure extends uvm_sequence #(uvm_sequence_item);
    virtual cpu19_bus bus;
    function new(string name="backpressure"); super.new(name); endfunction
    task body();
      int cycle;
      while(!bus.done) begin
        @(negedge bus.clk);
        for(int i=0;i<16;i++) bus.service[i]=(cycle+3*i)%7>=3;
        cycle++;
      end
    endtask
  endclass
  class sample_item extends uvm_sequence_item;
    msg_t m;
    int terminal,vc;
    bit ejected;
    function new(string name="sample_item"); super.new(name); endfunction
  endclass
  class port_monitor extends uvm_monitor;
    virtual cpu19_bus bus;
    int endpoint;
    uvm_analysis_port #(sample_item) events;
    function new(string name,uvm_component parent);
      super.new(name,parent);events=new("events",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge bus.clk);
        for(int c=0;c<4;c++) begin
          if(bus.sent[endpoint][c]) begin
            sample_item item=new();
            item.m=bus.offered[endpoint][c];item.terminal=endpoint;item.vc=c;
            events.write(item);
          end
          if(bus.delivered[endpoint][c]) begin
            sample_item item=new();
            item.m=bus.returned[endpoint][c];item.terminal=endpoint;item.vc=c;item.ejected=1;
            events.write(item);
          end
        end
      end
    endtask
  endclass
  class mesh_score extends uvm_subscriber #(sample_item);
    msg_t ledger[header_t];
    int hits[2048],sent,received;
    covergroup transfers with function sample(int src,int dst,int kind);
      s: coverpoint src {bins from_node[]={[0:15]};}
      d: coverpoint dst {bins to_node[]={[0:15]};}
      k: coverpoint kind {bins message[]={[0:7]};}
      routes: cross s,d,k;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);transfers=new();
    endfunction
    function void write(sample_item t);
      header_t h=t.m.hdr;
      int a=int'(h.src),b=int'(h.dst),k=int'(h.kind);
      if(t.vc!=int'(channel(h.kind))) $fatal(1,"N19_UVM_CLASS");
      if(t.ejected) begin
        if(b!=t.terminal || !ledger.exists(h) || ledger[h]!=t.m) $fatal(1,"N19_UVM_ROUTE");
        ledger.delete(h);received++;hits[128*a+8*b+k]++;transfers.sample(a,b,k);
      end else begin
        if(a!=t.terminal || ledger.exists(h)) $fatal(1,"N19_UVM_ALIAS");
        ledger[h]=t.m;sent++;
      end
    endfunction
  endclass
  class mesh_test extends uvm_test;
    `uvm_component_utils(mesh_test)
    virtual cpu19_bus bus;
    port_monitor monitors[16];
    mesh_score sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu19_bus)::get(this,"","bus",bus))
        `uvm_fatal("BUS","missing mesh interface")
      sb=new("sb",this);
      for(int t=0;t<16;t++) begin
        monitors[t]=new($sformatf("endpoint%0d",t),this);
        monitors[t].endpoint=t;monitors[t].bus=bus;
      end
    endfunction
    function void connect_phase(uvm_phase phase);
      foreach(monitors[i]) monitors[i].events.connect(sb.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      backpressure seq=new();
      phase.raise_objection(this);seq.bus=bus;seq.start(null);
      if(sb.sent!=2048 || sb.received!=sb.sent || sb.ledger.num()!=0) $fatal(1,"N19_UVM_COUNT");
      foreach(sb.hits[i]) if(sb.hits[i]!=1) $fatal(1,"N19_UVM_CROSS");
      $display("N19_UVM sent=2048 delivered=2048 bins=2048 agents=16");
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu19_uvm_top;
  import uvm_pkg::*;
  import cpu19_uvm_pkg::*;
  bit clk;
  always #5 clk=~clk;
  cpu19_bus bus(clk);
  cpu19_environment #(.UVM_RUN(1)) env(.clk,.service_i(bus.service),.done(bus.done),
    .sent(bus.sent),.delivered(bus.delivered),.offered(bus.offered),.returned(bus.returned));
  initial begin
    uvm_config_db#(virtual cpu19_bus)::set(null,"*","bus",bus);
    run_test("mesh_test");
  end
endmodule
