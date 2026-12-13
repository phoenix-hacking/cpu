`timescale 1ns/1ps
interface cpu21_smp_bank_if(input bit clk);
  logic rst_n,available,accept,commit,adaptive,idle;
  cpu21_smp_net_pkg::msg_t incoming,job;
  logic can_take,done;
  cpu21_mesh_pkg::line_t old,merged;
  cpu21_mesh_pkg::pmu_t pmu;
endinterface

package cpu21_smp_full_env;
  import uvm_pkg::*;
  import cpu21_smp_net_pkg::*;
  import cpu21_mesh_pkg::*;
  `include "uvm_macros.svh"

  class exercise extends uvm_sequence #(uvm_sequence_item);
    virtual cpu21_smp_bank_if vif;
    function new(string name="exercise");
      super.new(name);
    endfunction
    task tick(bit available,accept,commit);
      vif.available=available;vif.accept=accept;vif.commit=commit;
      @(negedge vif.clk);
    endtask
    task operation(int page,tag,kind,owner,stall);
      while(!vif.can_take) tick(1,0,0);
      vif.incoming='0;
      vif.incoming.hdr.kind=4'(kind);
      vif.incoming.hdr.src=4'(page>>1);
      vif.incoming.hdr.hart=1'(owner);
      vif.incoming.data[0][35:24]=12'(page);
      vif.incoming.data[0][11:8]=4'(tag);
      vif.incoming.data[0][20]=kind==int'(WRITE);
      tick(1,1,0);
      vif.job=vif.incoming;
      // An invalid offer may change every cycle, including to the
      // address of the prediction which was just admitted.
      while(!vif.done) tick(0,0,0);
      for(int j=0;j<stall;j++) begin
        vif.incoming.data[0][11:8]=4'(tag+1+j);
        vif.incoming.data[0][35:24]=12'(page+j);
        tick(0,0,0);
      end
      tick(0,0,1);
    endtask
    task body();
      vif.rst_n=0;vif.incoming='0;vif.job='0;
      vif.adaptive=!$test$plusargs("BASELINE");
      repeat(3) tick(0,0,0);
      vif.rst_n=1;
      for(int i=0;i<1280;i++) begin
        int mode,page,tag,owner,stall;
        mode=i%5;page=1+2*i;tag=((i/5)%2)*7;owner=(i/10)%2;
        stall=(i/20)%2==0 ? 1 : 8;
        operation(page,15,int'(WALK),owner,0);
        operation(page,tag,int'(READ),owner,stall);
        if(mode==0) tick(1,0,0);
        if(mode==4) page++;
        operation(page,tag+1,mode==3 ? int'(WRITE) : mode==2 ? int'(WALK) : int'(READ),owner,0);
        operation(page,tag+1,int'(WALK),owner,0);
        do tick(1,0,0); while(!vif.idle);
      end
    endtask
  endclass

  class event_item extends uvm_sequence_item;
    bit accept,commit,free,adaptive;
    msg_t request;
    bit done;
    line_t old,merged;
    pmu_t pmu;
    function new(string name="event_item");
      super.new(name);
    endfunction
  endclass

  class observer extends uvm_monitor;
    uvm_analysis_port #(event_item) ap;
    virtual cpu21_smp_bank_if vif;
    function new(string name,uvm_component parent);
      super.new(name,parent);
      ap=new("ap",this);
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n) begin
          event_item item=new();
          item.accept=vif.accept;item.commit=vif.commit;item.free=vif.available;
          item.request=vif.incoming;item.done=vif.done;item.old=vif.old;item.merged=vif.merged;
          item.pmu=vif.pmu;item.adaptive=vif.adaptive;
          ap.write(item);
        end
      end
    endtask
  endclass

  class reference extends uvm_subscriber #(event_item);
    bit [127:0] written[bit [15:0]];
    bit [15:0] current,base;
    bit busy,owner,write_op;
    int accepted,completed,held,gap,mode,counts[40];
    line_t expected;
    pmu_t initial_pmu;
    covergroup cases with function sample(int outcome,bit high_tag,bit group_id,bit slow);
      m: coverpoint outcome {bins outcomes[]={[0:4]};}
      t: coverpoint high_tag {bins tags[]={[0:1]};}
      d: coverpoint group_id {bins owners[]={[0:1]};}
      s: coverpoint slow {bins delays[]={[0:1]};}
      combinations: cross m,t,d,s;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);
      cases=new();
    endfunction
    function void write(event_item item);
      bit [15:0] key;
      bit enabled;

      key={item.request.data[0][35:24],item.request.data[0][11:8]};
      enabled=item.adaptive;
      if(item.accept) begin
        expected=written.exists(key) ? written[key] : {8{key}};
        if(busy || !item.free)
          $fatal(1,"G21_UVM_LINE key=%0h",key);
        current=key;busy=1;write_op=item.request.hdr.kind==WRITE;
        case(accepted%4)
          0: begin
            initial_pmu=item.pmu;held=0;gap=0;
            if(item.request.hdr.kind!=WALK) $fatal(1,"G21_UVM_PRIMER");
          end
          1: begin
            base=key;owner=item.request.hdr.hart;
            if(item.request.hdr.kind!=READ || !(key[3:0] inside {0,7})) $fatal(1,"G21_UVM_SOURCE");
          end
          2: begin
            if(key[3:0]!=base[3:0]+1 || owner!=item.request.hdr.hart || !(held inside {1,8}))
              $fatal(1,"G21_UVM_TARGET");
            mode=key[15:4]!=base[15:4] ? 4 : write_op ? 3 : item.request.hdr.kind==WALK ? 2 : gap==0 ? 1 : 0;
            base=key;
          end
          3: begin
            if(key!=base || item.request.hdr.kind!=WALK || item.pmu.accesses-initial_pmu.accesses!=3 ||
               item.pmu.hits-initial_pmu.hits!=32'(enabled && mode==0) ||
               item.pmu.useful-initial_pmu.useful!=32'(enabled && mode==0) ||
               item.pmu.late-initial_pmu.late!=32'(enabled && mode==1) ||
               item.pmu.canceled-initial_pmu.canceled!=32'(enabled && mode>=2))
              $fatal(1,"G21_UVM_ATTRIBUTION mode=%0d",mode);
            counts[mode*8+4*int'(key[3])+2*int'(owner)+int'(held==8)]++;
            cases.sample(mode,key[3],owner,held==8);
          end
        endcase
        accepted++;
      end else if(item.commit) begin
        if(!busy || !item.done) $fatal(1,"G21_UVM_DUPLICATE");
        if(item.old!==expected) $fatal(1,"G21_UVM_DATA key=%h got=%h want=%h",current,item.old,expected);
        if(write_op) begin
          if(item.merged!={8{~current}}) $fatal(1,"G21_UVM_WRITE");
          written[current]=item.merged;
        end
        completed++;busy=0;
      end else if(accepted%4==2) begin
        if(busy && item.done) held++; else if(!busy && item.free) gap++;
      end
    endfunction
  endclass

  class bank_test extends uvm_test;
    `uvm_component_utils(bank_test)
    observer mon;
    reference sb;
    function new(string name,uvm_component parent);
      super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      mon=new("mon",this);sb=new("sb",this);
      if(!uvm_config_db#(virtual cpu21_smp_bank_if)::get(this,"","vif",mon.vif))
        `uvm_fatal("CONFIG","Missing bank port")
    endfunction
    function void connect_phase(uvm_phase phase);
      mon.ap.connect(sb.analysis_export);
    endfunction
    task run_phase(uvm_phase phase);
      exercise seq=new();
      pmu_t p;
      phase.raise_objection(this);
      seq.vif=mon.vif;seq.start(null);
      p=mon.vif.pmu;
      foreach(sb.counts[i]) if(sb.counts[i]!=32) $fatal(1,"G21_UVM_CROSS");
      if(!mon.vif.idle || sb.busy || sb.completed!=5120 || sb.accepted!=5120 ||
         p.accesses!=5120 || p.issued!=p.installed+p.canceled+p.late || sb.written.num()!=256)
        $fatal(1,"G21_UVM_TOTALS");
      $display("G21_UVM adaptive=%0d accesses=%0d hits=%0d useful=%0d late=%0d canceled=%0d writes=%0d evictions=%0d",
               mon.vif.adaptive,p.accesses,p.hits,p.useful,p.late,p.canceled,sb.written.num(),p.writebacks);
      phase.drop_objection(this);
    endtask
  endclass
endpackage

module cpu21_smp_full_uvm;
  import uvm_pkg::*;
  import cpu21_smp_full_env::*;
  bit clk;
  always #5 clk=~clk;
  cpu21_smp_bank_if port(clk);
  // No sideband backing store. Both demand and speculative misses
  // traverse the real queue, scheduler, and command interface.
  logic valid,ready,done,bad,pin_fault;
  logic [63:0] samples[2];
  cpu21_pkg::cmd_t cmd[2];
  cpu21_pkg::req_t req;
  cpu21_pkg::rsp_t rsp;
  cpu21_pkg::cfg_t config_pins;
  bit [127:0] storage[bit [15:0]];
  wire [15:0] addr={port.job.data[0][35:24],port.job.data[0][11:8]};
  assign port.merged=port.job.data[0][20] ? {8{~addr}} : port.old;
  assign config_pins='{two_channels:1,hashed:1,closed_page:0,bounded:1,half_queue:0,trcd:4,interval:128,banks:8};
  cpu21_smp_full_bank dut(.clk_i(clk),.rst_ni(port.rst_n),.rotate_i(1'b0),.adaptive_i(port.adaptive),
    .home_i(4'd0),.free_i(port.available),.accept_i(port.accept),.commit_i(port.commit),
    .incoming_i(port.incoming),.job_i(port.job),.merged_i(port.merged),
    .available_o(port.can_take),.done_o(port.done),.fault_o(bad),
    .mem_valid_o(valid),.mem_ready_i(valid && ready),.mem_req_o(req),.mem_reply_i(done),.mem_rsp_i(rsp),
    .old_o(port.old),.idle_o(port.idle),.pmu_o(port.pmu));
  cpu21_core controller(.clk,.rst_n(port.rst_n),.cfg_i(config_pins),.cfg_error_o(pin_fault),
    .restart_i(1'b0),.restart_ready_o(),.restarted_o(),.epoch_o(),.req_valid_i(valid),.req_ready_o(ready),
    .req_i(req),.rsp_valid_o(done),.rsp_ready_i(1'b1),.rsp_o(rsp),.cmd_o(cmd),.rd_data_i(samples),.status_o());
  int ticks,evictions;
  always @(posedge clk) if(port.rst_n) begin
    ticks++;
    if(bad || pin_fault || ticks>500000) $fatal(1,"G21_UVM_TIMEOUT");
    if(port.commit && port.pmu.writebacks!=evictions) $fatal(1,"G21_UVM_DEBT");
    for(int i=0;i<2;i++) if(cmd[i].op inside {cpu21_pkg::READ,cpu21_pkg::WRITE}) begin
      int phys;
      bit [15:0] key;
      phys=cpu21_history::physical(i,cmd[i],config_pins);
      key=phys[23:8];
      if(phys[7:4]!=0 || cmd[i].key!=req.key || key!=req.addr[23:8]) $fatal(1,"G21_UVM_ADDRESS");
      if(cmd[i].op==cpu21_pkg::WRITE) begin
        if(cmd[i].data!=={4{~key}} || cmd[i].mask!='1) $fatal(1,"G21_UVM_DIRTY");
        storage[key][64*phys[3]+:64]=cmd[i].data;
        if(phys[3]) evictions++;
      end else samples[i]<=storage.exists(key) ? storage[key][64*phys[3]+:64] : {4{key}};
    end
  end
  initial begin
    uvm_config_db#(virtual cpu21_smp_bank_if)::set(null,"*","vif",port);
    run_test("bank_test");
  end
endmodule
