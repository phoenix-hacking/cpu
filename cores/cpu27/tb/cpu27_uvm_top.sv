`timescale 1ns/1ps
interface window_if(input bit clk);
  import cpu27_pkg::*;
  bit rst_n,grant;
  config_t cfg;
  bit [15:0] epoch;
  bit [3:0] count;
  logic [3:0] accepted;
  uop_t u[8];
  result_t wb[8];
  logic [7:0] ack,stale;
  issue_t issued[8];
  retire_t retired[8];
  id_t ids[8];
  stats_t stats;
  logic [15:0] active,promoted,live,ready;
  logic [23:0] available;
  int slot,operand,delay_kind;
endinterface

package window_env;
  import uvm_pkg::*;
  import cpu27_pkg::*;
  `include "uvm_macros.svh"
  class sample_t extends uvm_sequence_item;
    bit run_en,indexed,promotion,producer_done;
    int slot,src,delay_kind;
    issue_t issue;
    retire_t retire;
    logic [15:0] active,live,ready;
    logic [23:0] available;
    result_t wb;
    stats_t stats;
    function new(string name="sample");super.new(name);endfunction
  endclass

  class monitor extends uvm_monitor;
    virtual window_if vif;
    uvm_analysis_port #(sample_t) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        sample_t s=new();
        @(posedge vif.clk);
        s.run_en=vif.rst_n;s.indexed=vif.cfg.indexed;
        s.slot=vif.slot;s.src=vif.operand;s.delay_kind=vif.delay_kind;
        s.promotion=vif.promoted[vif.slot];s.wb=vif.wb[0];
        s.producer_done=vif.ack[0] && s.wb.data==64'hfeeda5;
        s.issue=vif.issued[0];s.retire=vif.retired[0];
        s.stats=vif.stats;s.available=vif.available;
        s.active=vif.active;s.live=vif.live;s.ready=vif.ready;
        if(vif.rst_n && (vif.stale!=0 || (vif.wb[0].valid && !vif.ack[0]))) $fatal(1,"ACK");
        ap.write(s);
      end
    endtask
  endclass

  class predictor extends uvm_subscriber #(sample_t);
    int cycle,promo,completion,producer_issue,issued,retired;
    int total,hits[576];
    id_t producer;
    covergroup races with function sample(int ordering,int operand,int delay_class,int slot,int indexed);
      order_cp: coverpoint ordering {bins a[]={ [0:2] };}
      src_cp: coverpoint operand {bins a[]={ [0:2] };}
      delay_cp: coverpoint delay_class {bins a[]={ [0:1] };}
      slot_cp: coverpoint slot {bins a[]={ [0:15] };}
      path_cp: coverpoint indexed {bins a[]={ [0:1] };}
      full_cross: cross order_cp,src_cp,delay_cp,slot_cp,path_cp;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);races=new();
    endfunction
    function void write(sample_t s);
      int ordering,bin_id,actual_latency;
      if(!s.run_en) begin
        cycle=0;promo=0;completion=0;producer_issue=0;issued=0;retired=0;producer='0;
        return;
      end
      cycle++;
      if($countones(s.active)>1 || $countones(s.live)!=s.stats.used) $fatal(1,"IQ capacity");
      if(s.promotion && producer_issue!=0) promo=cycle;
      if(s.producer_done) begin
        if(producer!=s.wb.id || completion!=0) $fatal(1,"identity");
        completion=cycle;
      end
      if(s.retire.valid && int'(s.retire.id.seq)!=retired++) $fatal(1,"commit");
      if(s.issue.valid) begin
        if(int'(s.issue.id.seq)!=issued++) $fatal(1,"issue order");
        if(s.issue.uop.rd==1) begin
          producer=s.issue.id;producer_issue=cycle;
        end
        if(s.issue.uop.op==VEC) begin
          if(completion==0 || promo==0 || s.issue.id.slot!=s.slot ||
             cycle!=(completion>promo ? completion : promo) ||
             s.issue.src[s.src]!=64'hfeeda5 || !s.ready[s.slot]) $fatal(1,"WAKEUP");
          for(int k=0;k<3;k++) if(k!=s.src && s.issue.src[k]!=0) $fatal(1,"source");
          ordering=completion<promo ? 0 : completion==promo ? 1 : 2;
          actual_latency=int'(completion-producer_issue>=6);
          if(actual_latency!=s.delay_kind) $fatal(1,"latency");
          bin_id=((((ordering*3+s.src)*2+actual_latency)*16+s.slot)*2+int'(s.indexed));
          races.sample(ordering,s.src,actual_latency,s.slot,int'(s.indexed));
          hits[bin_id]++;total++;
        end
      end
      if(producer_issue!=0 && completion==0 && s.available[producer.p]) $fatal(1,"premature release");
    endfunction
  endclass

  class race_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual window_if v;
    function new(string name="races");super.new(name);endfunction
    task step();
      @(negedge v.clk);
      v.count=0;v.wb[0]='0;
    endtask
    task body();
      int pad,left;
      id_t prod,barrier;
      for(int target=0;target<16;target++) for(int path=0;path<2;path++)
        for(int src=0;src<3;src++) for(int slow=0;slow<2;slow++) for(int timing=0;timing<3;timing++) begin
          v.rst_n=0;v.grant=0;step();
          v.slot=target;v.operand=src;v.delay_kind=slow;v.epoch++;
          v.cfg='{16,1,24,1,0,1'(path),1};
          v.rst_n=1;
          pad=(target+14)%16;
          left=pad+1;
          while(left>0) begin
            for(int j=0;j<8;j++) v.u[j]='0;
            v.count=left>8 ? 8 : 4'(left);
            if(left<=8) v.u[left-1].rd=1;
            #1;if(v.accepted!=v.count) $fatal(1,"fill");
            left-=int'(v.count);step();
          end
          v.grant=1;
          for(int k=0;k<pad;k++) begin
            id_t tmp;
            #1;tmp=v.issued[0].id;
            step();v.wb[0]='{1,1,0,tmp,0};
          end
          #1;prod=v.issued[0].id;
          if(!v.issued[0].valid || v.issued[0].uop.rd!=1) $fatal(1,"producer");
          step();v.grant=0;
          v.u[0]='0;v.u[1]='0;v.u[1].op=VEC;v.u[1].rs[src]=1;v.count=2;
          #1;barrier=v.ids[0];
          if(v.accepted!=2 || int'(v.ids[1].slot)!=target) $fatal(1,"consumer");
          step();
          if(slow!=0) repeat(5) step();
          v.grant=1;
          if(timing==0) v.wb[0]='{1,1,0,prod,64'hfeeda5};
          step();
          if(timing==1) v.wb[0]='{1,1,0,prod,64'hfeeda5};
          step();
          if(timing==2) v.wb[0]='{1,1,0,prod,64'hfeeda5};
          step();
          v.wb[0]='{1,1,0,barrier,0};
          step();
        end
    endtask
  endclass
  class window_test extends uvm_test;
    `uvm_component_utils(window_test)
    monitor mon;
    predictor sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual window_if)::get(this,"","bus",mon.vif)) $fatal(1,"VIF");
    endfunction
    function void connect_phase(uvm_phase phase);mon.ap.connect(sb.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      race_sequence seq=new();
      phase.raise_objection(this);seq.v=mon.vif;seq.start(null);
      for(int i=0;i<576;i++) if(sb.hits[i]!=1) $fatal(1,"cross %d",i);
      $display("CPU27_UVM_PASS transactions=%0d cross=576",sb.total);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
module cpu27_uvm_top;
  import uvm_pkg::*;
  import window_env::*;
  bit clk;
  always #5 clk=~clk;
  window_if bus(clk);
  cpu27_window #(.N(16)) dut(.clk,.rst_n(bus.rst_n),.enable_i(1),.grant_i(bus.grant),.commit_i(1),
    .epoch_i(bus.epoch),.cfg_i(bus.cfg),.count_i(bus.count),.dispatch_i(bus.u),
    .accepted_o(bus.accepted),.rename_o(bus.ids),.ctrl_i('0),.wb_i(bus.wb),
    .wb_accept_o(bus.ack),.stale_o(bus.stale),.issue_o(bus.issued),.retire_o(bus.retired),
    .stats_o(bus.stats),.active_o(bus.active),.promote_o(bus.promoted),.live_o(bus.live),
    .ready_o(bus.ready),.free_o(bus.available));
  initial begin
    uvm_config_db#(virtual window_if)::set(null,"*","bus",bus);
    run_test("window_test");
  end
  initial #500000 $fatal(1,"UVM_TIMEOUT");
endmodule
