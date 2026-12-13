`timescale 1ns/1ps
interface cpu23_if(input bit clk);
  bit rst_n,write,valid,take,hold;
  logic [11:0] offset;
  logic [63:0] wdata,rdata;
  logic ready,done,cfg_ready,irq;
  cpu23_pkg::dma_t dma;
  cpu23_pkg::completion_t rsp;
  logic [63:0] ram[2048];
endinterface

package cpu23_env;
  import uvm_pkg::*;
  import cpu23_pkg::*;
  `include "uvm_macros.svh"

  class queue_status extends uvm_reg;
    uvm_reg_field en,on_bit,illegal;
    function new(string name="cqcsr");
      super.new(name,32,UVM_NO_COVERAGE);
    endfunction
    virtual function void build();
      en=new("enable");on_bit=new("active");illegal=new("cmd_ill");
      en.configure(this,2,0,"RW",0,0,1,0,0);
      on_bit.configure(this,1,16,"RO",1,0,1,0,0);
      illegal.configure(this,1,10,"W1C",1,0,1,0,0);
    endfunction
    function void host_write(logic [63:0] x);
      uvm_reg_data_t expected;
      expected=get_mirrored_value();
      if((!expected[0] && x[0]) || (x[10] && !$test$plusargs("MUTATE_CQ_W1C"))) expected[10]=0;
      expected[1:0]=x[1:0];expected[16]=x[0];
      if(!predict(expected)) $fatal(1,"RAL prediction failed");
    endfunction
    function void bad_command();
      if(!predict(get_mirrored_value()|64'h400)) $fatal(1,"RAL illegal");
    endfunction
  endclass
  class io_block extends uvm_reg_block;
    queue_status cqcsr;
    function new(string name="iommu");super.new(name,UVM_NO_COVERAGE);endfunction
    virtual function void build();
      default_map=create_map("csr",0,4,UVM_LITTLE_ENDIAN);
      cqcsr=new();cqcsr.configure(this);cqcsr.build();
      default_map.add_reg(cqcsr,'h48,"RW");
      lock_model();reset();
    endfunction
  endclass
  class observation extends uvm_sequence_item;
    bit start_tx,end_tx,mmio;
    logic [11:0] offset;
    logic [63:0] wdata;
    dma_t req;completion_t rsp;
    function new();super.new("observation");endfunction
  endclass
  class monitor extends uvm_component;
    virtual cpu23_if bus;
    uvm_analysis_port #(observation) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        observation item;
        @(posedge bus.clk);
        if(!bus.rst_n) continue;
        item=new();
        item.start_tx=bus.valid && bus.ready;item.end_tx=bus.done && bus.take;
        item.mmio=bus.write && bus.cfg_ready;
        item.offset=bus.offset;item.wdata=bus.wdata;
        item.req=bus.dma;item.rsp=bus.rsp;
        if(item.start_tx || item.end_tx || item.mmio) ap.write(item);
      end
    endtask
  endclass
  class scoreboard extends uvm_subscriber #(observation);
    io_block ral;
    dma_t owners[longint unsigned];
    int retired,count[16];
    bit [63:0] model[8];
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function automatic longint unsigned key(dma_t q);
      return {3'd0,q.did,q.pv,q.pid,q.tag};
    endfunction
    virtual function void write(observation t);
      longint unsigned id;
      dma_t q;
      int idx;
      if(t.mmio && t.offset==72) ral.cqcsr.host_write(t.wdata);
      if(t.start_tx) begin
        id=key(t.req);if(owners.exists(id)) $fatal(1,"duplicate tag");
        owners[id]=t.req;
      end
      if(t.end_tx) begin
        id=key(t.rsp.owner);
        if(!owners.exists(id)) $fatal(1,"missing identity");
        q=owners[id];owners.delete(id);idx=int'(q.iova[5:3]);
        if(q!=t.rsp.owner || t.rsp.cause!=0 || t.rsp.pa!=q.iova) $fatal(1,"bad response");
        if(q.write) model[idx]=q.data;
        else if(model[idx]!=t.rsp.data) $fatal(1,"bad payload");
        count[2*int'(q.did[2:0])+int'(q.write)]++;retired++;
      end
    endfunction
  endclass
  class joint_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual cpu23_if bus;
    io_block ral;
    function new();super.new("joint");endfunction
    task write_csr(int addr,logic [63:0] value);
      bus.offset=12'(addr);bus.wdata=value;bus.write=1;
      do @(posedge bus.clk);while(!bus.cfg_ready);
      @(negedge bus.clk);bus.write=0;
    endtask
    task check_status();
      bus.offset=72;@(negedge bus.clk);
      if(bus.rdata!=ral.cqcsr.get_mirrored_value()) $fatal(1,"RAL mismatch got=%h expected=%h",bus.rdata,ral.cqcsr.get_mirrored_value());
    endtask
    task body();
      repeat(4) @(negedge bus.clk);bus.rst_n=1;
      write_csr(16,1);write_csr(24,2);write_csr(72,3);check_status();
      bus.ram[0]=63;bus.ram[1]=0;write_csr(36,1);
      while(!bus.irq) @(negedge bus.clk);
      ral.cqcsr.bad_command();check_status();
      bus.ram[0]=3;write_csr(72,'h403);check_status();write_csr(84,1);
      fork
        begin
          for(int n=0;n<256;n++) begin
            bus.dma.did=24'(n%8);bus.dma.pid=20'(n/16);bus.dma.pv=1;
            bus.dma.tag=16'(n);bus.dma.write=!n[3];bus.dma.iova=64'h400+8*(64'(n)%8);
            bus.dma.data=64'h12340000+64'(n);bus.valid=1;
            do @(posedge bus.clk);while(!bus.ready);
            @(negedge bus.clk);bus.valid=0;
            repeat(n%7) @(negedge bus.clk);
            bus.take=1;do @(posedge bus.clk);while(!bus.done);
            @(negedge bus.clk);bus.take=0;
          end
        end
        begin
          for(int i=1;i<=32;i++) begin
            bus.offset=32;@(negedge bus.clk);
            while(bus.rdata!=64'(i)%8) @(negedge bus.clk);
            bus.ram[2*(i%8)]=i[0] ? 1 : 'h3002;bus.ram[2*(i%8)+1]=0;
            write_csr(36,(64'(i)+1)%8);
            repeat(16) @(negedge bus.clk);
          end
          bus.offset=32;@(negedge bus.clk);
          if(bus.rdata!=1) $fatal(1,"CQ index");
        end
      join
    endtask
  endclass
  class virtualization_test extends uvm_test;
    `uvm_component_utils(virtualization_test)
    monitor mon;scoreboard sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon=new("monitor",this);sb=new("scoreboard",this);sb.ral=new();sb.ral.build();
      if(!uvm_config_db#(virtual cpu23_if)::get(this,"","bus",mon.bus)) $fatal(1,"interface");
    endfunction
    function void connect_phase(uvm_phase phase);mon.ap.connect(sb.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      joint_sequence seq=new();
      phase.raise_objection(this);seq.bus=mon.bus;seq.ral=sb.ral;seq.start(null);
      if(sb.retired!=256 || sb.owners.num()!=0) $fatal(1,"ownership");
      for(int i=0;i<16;i++) if(sb.count[i]!=16) $fatal(1,"cross");
      $display("UVM23_PASS dma=256 cross=16 samples=16 commands=33");
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu23_uvm_top;
  import uvm_pkg::*;import cpu23_env::*;
  bit clk;
  always #5 clk=!clk;
  cpu23_if bus(clk);
  logic mem_valid,ack;
  logic [63:0] address,value;
  logic [7:0] mask;
  int cycle;
  assign ack=mem_valid && cycle%3!=1;
  always @(posedge clk) begin
    cycle<=cycle+1;
    if(cycle>50000) $fatal(1,"UVM watchdog");
    if(ack && |mask) bus.ram[address[13:3]]<=value;
  end
  cpu23_iommu dut(.clk,.rst_n(bus.rst_n),.quiesce(1'b0),.cfg_write(bus.write),.offset(bus.offset),
    .wdata(bus.wdata),.rdata(bus.rdata),.cfg_ready(bus.cfg_ready),.irq(bus.irq),
    .valid(bus.valid),.ready(bus.ready),.dma(bus.dma),.done(bus.done),.take(bus.take),.response(bus.rsp),
    .mem_valid,.address,.value,.mask,.ack,.failed(1'b0),.data(bus.ram[address[13:3]]));
  initial begin
    uvm_config_db#(virtual cpu23_if)::set(null,"*","bus",bus);
    run_test("virtualization_test");
  end
endmodule
