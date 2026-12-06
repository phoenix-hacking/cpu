`timescale 1ns/1ps
`include "uvm_macros.svh"
package cpu06_uvm_pkg;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  typedef class cpu06_env;

  class cpu06_item extends uvm_sequence_item;
    `uvm_object_utils(cpu06_item)
    mem_req_t request;mem_rsp_t response;
    rand bit [63:0] operand;
    rand int unsigned gap,hold_cycles;
    bit aborted;
    constraint bounded_delays {gap inside {[0:3]};hold_cycles inside {[0:5]};}
    function new(string name="cpu06_item");super.new(name);endfunction
  endclass
  class cpu06_delay extends uvm_object;
    `uvm_object_utils(cpu06_delay)
    rand int unsigned latency,bias;
    constraint bounded {latency inside {[0:31]};bias inside {[0:31]};}
    function new(string name="cpu06_delay");super.new(name);endfunction
  endclass
  class cpu06_driver extends uvm_driver#(cpu06_item);
    `uvm_component_utils(cpu06_driver)
    virtual cpu06_uvm_if vif;int hart;bit [15:0] next_id=16'hfffe;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu06_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU06_CONFIG","missing interface")
      if(!uvm_config_db#(int)::get(this,"","hart",hart))`uvm_fatal("CPU06_CONFIG","missing master index")
    endfunction
    task drive_one(cpu06_item item);
      int watchdog;bit accepted;
      item.aborted=0;item.request.id=next_id++;item.response='0;
      repeat(item.gap)@(negedge vif.clk);
      if(!vif.rst_n)begin item.aborted=1;return;end
      if(vif.core_mode)`uvm_fatal("CPU06_DRIVER_MODE","protocol sequence active while cores own the ports")
      @(negedge vif.clk);
      if(hart==2)begin vif.dma_request=item.request;vif.dma_req_valid=1;end
      else begin vif.manual_request[hart]=item.request;vif.manual_req_valid[hart]=1;end
      watchdog=0;accepted=0;
      while(!accepted&&vif.rst_n)begin
        @(posedge vif.clk);watchdog++;
        accepted=hart==2?vif.dma_req_ready:vif.request_ready[hart];
        if(watchdog>100000)`uvm_fatal("CPU06_TIMEOUT","request was never accepted")
      end
      @(negedge vif.clk);
      if(hart==2)vif.dma_req_valid=0;else vif.manual_req_valid[hart]=0;
      if(!vif.rst_n)begin item.aborted=1;return;end
      while(!(hart==2?vif.dma_rsp_valid:vif.response_valid[hart])&&vif.rst_n)begin
        @(posedge vif.clk);watchdog++;
        if(watchdog>100000)`uvm_fatal("CPU06_TIMEOUT","accepted request never completed")
      end
      repeat(item.hold_cycles)@(posedge vif.clk);
      @(negedge vif.clk);
      if(!vif.rst_n)begin item.aborted=1;return;end
      if(hart==2)vif.dma_rsp_ready=1;else vif.manual_rsp_ready[hart]=1;
      @(posedge vif.clk);item.response=hart==2?vif.dma_response:vif.response[hart];
      @(negedge vif.clk);
      if(hart==2)vif.dma_rsp_ready=0;else vif.manual_rsp_ready[hart]=0;
    endtask
    task run_phase(uvm_phase phase);
      forever begin
        cpu06_item item;seq_item_port.get_next_item(item);drive_one(item);seq_item_port.item_done();
      end
    endtask
  endclass

  class cpu06_memory_driver extends uvm_component;
    `uvm_component_utils(cpu06_memory_driver)
    virtual cpu06_uvm_if vif;cpu06_delay randomness;
    int unsigned external_requests,cycles;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu06_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU06_CONFIG","missing interface")
      randomness=cpu06_delay::type_id::create("randomness");
    endfunction
    task run_phase(uvm_phase phase);
      bit pending,request_accepted,response_accepted;
      int unsigned remaining,bound;
      mem_req_t captured;
      bit [63:0] read_value;
      pending=0;external_requests=0;cycles=0;remaining=0;captured='0;read_value=0;
      forever begin
        @(posedge vif.clk);
        request_accepted=vif.mem_req_valid&&vif.mem_req_ready;
        response_accepted=vif.mem_rsp_valid&&vif.mem_rsp_ready;
        if(request_accepted)begin captured=vif.mem_request;read_value=vif.physical.read(captured.addr&~64'd7);end
        @(negedge vif.clk);
        if(!vif.rst_n)begin
          pending=0;remaining=0;cycles=0;vif.mem_req_ready=0;
          vif.mem_rsp_valid=0;vif.mem_response='0;vif.time_value=0;vif.snoop_pause=0;
        end else begin
          cycles++;vif.time_value=64'(cycles);
          if(response_accepted)vif.mem_rsp_valid=0;
          if(request_accepted)begin
            if(pending)`uvm_fatal("CPU06_MEMORY_OWNER","duplicate external transaction")
            bound=vif.max_delay;
            if(!randomness.randomize() with {latency<=local::bound;})`uvm_fatal("CPU06_RANDOMIZE","memory delay constraint failed")
            remaining=randomness.latency;pending=1;external_requests++;
          end else if(pending&&!vif.mem_rsp_valid)begin
            if(remaining!=0)remaining--;
            else begin
              vif.mem_response='0;vif.mem_response.id=captured.id;vif.mem_response.rdata=read_value;
              if(captured.kind==MEM_WRITE)vif.physical.masked_write(captured.addr,captured.wdata,captured.wstrb);
              vif.mem_rsp_valid=1;pending=0;
            end
          end
          vif.mem_req_ready=!pending&&!vif.mem_rsp_valid&&
            (vif.max_delay==0||(cycles+randomness.bias)%7!=2);
          vif.snoop_pause=0;
          if(vif.max_delay!=0)begin
            vif.snoop_pause[0]=(cycles+randomness.bias)%13<3;
            vif.snoop_pause[1]=(cycles+randomness.bias)%17<4;
          end
        end
      end
    endtask
  endclass

  class cpu06_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu06_observation)
    bit reset_n,core_mode;
    bit [63:0] time_value;
    bit [1:0][11:0] irqs;
    bit [1:0] clear;
    bit accepted[3],completed[3];
    mem_req_t requests[3];mem_rsp_t responses[3];
    coherence_event_t event_record;
    retire_t retirements[2];
    cache_entry_t entries[2][16];
    function new(string name="cpu06_observation");super.new(name);endfunction
  endclass
  class cpu06_monitor extends uvm_component;
    `uvm_component_utils(cpu06_monitor)
    virtual cpu06_uvm_if vif;uvm_analysis_port#(cpu06_observation) observed;
    function new(string name,uvm_component parent);super.new(name,parent);observed=new("observed",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu06_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU06_CONFIG","missing interface")
    endfunction
    virtual function void publish(cpu06_observation t);observed.write(t);endfunction
    task run_phase(uvm_phase phase);
      forever begin
        cpu06_observation t;
        @(posedge vif.clk);t=cpu06_observation::type_id::create("sample");
        t.reset_n=vif.rst_n;t.core_mode=vif.core_mode;t.time_value=vif.time_value;t.clear=vif.reservation_clear;
        for(int h=0;h<2;h++)begin
          t.irqs[h]=vif.irq[h];t.irqs[h][3]|=vif.msip[h];
          t.accepted[h]=vif.request_valid[h]&&vif.request_ready[h];
          t.completed[h]=vif.response_valid[h]&&vif.response_ready[h];
          t.requests[h]=vif.request[h];t.responses[h]=vif.response[h];
        end
        t.accepted[2]=vif.dma_req_valid&&vif.dma_req_ready;t.completed[2]=vif.dma_rsp_valid&&vif.dma_rsp_ready;
        t.requests[2]=vif.dma_request;t.responses[2]=vif.dma_response;
        #1;t.event_record=vif.coherence;
        for(int h=0;h<2;h++)begin
          t.retirements[h]=vif.retirement[h];for(int n=0;n<16;n++)t.entries[h][n]=vif.entries[h][n];
        end
        publish(t);
      end
    endtask
  endclass

  // Resend one actually completed response at the passive observer boundary.
  // No second request or serialization event is fabricated to legitimize it.
  class cpu06_duplicate_response_monitor extends cpu06_monitor;
    `uvm_component_utils(cpu06_duplicate_response_monitor)
    bit duplicated;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void publish(cpu06_observation t);
      observed.write(t);
      if(t.reset_n&&!duplicated)for(int h=0;h<3;h++)begin
        if(t.completed[h]&&!t.accepted[h]&&!duplicated)begin
          cpu06_observation repeated;
          repeated=cpu06_observation::type_id::create("duplicate_completion");
          repeated.reset_n=1;repeated.core_mode=t.core_mode;
          repeated.time_value=t.time_value;repeated.irqs=t.irqs;
          repeated.completed[h]=1;repeated.responses[h]=t.responses[h];
          duplicated=1;observed.write(repeated);
        end
      end
    endfunction
  endclass

  class cpu06_scoreboard extends uvm_component;
    `uvm_component_utils(cpu06_scoreboard)
    uvm_analysis_imp#(cpu06_observation,cpu06_scoreboard) observed;
    rv64_memory architecture,coherent_bytes;
    rv64_model models[2];coherent_model ledger;
    bit active,core_mode,pending[3],serialized[3],ticket_valid[2],last_retirement_valid;
    mem_req_t accepted[3];
    mem_rsp_t serialized_response[3];
    bit [63:0] ticket_address[2],ticket_value[2],ticket_serial[2],last_retirement;
    bit ticket_sc[2];
    int unsigned completed_cases,epochs,programs,events,transactions,checks,reset_aborts;
    int unsigned epoch_events,epoch_irqs,epoch_ecalls,epoch_sfences,epoch_ifences,epoch_ptw;
    bit [3:0] epoch_modes[2];
    bit mutation_used;
    covergroup traffic with function sample(int master,mem_kind_t operation,int width,
        bit local_hit,peer_hit,dirty,invalidation,error,success,int amo);
      option.per_instance=1;
      initiator:coverpoint master {bins h0={0};bins h1={1};bins dma={2};}
      kind:coverpoint operation {bins read={MEM_READ};bins write={MEM_WRITE};bins lr={MEM_LR};bins sc={MEM_SC};bins atomic={MEM_AMO};}
      size:coverpoint width {bins byte_access={0};bins half={1};bins word_access={2};bins doubleword={3};}
      local_cache:coverpoint local_hit {bins miss={0};bins hit={1};}
      peer_cache:coverpoint peer_hit {bins miss={0};bins hit={1};}
      dirty_owner:coverpoint dirty {bins absent={0};bins intervention={1};}
      invalidations:coverpoint invalidation {bins absent={0};bins invalidated={1};}
      errors:coverpoint error {bins success={0};bins rejected={1};}
      sc_result:coverpoint success iff(operation==MEM_SC) {bins failed={0};bins succeeded={1};}
      atomic_operation:coverpoint amo iff(operation==MEM_AMO&&!error) {
        bins add={0};bins swap={1};bins xor_op={4};bins or_op={8};bins and_op={12};
        bins min_signed={16};bins max_signed={20};bins min_unsigned={24};bins max_unsigned={28};}
      atomic_width:cross atomic_operation,size {
        ignore_bins unsupported_width=binsof(size) intersect {0,1};
      }
    endgroup
    covergroup architecture_cg with function sample(int mode,bit trap,bit interrupt_taken,int cause);
      option.per_instance=1;
      privilege:coverpoint mode {bins user_mode={0};bins supervisor={1};bins machine={3};}
      exceptions:coverpoint cause iff(trap&&!interrupt_taken) {bins user_ecall={8};}
      interrupt_entry:coverpoint interrupt_taken {bins ordinary={0};bins interrupt_seen={1};}
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);observed=new("observed",this);traffic=new();architecture_cg=new();
      completed_cases=0;epochs=0;programs=0;events=0;transactions=0;checks=0;reset_aborts=0;
    endfunction
    task prepare(input bit use_cores,input int iterations);
      active=1;core_mode=use_cores;epochs++;
      architecture=new();coherent_bytes=new();
      if(use_cores)begin load_image(architecture,iterations);load_image(coherent_bytes,iterations);end
      ledger=new(coherent_bytes);
      foreach(pending[h])begin pending[h]=0;serialized[h]=0;serialized_response[h]='0;end
      for(int h=0;h<2;h++)begin
        ticket_valid[h]=0;epoch_modes[h]=0;models[h]=new(architecture);models[h].reset(BASE,64'(h));
      end
      last_retirement_valid=0;epoch_events=0;epoch_irqs=0;epoch_ecalls=0;
      epoch_sfences=0;epoch_ifences=0;epoch_ptw=0;
    endtask
    virtual function void corrupt(ref coherence_event_t e,ref cache_entry_t entries[2][16]);endfunction
    function void must(input bit condition,input string id,message);
      checks++;if(!condition)`uvm_fatal(id,message)
    endfunction
    function bit expected_error(input coherence_event_t e);
      mem_req_t r;r=e.request;
      if(r.size>3||(r.addr&((64'd1<<r.size)-1))!=0)return 1;
      if(e.master==2&&(r.addr<DMA_BASE||r.addr>=DMA_LIMIT||!(r.kind inside {MEM_READ,MEM_WRITE})))return 1;
      if((r.kind inside {MEM_LR,MEM_SC,MEM_AMO})&&(r.size<2||r.addr[63:31]!=33'd1))return 1;
      return 0;
    endfunction
    function void write(cpu06_observation t);
      coherence_event_t e;
      if(!active||!t.reset_n)return;
      for(int h=0;h<2;h++)begin
        if(t.core_mode)models[h].tick(t.time_value,t.irqs[h]);
        if(t.clear[h])ledger.reserved[h]=0;
      end
      for(int h=0;h<3;h++)begin
        if(t.completed[h])begin
          if(!(pending[h]&&t.responses[h].id==accepted[h].id))begin
            must(0,"CPU06_PROTOCOL","response has no matching accepted owner");return;
          end
          checks++;
          must(serialized[h]&&t.responses[h]==serialized_response[h],"CPU06_PROTOCOL","delivered response differs from its checked serialization result");
          pending[h]=0;serialized[h]=0;
        end
        if(t.accepted[h])begin
          must(!pending[h],"CPU06_PROTOCOL","master issued while its earlier request was outstanding");
          pending[h]=1;serialized[h]=0;accepted[h]=t.requests[h];
        end
      end
      e=t.event_record;corrupt(e,t.entries);
      if(e.valid)begin
        string problem;bit [63:0] old_value;bit success;int h;
        h=int'(e.master);old_value=coherent_bytes.read(e.request.addr&~64'd7);success=0;
        if(h<2)success=ledger.reserved[h]&&ledger.address[h]==e.request.addr&&ledger.size[h]==e.request.size;
        must(h<3&&pending[h]&&accepted[h]==e.request,"CPU06_PROTOCOL","serialization event identity mismatch");
        problem=ledger.observe(e,expected_error(e));
        if(problem!="")begin
          if(problem.len()>=17&&problem.substr(0,16)=="CPU06_DIRTY_VALUE")`uvm_fatal("CPU06_DIRTY_VALUE",problem)
          else `uvm_fatal("CPU06_PROTOCOL",problem)
          return;
        end
        must(!serialized[h],"CPU06_PROTOCOL","accepted operation serialized more than once");
        serialized[h]=1;serialized_response[h]=e.response;
        transactions++;
        traffic.sample(h,e.request.kind,int'(e.request.size),e.l1_hit,e.peer_hit,
          e.dirty_intervention,e.invalidated,e.response.error,e.response.sc_success,int'(e.request.amo));
        if(t.core_mode&&h<2&&!e.request.instruction)begin
          if(e.request.kind==MEM_READ&&e.request.addr>=ROOT_TABLE&&e.request.addr<RECORD)epoch_ptw++;
          else begin
            must(!ticket_valid[h],"CPU06_MEMORY_ORDER","earlier memory instruction has not retired");
            ticket_valid[h]=1;ticket_address[h]=e.request.addr;ticket_value[h]=old_value;
            ticket_sc[h]=success;ticket_serial[h]=e.serial;
          end
        end
      end
      for(int h=0;h<2;h++)begin
        if(t.core_mode&&t.retirements[h].valid)begin
          string problem;retire_t r;r=t.retirements[h];
          if(r.mem_valid)begin
            must(ticket_valid[h]&&ticket_address[h]==r.mem_addr,"CPU06_MEMORY_ORDER","retirement lacks its serialized memory operation");
            must(!last_retirement_valid||ticket_serial[h]>last_retirement,"CPU06_MEMORY_ORDER","memory retirement violates declared SC order");
            last_retirement=ticket_serial[h];last_retirement_valid=1;ticket_valid[h]=0;
            models[h].bus_result_valid=1;models[h].bus_result=ticket_value[h];models[h].bus_sc_success=ticket_sc[h];
          end
          problem=models[h].check(r);must(problem=="","CPU06_DIFF",$sformatf("hart %0d: %s",h,problem));
          events++;epoch_events++;epoch_modes[h][r.privilege]=1;
          if(r.trap)begin
            if(r.interrupt_taken)begin
              epoch_irqs++;
              must(h==1&&r.cause==64'h8000000000000003,"CPU06_IPI","expected machine software IPI on remote hart1");
            end else begin
              epoch_ecalls++;
              must(r.privilege==PRIV_U&&r.cause==8,"CPU06_TRAP","expected delegated user ECALL");
            end
          end
          if(r.insn==32'h12000073)epoch_sfences++;
          if(r.insn==32'h0000100f)epoch_ifences++;
          architecture_cg.sample(int'(r.privilege),r.trap,r.interrupt_taken,int'(r.cause));
        end
        for(int n=0;n<16;n++)begin
          string problem;
          problem=ledger.check_entry(t.entries[h][n]);
          if(problem!="")begin `uvm_fatal("CPU06_PRIVATE_VALUE",problem) return;end
          for(int m=0;m<16;m++)begin
            problem=ledger.check_pair(t.entries[h][n],t.entries[1-h][m]);
            if(problem!="")begin `uvm_fatal("CPU06_PERMISSION",problem) return;end
          end
        end
      end
    endfunction
    function void finish_program(input int iterations);
      must(coherent_bytes.read(RECORD)==64'(iterations*2),"CPU06_SIGNATURE","shared atomic counter");
      must(coherent_bytes.read(OLD_DATA+'h110)==7&&coherent_bytes.read(OLD_DATA+'h118)==11,"CPU06_SIGNATURE","old user code and mapping");
      for(int h=0;h<2;h++)begin
        must(coherent_bytes.read(NEW_DATA+64'h100+64'(h*16))==9&&
          coherent_bytes.read(NEW_DATA+64'h108+64'(h*16))==99,"CPU06_SIGNATURE","new user code and mapping");
        must(epoch_modes[h]==4'b1011,"CPU06_MODES","M/S/U execution missing");
        must(!ticket_valid[h],"CPU06_MEMORY_ORDER","unretired transaction at completion");
      end
      must(epoch_irqs==1&&epoch_ecalls==3&&epoch_sfences>=2&&epoch_ifences>=2&&epoch_ptw>0,
        "CPU06_MILESTONE","IPI, delegated user traps or remote synchronization missing");
      completed_cases++;programs++;
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      must(completed_cases>0&&transactions>0,"CPU06_EMPTY","no completed checked campaign");
      `uvm_info("CPU06_CHECKED",$sformatf("completed_cases=%0d epochs=%0d compared_events=%0d coherence_transactions=%0d architectural_programs=%0d checks=%0d reset_aborts=%0d",completed_cases,epochs,events,transactions,programs,checks,reset_aborts),UVM_LOW)
    endfunction
  endclass
  class cpu06_dirty_scoreboard extends cpu06_scoreboard;
    `uvm_component_utils(cpu06_dirty_scoreboard)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void corrupt(ref coherence_event_t e,ref cache_entry_t entries[2][16]);
      if(e.valid&&e.dirty_intervention&&!mutation_used)begin e.response.rdata^=1;mutation_used=1;end
    endfunction
  endclass
  class cpu06_permission_scoreboard extends cpu06_scoreboard;
    `uvm_component_utils(cpu06_permission_scoreboard)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void corrupt(ref coherence_event_t e,ref cache_entry_t entries[2][16]);
      if(e.valid&&e.invalidated&&!mutation_used&&e.master<2)begin
        int h,n;h=int'(e.master);n=int'(e.request.addr[7:4]);
        entries[1-h][n]=entries[h][n];entries[1-h][n].state=MSI_S;mutation_used=1;
      end
    endfunction
  endclass

  class cpu06_env extends uvm_env;
    `uvm_component_utils(cpu06_env)
    virtual cpu06_uvm_if vif;
    uvm_sequencer#(cpu06_item) sequencer[3];cpu06_driver driver[3];
    cpu06_memory_driver memory_driver;cpu06_monitor monitor;cpu06_scoreboard scoreboard;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu06_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU06_CONFIG","missing interface")
      for(int h=0;h<3;h++)begin
        string name;name=$sformatf("driver%0d",h);
        uvm_config_db#(int)::set(this,name,"hart",h);
        sequencer[h]=new($sformatf("sequencer%0d",h),this);driver[h]=cpu06_driver::type_id::create(name,this);
      end
      memory_driver=cpu06_memory_driver::type_id::create("memory_driver",this);
      monitor=cpu06_monitor::type_id::create("monitor",this);
      scoreboard=cpu06_scoreboard::type_id::create("scoreboard",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      for(int h=0;h<3;h++)driver[h].seq_item_port.connect(sequencer[h].seq_item_export);
      monitor.observed.connect(scoreboard.observed);
    endfunction
    task begin_epoch(input bit cores,input int iterations,input int max_delay=7);
      @(negedge vif.clk);vif.rst_n=0;
      repeat(4)@(negedge vif.clk);
      vif.core_mode=cores;vif.max_delay=32'(max_delay);vif.irq=0;
      vif.manual_req_valid=0;vif.manual_rsp_ready=0;vif.manual_clear=0;
      vif.quiesce=0;vif.dma_req_valid=0;vif.dma_rsp_ready=0;
      vif.physical=new();if(cores)load_image(vif.physical,iterations);
      scoreboard.prepare(cores,iterations);
      repeat(2)@(negedge vif.clk);vif.rst_n=1;
    endtask
    task run_program(input int iterations,input int max_delay);
      int watchdog;
      begin_epoch(1,iterations,max_delay);watchdog=0;
      do begin
        @(posedge vif.clk);#2;watchdog++;
        if(watchdog>500000)`uvm_fatal("CPU06_TIMEOUT","multicore program did not complete")
      end while(!(vif.halted==2'b11&&scoreboard.coherent_bytes.read(RECORD+24)==1&&
                   scoreboard.coherent_bytes.read(RECORD+32)==1));
      scoreboard.finish_program(iterations);
    endtask
    task quiesce_hart(input int hart);
      int watchdog;
      @(negedge vif.clk);vif.quiesce[hart]=1;watchdog=0;
      do begin
        @(posedge vif.clk);#2;watchdog++;
        if(watchdog>100000)`uvm_fatal("CPU06_TIMEOUT","dirty quiesce did not complete")
      end while(!vif.quiesce_done[hart]&&!vif.quiesce_error[hart]);
      scoreboard.must(vif.quiesce_done[hart]&&!vif.quiesce_error[hart],"CPU06_QUIESCE","dirty quiesce failed");
      for(int n=0;n<16;n++)scoreboard.must(vif.entries[hart][n].state==MSI_I,"CPU06_QUIESCE","private owner remains after quiesce");
      scoreboard.ledger.reserved[hart]=0;
      @(negedge vif.clk);vif.quiesce[hart]=0;
    endtask
    function void finish_protocol();
      for(int h=0;h<3;h++)scoreboard.must(!scoreboard.pending[h],"CPU06_PROTOCOL","campaign ended with an outstanding request");
      scoreboard.completed_cases++;
    endfunction
  endclass

  class cpu06_access_sequence extends uvm_sequence#(cpu06_item);
    `uvm_object_utils(cpu06_access_sequence)
    mem_kind_t kind=MEM_READ;bit [63:0] address=BASE,value;
    int size=3;bit [4:0] amo;bit error_expected,abort_expected,random_operand;
    mem_rsp_t response;
    function new(string name="cpu06_access_sequence");super.new(name);endfunction
    task body();
      cpu06_item item;bit [63:0] data;
      item=cpu06_item::type_id::create("item");start_item(item);
      if(!item.randomize())`uvm_fatal("CPU06_RANDOMIZE","protocol item constraints failed")
      data=random_operand?item.operand:value;
      item.request='0;item.request.kind=kind;item.request.addr=address;item.request.size=3'(size);item.request.amo=amo;
      item.request.wdata=data<<(address[2:0]*8);
      item.request.wstrb=(kind inside {MEM_WRITE,MEM_SC,MEM_AMO})?8'(((64'd1<<(1<<size))-1)<<address[2:0]):0;
      finish_item(item);response=item.response;
      if(item.aborted!=abort_expected)`uvm_fatal("CPU06_RESET_RESULT","unexpected transaction reset result")
      if(!item.aborted&&item.response.error!=error_expected)`uvm_fatal("CPU06_DRIVER_RESULT","unexpected bus error")
    endtask
  endclass
  class cpu06_atomic_stream extends uvm_sequence#(cpu06_item);
    `uvm_object_utils(cpu06_atomic_stream)
    bit [63:0] address=BASE+64'h20000;int count=24;
    function new(string name="cpu06_atomic_stream");super.new(name);endfunction
    task body();
      for(int n=0;n<count;n++)begin
        cpu06_item item;item=cpu06_item::type_id::create("atomic_item");start_item(item);
        if(!item.randomize())`uvm_fatal("CPU06_RANDOMIZE","concurrent atomic item constraints failed")
        item.request='0;item.request.addr=address;item.request.kind=MEM_AMO;item.request.size=3;
        item.request.amo=0;item.request.wdata=1;item.request.wstrb=8'hff;
        finish_item(item);
        if(item.aborted||item.response.error)`uvm_fatal("CPU06_ATOMIC","contended atomic failed")
      end
    endtask
  endclass
  class cpu06_virtual_sequence extends uvm_sequence;
    `uvm_object_utils(cpu06_virtual_sequence)
    cpu06_env env;int scenario;
    function new(string name="cpu06_virtual_sequence");super.new(name);endfunction
    task access(input int hart,input mem_kind_t kind,input bit [63:0] address,
        input bit [63:0] value=0,input int size=3,input bit [4:0] amo=0,
        input bit error_expected=0,input bit random_operand=0);
      cpu06_access_sequence seq;seq=cpu06_access_sequence::type_id::create("access_sequence");
      seq.kind=kind;seq.address=address;seq.value=value;seq.size=size;seq.amo=amo;
      seq.error_expected=error_expected;seq.random_operand=random_operand;seq.start(env.sequencer[hart]);
    endtask
    task coherence_program();
      env.begin_epoch(0,0,7);
      access(0,MEM_READ,BASE);access(1,MEM_READ,BASE);
      access(0,MEM_WRITE,BASE,64'h1122334455667788);
      access(0,MEM_READ,BASE);access(1,MEM_READ,BASE);
      access(1,MEM_WRITE,BASE,64'h8877665544332211);access(0,MEM_READ,BASE);
      for(int n=0;n<12;n++)begin
        access(n%2,MEM_WRITE,BASE+64'(n*256),0,3,0,0,1);
        access(1-n%2,MEM_READ,BASE+64'(n*256));
      end
      for(int width=0;width<4;width++)begin
        access(0,MEM_WRITE,BASE+64'h1000+(width==3?64'd0:(64'd1<<width)),0,width,0,0,1);
        access(1,MEM_READ,BASE+64'h1000);
      end
      access(2,MEM_WRITE,DMA_BASE,64'hdecafbad12345678);access(0,MEM_READ,DMA_BASE);
      access(2,MEM_READ,BASE,0,3,0,1);
      access(0,MEM_WRITE,MSIP_BASE,64'hffffffffffffffff);access(1,MEM_READ,MSIP_BASE);
      access(1,MEM_WRITE,MSIP_BASE+4,64'hfffffffe,2);access(0,MEM_READ,MSIP_BASE);
      access(0,MEM_WRITE,MSIP_BASE,0,2);access(1,MEM_READ,MSIP_BASE);
      env.quiesce_hart(0);access(1,MEM_READ,BASE+64'h1000);
      env.finish_protocol();
    endtask
    task atomic_program();
      bit [4:0] ops[9];cpu06_atomic_stream a,b;
      ops='{0,1,4,8,12,16,20,24,28};env.begin_epoch(0,0,13);
      for(int width=2;width<=3;width++)for(int k=0;k<9;k++)begin
        access(0,MEM_WRITE,BASE+16,0,3,0,0,1);
        access(k%2,MEM_AMO,BASE+16+(width==2?4:0),0,width,ops[k],0,1);
        access(1-k%2,MEM_READ,BASE+16);
      end
      access(0,MEM_LR,BASE+32);access(0,MEM_SC,BASE+32,11);
      access(0,MEM_LR,BASE+32);access(1,MEM_WRITE,BASE+40,12);access(0,MEM_SC,BASE+32,13);
      access(1,MEM_LR,BASE+32,0,2);access(1,MEM_SC,BASE+36,14,2);
      access(1,MEM_LR,BASE+36,0,2);access(1,MEM_SC,BASE+36,15,2);
      access(0,MEM_LR,BASE+32);
      @(negedge env.vif.clk);env.vif.manual_clear[0]=1;
      @(negedge env.vif.clk);env.vif.manual_clear[0]=0;
      access(0,MEM_SC,BASE+32,16);
      access(0,MEM_WRITE,BASE+64'h20000,0);
      a=cpu06_atomic_stream::type_id::create("hart0_stream");b=cpu06_atomic_stream::type_id::create("hart1_stream");
      fork a.start(env.sequencer[0]);b.start(env.sequencer[1]);join
      env.scoreboard.must(env.scoreboard.coherent_bytes.read(BASE+64'h20000)==48,
        "CPU06_ATOMIC","concurrent atomic counter lost an update");
      access(0,MEM_AMO,DMA_BASE,1,3,0,1);
      env.finish_protocol();
    endtask
    task reset_program();
      cpu06_access_sequence seq;
      env.begin_epoch(0,0,31);
      seq=cpu06_access_sequence::type_id::create("abandoned_read");seq.address=BASE+64'h40000;seq.abort_expected=1;
      fork
        seq.start(env.sequencer[0]);
        begin
          do @(posedge env.vif.clk);while(!(env.vif.mem_req_valid&&env.vif.mem_req_ready));
          @(negedge env.vif.clk);env.vif.rst_n=0;
          repeat(4)@(negedge env.vif.clk);
        end
      join
      env.scoreboard.reset_aborts++;
      env.run_program(4,7);
    endtask
    task body();
      case(scenario)
        0:env.run_program(8,7);
        1:coherence_program();
        2:atomic_program();
        3:begin env.run_program(4,31);env.run_program(8,31);end
        4:reset_program();
        default:`uvm_fatal("CPU06_SCENARIO","unknown virtual sequence")
      endcase
    endtask
  endclass
  class cpu06_base_test extends uvm_test;
    `uvm_component_utils(cpu06_base_test)
    cpu06_env env;int scenario=0;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);env=cpu06_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu06_virtual_sequence seq;phase.raise_objection(this);
      seq=cpu06_virtual_sequence::type_id::create("virtual_sequence");seq.env=env;seq.scenario=scenario;
      seq.start(null);repeat(3)@(posedge env.vif.clk);phase.drop_objection(this);
    endtask
  endclass
  class cpu06_smoke_test extends cpu06_base_test;
    `uvm_component_utils(cpu06_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;endfunction
  endclass
  class cpu06_coherence_test extends cpu06_base_test;
    `uvm_component_utils(cpu06_coherence_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=1;endfunction
  endclass
  class cpu06_atomic_test extends cpu06_base_test;
    `uvm_component_utils(cpu06_atomic_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=2;endfunction
  endclass
  class cpu06_latency_test extends cpu06_base_test;
    `uvm_component_utils(cpu06_latency_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=3;endfunction
  endclass
  class cpu06_reset_test extends cpu06_base_test;
    `uvm_component_utils(cpu06_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=4;endfunction
  endclass
  class cpu06_dirty_data_mutation_test extends cpu06_coherence_test;
    `uvm_component_utils(cpu06_dirty_data_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu06_scoreboard::type_id::set_type_override(cpu06_dirty_scoreboard::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu06_permission_mutation_test extends cpu06_coherence_test;
    `uvm_component_utils(cpu06_permission_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu06_scoreboard::type_id::set_type_override(cpu06_permission_scoreboard::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu06_duplicate_response_mutation_test extends cpu06_coherence_test;
    `uvm_component_utils(cpu06_duplicate_response_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu06_monitor::type_id::set_type_override(cpu06_duplicate_response_monitor::get_type());
      super.build_phase(phase);
    endfunction
  endclass
endpackage
