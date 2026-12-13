`timescale 1ns/1ps
interface cpu20_link(input bit clk);
  import cpu20_pkg::*;
  logic rst_n,service;
  config_t cfg;
  req_t [2:0] req;
  logic [2:0] valid,grant;
  event_t obs;
  pmu_t pmu;
  hint_t hint;
endinterface

package cpu20_uvm_pkg;
  import cpu20_pkg::*;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  class traffic extends uvm_sequence #(uvm_sequence_item);
    virtual cpu20_link vif;
    function new(string name="traffic");
      super.new(name);
    endfunction
    task body();
      int count[3];
      vif.valid=0;vif.rst_n=0;vif.cfg='0;vif.hint='0;
      vif.cfg.readable='1;vif.cfg.normal='1;vif.cfg.ship=1;vif.cfg.engines='1;
      vif.cfg.partitioned=1;
      repeat(3) @(negedge vif.clk);
      vif.rst_n=1;
      for(int n=0;n<3072;n++) begin
        vif.cfg.quota0=3'((n/24)%5);
        vif.service=(n%7)!=0;
        vif.hint.valid=1;
        vif.hint.address=64'h80001000+64'((7*n)%16)*256;
        vif.valid=7;
        for(int p=0;p<3;p++) begin
          req_t q;
          int k;
          k=count[p];q='0;
          q.tag=4'((k/4)*7+p*5);
          q.domain=1'(k/4);
          q.signature=4'(k/8+p);
          q.data={32'(p),k,~k,32'(p+19)};
          case(k%4)
            1: q.mask=16'h5aa5;
            2: q.mask='1;
            3: q.invalidate=1;
            default: ;
          endcase
          vif.req[p]=q;
        end
        @(posedge vif.clk);
        for(int p=0;p<3;p++) if(vif.grant[p]) count[p]++;
        @(negedge vif.clk);
      end
      vif.valid=0;vif.hint='0;vif.service=1;
      repeat(4) @(negedge vif.clk);
    endtask
  endclass

  class transaction extends uvm_sequence_item;
    req_t req;
    event_t ev;
    logic [2:0] grant,valid;
    function new(string name="transaction");
      super.new(name);
    endfunction
  endclass
  class monitor extends uvm_monitor;
    virtual cpu20_link vif;
    uvm_analysis_port #(transaction) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);
      ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n) begin
          transaction txn=new();
          txn.ev=vif.obs;txn.grant=vif.grant;txn.valid=vif.valid;
          for(int p=0;p<3;p++) if(vif.grant[p]) txn.req=vif.req[p];
          ap.write(txn);
        end
      end
    endtask
  endclass
  class scoreboard extends uvm_subscriber #(transaction);
    bit [127:0] memory[16];
    int completed,counts[24],issued,retired;
    covergroup cg with function sample(int port_id,bit owner,int op);
      p: coverpoint port_id {bins agents[]={[0:2]};}
      d: coverpoint owner {bins owners[]={[0:1]};}
      o: coverpoint op {bins operations[]={[0:3]};}
      combinations: cross p,d,o;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      cg=new();
    endfunction
    function void write(transaction t);
      int p,mode;
      p=completed%3;
      if(t.ev.issued) issued++;
      retired+=int'(t.ev.canceled)+int'(t.ev.late)+int'(t.ev.prefetch);
      if(t.valid!=0) begin
        if(t.grant!=(3'd1<<p) || t.ev.prefetch || !t.ev.valid) $fatal(1,"A20_UVM_PROGRESS");
        if(t.ev.tag!=t.req.tag || t.ev.old_data!=memory[t.req.tag]) $fatal(1,"A20_UVM_MEMORY");
        for(int b=0;b<16;b++) if(t.req.mask[b]) memory[t.req.tag][8*b+:8]=t.req.data[8*b+:8];
        mode=t.req.invalidate ? 3 : t.req.mask==0 ? 0 : t.req.mask=='1 ? 2 : 1;
        counts[p*8+4*int'(t.req.domain)+mode]++;
        cg.sample(p,t.req.domain,mode);
        completed++;
      end
    endfunction
  endclass
  class bank_test extends uvm_test;
    `uvm_component_utils(bank_test)
    monitor mon;
    scoreboard sb;
    function new(string name,uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual cpu20_link)::get(this,"","vif",mon.vif))
        `uvm_fatal("CONFIG","Missing CPU20 interface")
    endfunction
    function void connect_phase(uvm_phase phase);
      mon.ap.connect(sb.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      traffic seq=new();
      phase.raise_objection(this);
      seq.vif=mon.vif;
      seq.start(null);
      foreach(sb.counts[i]) if(sb.counts[i]!=128) $fatal(1,"A20_UVM_CROSS");
      if(sb.completed!=3072 || sb.issued==0 || sb.issued!=sb.retired ||
         sb.issued!=mon.vif.pmu.issued || mon.vif.pmu.accesses!=2304) $fatal(1,"A20_UVM_ACCOUNTING");
      $display("A20_UVM completions=%0d bins=24 per_bin=128 issues=%0d",sb.completed,sb.issued);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
module cpu20_uvm_top;
  import uvm_pkg::*;
  import cpu20_uvm_pkg::*;
  bit clk;
  always #5 clk=~clk;
  cpu20_link link(clk);
  cpu20_core dut(.clk_i(clk),.rst_ni(link.rst_n),.home_i(0),.cfg_i(link.cfg),
    .flush_i(1'b0),.service_i(link.service),.valid_i(link.valid),.grant_o(link.grant),
    .req_i(link.req),.hint_i(link.hint),.event_o(link.obs),.pmu_o(link.pmu),
    .ages_o(),.meta_o(),.table_o(),.pending_o());
  initial begin
    uvm_config_db#(virtual cpu20_link)::set(null,"*","vif",link);
    run_test("bank_test");
  end
endmodule
