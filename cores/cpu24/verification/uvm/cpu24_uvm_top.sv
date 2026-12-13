`timescale 1ns/1ps
interface engine_if(input bit clk);
  import cpu24_pkg::*;
  bit rst_n,map_valid,send,consume,pause_req,irq_enable;
  logic map_ready,ready,complete,irq,busy,valid,write_req,accept,reply;
  logic [31:0] addr,data;
  command_t cmd;
  completion_t result;
  mapping_t mapping;
endinterface

package cpu24_env;
  import cpu24_pkg::*;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  class workload extends uvm_sequence #(uvm_sequence_item);
    virtual engine_if bus;
    function new(string name="workload");super.new(name);endfunction
    task body();
      int sent,received,age;
      bit push,pop;
      sent=0;received=0;age=0;
      repeat(4) @(negedge bus.clk);
      bus.rst_n=1;
      for(int i=0;i<4;i++) begin
        bus.mapping='{2'(i),18'd0,10'(i),4'h1,4'h2};
        bus.map_valid=1;
        @(posedge bus.clk);
        if(!bus.map_ready) $fatal(1,"MAP");
        @(negedge bus.clk);
      end
      bus.map_valid=0;
      while(received<128) begin
        bus.send=sent<128;
        bus.cmd='{2'(sent),16'd1,16'(sent),32'd0,32'd256,32'd4096,
          8'(1+((sent>>2)%2)),8'(1+((sent>>3)%2)),8'(1+((sent>>4)%4)),8,8,8,0};
        bus.pause_req=age%13==9;
        bus.irq_enable=age%5!=0;
        bus.consume=age%7>=3;
        @(posedge bus.clk);
        push=bus.send && bus.ready;pop=bus.complete && bus.consume;
        @(negedge bus.clk);
        sent+=int'(push);received+=int'(pop);age++;
        if(age>50000) $fatal(1,"UVM_TIMEOUT");
      end
      if(sent!=128 || bus.busy) $fatal(1,"UVM_DRAIN");
    endtask
  endclass
  class observation extends uvm_sequence_item;
    command_t cmd;
    completion_t result;
    bit push,pop,beat,wr,reply;
    bit [31:0] addr,data;
    function new(string name="sample");super.new(name);endfunction
  endclass
  class monitor extends uvm_monitor;
    virtual engine_if bus;
    uvm_analysis_port #(observation) ap;
    function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge bus.clk);
        if(bus.rst_n) begin
          observation s=new();
          if(bus.irq!=(bus.complete && bus.irq_enable)) $fatal(1,"UVM_IRQ");
          s.push=bus.send && bus.ready;s.pop=bus.complete && bus.consume;
          s.beat=bus.valid && bus.accept;s.wr=bus.write_req;s.reply=bus.reply;
          s.cmd=bus.cmd;s.result=bus.result;s.addr=bus.addr;s.data=bus.data;
          if(s.push || s.pop || s.beat || s.reply) ap.write(s);
        end
      end
    endtask
  endclass
  class scoreboard extends uvm_subscriber #(observation);
    command_t queue[$];
    bit debt;
    int issued,visible,total,counts[64],peak;
    covergroup usage with function sample(int id,int m,int n,int k);
      c: coverpoint id {bins contexts[]={[0:3]};}
      r: coverpoint m {bins rows[]={[1:2]};}
      w: coverpoint n {bins columns[]={[1:2]};}
      d: coverpoint k {bins lengths[]={[1:4]};}
      all_shapes: cross c,r,w,d;
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);usage=new();endfunction
    function void write(observation s);
      command_t q;
      int idx,id,m,n,k;
      if(s.push) queue.push_back(s.cmd);
      if(queue.size()>peak) peak=queue.size();
      if(queue.size()==0 || queue.size()>3) $fatal(1,"UVM_OWNERSHIP");
      q=queue[0];id=int'(q.ctx);m=int'(q.m);n=int'(q.n);k=int'(q.k);
      if(s.reply) begin
        if(!debt) $fatal(1,"UVM_REPLY");
        debt=0;
      end
      if(s.beat) begin
        if(debt || s.addr[31:14]!=18'h20000+id) $fatal(1,"UVM_DOMAIN");
        debt=1;
        if(s.wr) begin
          if(s.data!=k*(id+1)*(id+1) || s.addr[13:0]!=4096+8*(visible/n)+4*(visible%n))
            $fatal(1,"UVM_PRODUCT");
          visible++;
        end else issued++;
      end
      if(s.pop) begin
        if(debt || s.result.status!=OK || q.ctx!=s.result.ctx || q.generation!=s.result.generation ||
           q.tag!=s.result.tag || visible!=m*n || s.result.visible!=visible ||
           issued!=(m+n)*k) $fatal(1,"UVM_TERMINAL");
        idx=id*16+(m-1)*8+(n-1)*4+k-1;
        counts[idx]++;total++;usage.sample(id,m,n,k);
        void'(queue.pop_front());visible=0;issued=0;
      end
    endfunction
  endclass
  class matrix_test extends uvm_test;
    `uvm_component_utils(matrix_test)
    monitor mon;
    scoreboard sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual engine_if)::get(this,"","bus",mon.bus)) $fatal(1,"UVM_INTERFACE");
    endfunction
    function void connect_phase(uvm_phase phase);mon.ap.connect(sb.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      workload seq=new();
      phase.raise_objection(this);seq.bus=mon.bus;seq.start(null);
      if(sb.total!=128 || sb.peak!=3 || sb.queue.size()!=0 || sb.debt) $fatal(1,"UVM_TOTAL");
      for(int i=0;i<64;i++) if(sb.counts[i]!=2) $fatal(1,"UVM_CROSS");
      $display("UVM24_PASS commands=%0d cross=64 samples=2 peak=%0d",sb.total,sb.peak);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu24_uvm_top;
  import uvm_pkg::*;
  import cpu24_env::*;
  bit clk;
  always #5 clk=~clk;
  engine_if bus(clk);
  int cycle;
  logic [63:0] rdata;
  assign bus.accept=cycle%4!=0;
  always_ff @(posedge clk) begin
    cycle<=cycle+1;
    bus.reply<=bus.valid && bus.accept;
    if(bus.valid && bus.accept) rdata<={8{8'(bus.addr[15:14])+8'd1}};
  end
  cpu24_matrix dut(.clk,.rst_n(bus.rst_n),.submit_i(bus.send),.command_i(bus.cmd),
    .ready_o(bus.ready),.map_valid_i(bus.map_valid),.map_i(bus.mapping),.map_ready_o(bus.map_ready),
    .pause_i(bus.pause_req),.abort_i(1'b0),.reset_i(1'b0),.irq_enable_i(bus.irq_enable),
    .consume_i(bus.consume),.busy_o(bus.busy),.irq_o(bus.irq),.complete_o(bus.complete),
    .completion_o(bus.result),.valid_o(bus.valid),.write_o(bus.write_req),
    .addr_o(bus.addr),.data_o(bus.data),.ready_i(bus.accept),.response_i(bus.reply),
    .error_i(1'b0),.rdata_i(rdata));
  initial begin
    uvm_config_db#(virtual engine_if)::set(null,"*","bus",bus);
    run_test("matrix_test");
  end
endmodule
