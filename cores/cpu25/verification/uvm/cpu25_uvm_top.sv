`timescale 1ns/1ps
interface numa_if(input bit clk);
  bit rst_n;
  logic [7:0] v,a,rv,ra;
  logic [3:0] progress,returns;
  cpu17_pkg::request_t req[8];
  cpu17_pkg::response_t rsp[8];
endinterface

package cpu25_env;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  `include "uvm_macros.svh"
  class cluster_sequence extends uvm_sequence #(uvm_sequence_item);
    virtual numa_if bus;
    function new(string name="cluster_sequence");super.new(name);endfunction
    task body();
      bus.v=0;bus.ra=0;bus.progress='1;bus.returns='1;
      repeat(4) @(negedge bus.clk);
      bus.rst_n=1;
      for(int round=0;round<128;round++) begin
        bit [7:0] need,accepted,retired;
        int age;
        need='1;age=0;
        for(int t=0;t<8;t++) begin
          cpu17_pkg::request_t q;
          q='0;
          q.owner='{round[2],32'd22,64'(round),16'(round%8)};
          q.payload.addr=64'h80000000+(64'(round%4)<<22)+64'(16*(round/16));
          q.payload.kind=round[3] ? MEM_AMO : MEM_READ;
          q.payload.wstrb=round[3] ? 8'hff : 0;
          q.payload.wdata=1;q.payload.size=3;q.payload.id=q.owner.local_id;
          bus.req[t]=q;
        end
        bus.v='1;
        while(need!=0) begin
          bus.ra=~(8'd1<<(age%8));
          bus.progress=~(4'd1<<(age%4));
          bus.returns=~(4'd1<<((age+1)%4));
          @(posedge bus.clk);
          accepted=bus.v & bus.a;retired=bus.rv & bus.ra;
          @(negedge bus.clk);
          bus.v &= ~accepted;need &= ~retired;
          age++;
          if(age>2000) $fatal(1,"UVM_WATCHDOG");
        end
      end
    endtask
  endclass

  class sample_item extends uvm_sequence_item;
    int t;
    bit send;
    cpu17_pkg::request_t q;
    cpu17_pkg::response_t r;
    function new(string name="item");super.new(name);endfunction
  endclass
  class monitor extends uvm_monitor;
    virtual numa_if bus;
    uvm_analysis_port #(sample_item) ap;
    function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge bus.clk);
        if(bus.rst_n) for(int t=0;t<8;t++) begin
          if((bus.v[t] && bus.a[t]) || (bus.rv[t] && bus.ra[t])) begin
            sample_item s=new();
            s.t=t;s.send=bus.v[t] && bus.a[t];s.q=bus.req[t];s.r=bus.rsp[t];ap.write(s);
          end
        end
      end
    endtask
  endclass
  class scoreboard extends uvm_subscriber #(sample_item);
    cpu17_pkg::request_t outstanding[8];
    bit [7:0] live;
    int counts[64],total;
    bit [15:0] old_seen[32];
    covergroup matrix with function sample(int src,int home,bit hart,bit atomic_op);
      s: coverpoint src {bins nodes[]={[0:3]};}
      h: coverpoint home {bins nodes[]={[0:3]};}
      t: coverpoint hart {bins threads[]={[0:1]};}
      a: coverpoint atomic_op {bins operations[]={[0:1]};}
      all_pairs: cross s,h,t,a;
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);matrix=new();endfunction
    function void write(sample_item s);
      int t,home,idx,n;
      bit amo;
      cpu17_pkg::request_t q;
      t=s.t;
      if(s.send) begin
        if(live[t]) $fatal(1,"UVM_DOUBLE_ISSUE");
        live[t]=1;outstanding[t]=s.q;return;
      end
      q=outstanding[t];home=int'(q.payload.addr[23:22]);amo=q.payload.kind==MEM_AMO;
      n=8*home+int'(q.payload.addr[6:4]);
      if(!live[t] || q.owner!=s.r.owner || q.owner.local_id!=s.r.payload.id ||
         s.r.payload.error || s.r.payload.sc_success) $fatal(1,"UVM_ID");
      live[t]=0;
      if(amo) begin
        if(s.r.payload.rdata>=16 || old_seen[n][s.r.payload.rdata[3:0]]) $fatal(1,"UVM_ATOMIC");
        old_seen[n][s.r.payload.rdata[3:0]]=1;
      end else if(s.r.payload.rdata!=0) $fatal(1,"UVM_COLD");
      idx=(t/2)*16+home*4+2*int'(q.owner.hart)+int'(amo);
      counts[idx]++;total++;
      matrix.sample(t/2,home,q.owner.hart,amo);
    endfunction
  endclass
  class numa_test extends uvm_test;
    `uvm_component_utils(numa_test)
    monitor mon;
    scoreboard sb;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual numa_if)::get(this,"","bus",mon.bus)) $fatal(1,"UVM_INTERFACE");
    endfunction
    function void connect_phase(uvm_phase phase);mon.ap.connect(sb.analysis_export);endfunction
    task run_phase(uvm_phase phase);
      cluster_sequence seq=new();
      phase.raise_objection(this);seq.bus=mon.bus;seq.start(null);
      if(sb.live!=0 || sb.total!=1024) $fatal(1,"UVM_TOTAL");
      for(int i=0;i<32;i++) if(sb.old_seen[i]!='1) $fatal(1,"UVM_SERIALIZATION");
      for(int i=0;i<64;i++) if(sb.counts[i]!=16) $fatal(1,"UVM_CROSS");
      $display("UVM25_PASS transactions=%0d cross=64 samples=16",sb.total);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu25_uvm_top;
  import uvm_pkg::*;
  import cpu25_env::*;
  bit clk;
  always #5 clk=~clk;
  numa_if bus(clk);
  wire rst_n=bus.rst_n;
  int cycle;
  logic fault;
  cpu25_pkg::control_t ctl[6];
  cpu25_pkg::health_t health[6];
  cpu25_pkg::tiers_t tiers;
  bit io_clk;
  always #7 io_clk=~io_clk;
  `include "tb/dram.svh"
  cpu25_numa #(.T(8)) dut(.clk,.rst_n,.io_clk,.ctl_i(ctl),.health_o(health),.tiers_o(tiers),.valid_i(bus.v),.ready_o(bus.a),.request_i(bus.req),
    .valid_o(bus.rv),.ready_i(bus.ra),.response_o(bus.rsp),.clear_i('0),.progress_i(bus.progress),
    .return_i(bus.returns),.manage_i(0),.restart_i(0),.remove_i(0),.readonly_i(0),.page_i(0),
    .dest_i(0),.ack_i(0),.ack_gen_i(0),.cmd_o(cmd),.rd_i(rd),.fault_o(fault));
  always @(negedge clk) if(rst_n) begin
    cycle++;
    if(fault || cycle>250000) $fatal(1,"UVM_FABRIC");
  end
  initial begin
    uvm_config_db#(virtual numa_if)::set(null,"*","bus",bus);
    run_test("numa_test");
  end
endmodule
