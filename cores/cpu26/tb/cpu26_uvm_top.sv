`timescale 1ns/1ps
interface ras_if(input bit clk);
  import cpu26_pkg::*;
  bit rst_n,valid,take,clear;
  logic ready,rv,boot,allowed;
  debug_req_t dbg;
  injection_t plan;
  request_t req;
  response_t rsp;
  bit [7:0] damage;
  logic [63:0] log_word;
  logic [3:0] irq;
endinterface

package cpu26_env;
  import uvm_pkg::*;
  import cpu26_pkg::*;
  `include "uvm_macros.svh"
  class ras_log extends uvm_reg;
    uvm_reg_field contents;
    function new(string name="ras_log");
      super.new(name,64,UVM_NO_COVERAGE);
      contents=new("contents");
      contents.configure(this,64,0,"RO",1,0,1,0,1);
    endfunction
  endclass
  class sample_item extends uvm_sequence_item;
    bit accepted,returned,clear;
    request_t req;
    response_t rsp;
    bit [63:0] log_word;
    bit [3:0] irq;
    function new(string name="sample");super.new(name);endfunction
  endclass
  class monitor extends uvm_monitor;
    virtual ras_if bus;
    uvm_analysis_port #(sample_item) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge bus.clk);
        if(bus.rst_n && (bus.clear || (bus.valid && bus.ready) || (bus.rv && bus.take))) begin
          sample_item s=new();
          s.accepted=bus.valid && bus.ready;s.returned=bus.rv && bus.take;
          s.clear=bus.clear;s.req=bus.req;s.rsp=bus.rsp;
          s.log_word=bus.log_word;s.irq=bus.irq;
          ap.write(s);
        end
      end
    endtask
  endclass
  // Ticket bits encode the independent campaign schedule. The predictor
  // never reads decoder outputs, internal log updates, or the scrub cursor.
  class predictor extends uvm_subscriber #(sample_item);
    ras_log regs[4];
    request_t active;
    bit outstanding;
    int total,counts[64];
    covergroup cases with function sample(bit [1:0] domain,bit [1:0] retry_count,bit stalled,bit error_kind);
      d: coverpoint domain;
      r: coverpoint retry_count;
      s: coverpoint stalled;
      e: coverpoint error_kind;
      all_cells: cross d,r,s,e;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      for(int i=0;i<4;i++) regs[i]=new($sformatf("log%0d",i));
      cases=new();
    endfunction
    function void write(sample_item s);
      bit [1:0] d;
      bit [15:0] t;
      bit [63:0] want;
      status_t code;
      d=s.req.id.domain;
      if(s.clear) begin
        if(s.log_word!=regs[d].get_mirrored_value()) $fatal(1,"RAL_PRE_CLEAR");
        if(!regs[d].predict(0)) $fatal(1,"RAL_CLEAR");
      end
      if(s.accepted) begin
        if(outstanding || s.log_word!=0 || s.irq[d]) $fatal(1,"RAL_RESET");
        outstanding=1;active=s.req;
      end
      if(s.returned) begin
        t=active.id.ticket;
        code=t[0] ? POISON : CORRECTED;
        if(!outstanding || s.rsp.id!=active.id || s.rsp.status!=code ||
           s.rsp.retries!=t[3:2] || s.rsp.data!=0) $fatal(1,"RAS_ID_OR_DATA");
        want=0;want[61:60]=d;want[59:44]=t;want[43:36]=active.id.device;
        want[17:16]=active.addr;want[15:8]=1;want[7:5]=code;
        want[3]=t[0];want[0]=1;
        if(!regs[d].predict(want)) $fatal(1,"RAL_PREDICT");
        if(!s.irq[d] || s.log_word!=regs[d].get_mirrored_value()) $fatal(1,"RAL_VALUE");
        cases.sample(d,t[3:2],t[1],t[0]);counts[t[5:0]]++;total++;outstanding=0;
      end
    endfunction
  endclass
  class fault_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual ras_if bus;
    function new(string name="faults");super.new(name);endfunction
    task body();
      bus.rst_n=0;bus.dbg='0;bus.plan='0;
      repeat(4) @(negedge bus.clk);
      bus.rst_n=1;bus.dbg.auth=1;bus.dbg.verified=1;bus.dbg.test_enable=1;
      @(negedge bus.clk);
      for(int i=0;i<64;i++) begin
        request_t r;
        r='0;r.id='{i[5:4],7'(i),8'd26,8'(i+1),16'(i)};
        r.addr=i[2:1];r.op=DMA_READ;bus.req=r;
        // Reset the tested word with a privileged repair between cases.
        bus.dbg.op=HALT;bus.dbg.start=1;
        @(negedge bus.clk);
        bus.dbg.principal=r.id.domain;bus.dbg.target=r.id.domain;
        bus.dbg.addr=r.addr;bus.dbg.op=MEM_WRITE;
        @(negedge bus.clk);
        bus.dbg.principal=0;bus.dbg.target=0;bus.dbg.op=RESUME;
        @(negedge bus.clk);
        bus.clear=1;bus.dbg.op=INJECT;
        bus.plan.index={r.id.domain,r.addr};bus.plan.mask=i[0] ? 3 : 1;bus.plan.arm=1;
        @(negedge bus.clk);
        bus.clear=0;bus.plan.arm=0;bus.dbg.start=0;
        @(negedge bus.clk);
        bus.valid=1;
        do @(posedge bus.clk); while(!bus.ready);
        @(negedge bus.clk);bus.valid=0;bus.damage=1;
        repeat(int'(i[3:2])) @(negedge bus.clk);
        bus.damage=0;
        while(!bus.rv) @(negedge bus.clk);
        if(i[1]) repeat(5) @(negedge bus.clk);
        bus.take=1;@(negedge bus.clk);bus.take=0;
      end
    endtask
  endclass
  class ras_test extends uvm_test;
    `uvm_component_utils(ras_test)
    monitor mon;
    predictor sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual ras_if)::get(this,"","bus",mon.bus)) $fatal(1,"VIF");
    endfunction
    function void connect_phase(uvm_phase phase);mon.ap.connect(sb.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      fault_sequence seq=new();
      phase.raise_objection(this);seq.bus=mon.bus;seq.start(null);
      if(sb.total!=64 || sb.outstanding) $fatal(1,"UVM_TOTAL");
      for(int i=0;i<64;i++) if(sb.counts[i]!=1) $fatal(1,"UVM_CROSS");
      $display("CPU26_UVM_PASS transactions=%0d cross=64",sb.total);
      phase.drop_objection(this);
    endtask
  endclass
endpackage
module cpu26_uvm_top;
  import uvm_pkg::*;
  import cpu26_env::*;
  bit clk;
  always #5 clk=~clk;
  ras_if bus(clk);
  cpu26_ras_ctrl dut(.clk,.rst_n(bus.rst_n),.warm_i(0),.debug_i(bus.dbg),.injection_i(bus.plan),
    .boot_o(bus.boot),.allowed_o(bus.allowed),.valid_i(bus.valid),.ready_o(bus.ready),.req_i(bus.req),
    .principal_i(bus.req.id.domain),.assigned_device_i(bus.req.id.device),
    .link_xor_i(bus.damage),.retry_limit_i(3),.valid_o(bus.rv),.ready_i(bus.take),
    .rsp_o(bus.rsp),.reader_i(bus.req.id.domain),.clear_i(bus.clear),
    .log_o(bus.log_word),.irq_o(bus.irq),.period_i(0));
  initial begin
    uvm_config_db#(virtual ras_if)::set(null,"*","bus",bus);
    run_test("ras_test");
  end
  initial #100000 $fatal(1,"UVM_TIMEOUT");
endmodule
