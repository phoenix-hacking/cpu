`timescale 1ns/1ps
package cpu14_qualification_uvm_pkg;
  import uvm_pkg::*;
  import cpu08_pkg::*;
  `include "uvm_macros.svh"

  class cpu14_command extends uvm_sequence_item;
    `uvm_object_utils(cpu14_command)
    int kind,width_value,alias_value,shortage,fault_value;
    int ready_set,capability,skew,chain;
    function new(string name="cpu14_command");super.new(name);endfunction
  endclass

  class cpu14_matrix_sequence extends uvm_sequence#(cpu14_command);
    `uvm_object_utils(cpu14_matrix_sequence)
    function new(string name="cpu14_matrix_sequence");super.new(name);endfunction
    task body();
      cpu14_command item;
      item=cpu14_command::type_id::create("baseline");start_item(item);item.kind=0;finish_item(item);
      for(int shortage=0;shortage<4;shortage++)for(int width_value=0;width_value<=6;width_value++)
        for(int alias_value=0;alias_value<(width_value<2?1:4);alias_value++)for(int fault_value=-1;fault_value<width_value;fault_value++)begin
          item=cpu14_command::type_id::create("rename_point");start_item(item);
          item.kind=1;item.width_value=width_value;item.alias_value=alias_value;item.shortage=shortage;item.fault_value=fault_value;
          finish_item(item);
        end
      for(int set_value=0;set_value<5;set_value++)for(int capability=0;capability<6;capability++)
        for(int skew=0;skew<3;skew++)for(int chain=0;chain<2;chain++)begin
          item=cpu14_command::type_id::create("schedule_point");start_item(item);
          item.kind=2;item.ready_set=set_value;item.capability=capability;item.skew=skew;item.chain=chain;
          finish_item(item);
        end
    endtask
  endclass

  class cpu14_command_driver extends uvm_driver#(cpu14_command);
    `uvm_component_utils(cpu14_command_driver)
    virtual cpu14_qualification_if vif;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu14_qualification_if)::get(this,"","vif",vif))`uvm_fatal("CPU14_W3_NO_VIF","missing command interface")
    endfunction
    task run_phase(uvm_phase phase);
      cpu14_command item;
      vif.command_valid=0;
      forever begin
        seq_item_port.get_next_item(item);wait(vif.command_ready);
        vif.command_kind=item.kind;vif.accepted_width=item.width_value;vif.alias_kind=item.alias_value;
        vif.shortage_kind=item.shortage;vif.fault_lane=item.fault_value;
        vif.ready_set=item.ready_set;vif.capability_case=item.capability;vif.skew=item.skew;vif.chain=item.chain;
        vif.command_valid=1;wait(vif.command_done);vif.command_valid=0;wait(vif.command_ready);
        // Allow passive monitor to consume the last independently checked edge
        // and the completed-case event before the next command changes fields.
        @(negedge vif.clk);seq_item_port.item_done();
      end
    endtask
  endclass

  class cpu14_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu14_observation)
    bit reset,case_event,flush,recover,inclusive,writeback_enable,commit_ready;
    int kind,mode,policy,read_ports,write_ports;
    int width_value,alias_value,shortage,fault_value,ready_set,capability,skew,chain;
    logic[63:0] cutoff;
    allocation_t allocated[6];issue_t issued[FU_COUNT];result_t result[FU_COUNT],durable[2];
    logic[FU_COUNT-1:0] issue_accept,result_accept;logic[1:0] durable_accept;
    cpu05_pkg::retire_t retired[6];logic[63:0] retire_token[6];
    cpu14_scalable_pkg::route_event_t launches[16][3],arrivals[16][3],cancellations[16][3];
    cpu14_scalable_pkg::fabric_wait_event_t waits[16][3];
    cpu14_scalable_pkg::fabric_write_event_t writes[2];
    function new(string name="cpu14_observation");super.new(name);endfunction
  endclass

  class cpu14_passive_monitor extends uvm_component;
    `uvm_component_utils(cpu14_passive_monitor)
    virtual cpu14_qualification_if vif;
    uvm_analysis_port#(cpu14_observation) observed;
    longint unsigned sample_seen,reset_seen,case_seen;
    function new(string name,uvm_component parent);super.new(name,parent);observed=new("observed",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu14_qualification_if)::get(this,"","vif",vif))`uvm_fatal("CPU14_W3_NO_VIF","missing monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      cpu14_observation item;
      forever begin
        @(posedge vif.clk);#2;
        if(vif.reset_id!=reset_seen)begin
          item=cpu14_observation::type_id::create("reset");item.reset=1;observed.write(item);
          reset_seen=vif.reset_id;
        end
        if(vif.sample_id!=sample_seen)begin
          item=cpu14_observation::type_id::create("accepted_edge");
          item.mode=vif.mode;item.policy=vif.policy;item.read_ports=vif.read_ports;item.write_ports=vif.write_ports;
          item.flush=vif.flush;item.recover=vif.recover;item.inclusive=vif.inclusive;item.cutoff=vif.cutoff;
          item.writeback_enable=vif.writeback_enable;item.commit_ready=vif.commit_ready;
          item.allocated=vif.allocations;item.issued=vif.issues;item.result=vif.results;item.durable=vif.durable;
          item.issue_accept=vif.issue_accept;item.result_accept=vif.result_accept;item.durable_accept=vif.durable_accept;
          item.retired=vif.retired;item.retire_token=vif.retire_token;
          item.launches=vif.launches;item.arrivals=vif.arrivals;item.cancellations=vif.cancellations;
          item.waits=vif.waits;item.writes=vif.writes;
          observed.write(item);sample_seen=vif.sample_id;
        end
        if(vif.case_id!=case_seen)begin
          item=cpu14_observation::type_id::create("checked_case");item.case_event=1;item.kind=vif.command_kind;
          item.mode=vif.mode;item.policy=vif.policy;
          item.width_value=vif.completed_width;item.alias_value=vif.completed_alias;
          item.shortage=vif.completed_shortage;item.fault_value=vif.completed_fault;
          item.ready_set=vif.completed_ready_set;item.capability=vif.completed_capability;
          item.skew=vif.completed_skew;item.chain=vif.completed_chain;
          observed.write(item);case_seen=vif.case_id;
        end
      end
    endtask
  endclass

  class cpu14_protocol_scoreboard extends uvm_subscriber#(cpu14_observation);
    `uvm_component_utils(cpu14_protocol_scoreboard)
    typedef struct packed {bit issued,ingress,durable;uop_t uop;result_t expected;} owner_t;
    owner_t owners[longint unsigned];
    longint unsigned checks,allocations,issues,ingresses,durable_writes,retirements,reset_events;
    bit mutate,mutated,mutate_early,early_mutated;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);mutate=$test$plusargs("MUTATE_UVM_DURABLE");mutate_early=$test$plusargs("MUTATE_UVM_EARLY_DURABLE");
    endfunction
    function void require(bit condition,string id,string detail);
      checks++;if(!condition)`uvm_fatal(id,detail)
    endfunction
    // Formula duplicates neither backend implementation nor FU helper. This
    // synthetic FU boundary deliberately uses opaque distinguishable values.
    function result_t expected_result(issue_t issue);
      result_t r;logic[63:0] immediate;uop_t u;
      u=issue.uop;immediate={{52{u.insn[31]}},u.insn[31:20]};r='0;
      r.valid=1;r.token=issue.token;r.next_pc=u.pc+64'(u.length);
      r.value=issue.operand[0]*3+issue.operand[1]*5+issue.operand[2]*7+immediate;
      if(u.kind==OP_FP)r.flags=5'(u.insn[24:20]);
      if(u.kind==OP_CONTROL&&u.insn[31])r.next_pc=u.pc+64;
      if(u.kind==OP_SERIAL)begin
        r.serial_flush=u.serializing;
        if(!u.serializing)begin
          r.mem_valid=1;r.mem_write=u.insn[20];r.mem_addr=64'h1000+(issue.operand[0]&64'hff8);
          r.mem_mask=8'hff;r.mem_wdata=issue.operand[1];
          r.mem_rdata=r.mem_write?0:(64'hda7a_a55a_3456_7890^r.mem_addr);r.value=r.mem_rdata;
        end
      end
      if(u.kind==OP_FP&&u.insn[28])begin r.fault=1;r.cause=2;r.tval={32'b0,u.raw};r.next_pc=u.pc;r.value=0;r.flags=0;end
      return r;
    endfunction
    function void write(cpu14_observation t);
      longint unsigned token;
      bit observed_durable;
      if(t.reset)begin owners.delete();reset_events++;return;end
      if(t.case_event)return;
      // Retirements use previously durable registered state. A retiring head
      // trap is allowed on a recovery edge; younger owners are filtered below.
      for(int lane=0;lane<6;lane++)if(t.retired[lane].valid)begin
        token=t.retire_token[lane];require(owners.exists(token),"CPU14_W3_UVM_RETIRE_OWNER","retirement has no accepted allocation");
        require(t.commit_ready&&owners[token].durable,"CPU14_W3_UVM_RETIRE_READY","retirement preceded durable completion");
        require(t.retired[lane].pc==owners[token].uop.pc,"CPU14_W3_UVM_RETIRE_IDENTITY","retirement crossed producer identity");
        owners.delete(token);retirements++;
      end
      foreach(owners[token])if(t.flush||(t.recover&&(token>t.cutoff||(t.inclusive&&token==t.cutoff))))owners.delete(token);
      // Corrupt a public observation to model an illegal first-ingress to
      // durable bypass. The ordinary pre-edge staging check must reject it.
      if(mutate_early&&!early_mutated)for(int p=0;p<FU_COUNT;p++)if(!early_mutated&&t.result_accept[p]&&
          owners.exists(t.result[p].token)&&owners[t.result[p].token].issued&&!owners[t.result[p].token].ingress)begin
        t.durable[0]=t.result[p];t.durable_accept[0]=1;early_mutated=1;
      end
      for(int p=0;p<2;p++)if(t.durable_accept[p])begin
        token=t.durable[p].token;
        require(t.writeback_enable&&owners.exists(token)&&owners[token].issued&&!owners[token].durable,
                "CPU14_W3_UVM_DURABLE_OWNER","durable write lacks an independently issued live owner");
        require(owners[token].ingress,"CPU14_W3_UVM_EARLY_DURABLE","durable acceptance preceded any previously buffered ingress");
        if(mutate&&!mutated)begin t.durable[p].value^=1;mutated=1;end
        require(t.durable[p]===owners[token].expected,"CPU14_W3_UVM_DURABLE_VALUE","buffered output changed value or owner");
        owners[token].durable=1;durable_writes++;
      end
      for(int p=0;p<FU_COUNT;p++)if(t.result_accept[p])begin
        token=t.result[p].token;
        if(owners.exists(token)&&owners[token].issued&&!owners[token].ingress&&!owners[token].durable)begin
          require(t.result[p]===owners[token].expected,"CPU14_W3_UVM_RESULT_VALUE","producer result differs from independent FU expectation");
          owners[token].ingress=1;ingresses++;
        end
      end
      require($countones(t.durable_accept)<=t.write_ports,"CPU14_W3_UVM_DURABLE_PORTS","durable grant exceeded write capacity");
      for(int p=0;p<FU_COUNT;p++)if(t.issue_accept[p])begin
        token=t.issued[p].token;
        require(owners.exists(token)&&!owners[token].issued,"CPU14_W3_UVM_ISSUE_OWNER","duplicate or unallocated issue");
        require(t.issued[p].uop==owners[token].uop,"CPU14_W3_UVM_ISSUE_IDENTITY","reserved issue metadata changed");
        require((p inside {FU_ALU0,FU_ALU1}&&t.issued[p].uop.kind inside {OP_ALU,OP_CONTROL})||
                (p==FU_MDU&&t.issued[p].uop.kind==OP_MDU)||(p==FU_FP&&t.issued[p].uop.kind==OP_FP)||
                (p==FU_SERIAL&&t.issued[p].uop.kind==OP_SERIAL),"CPU14_W3_UVM_PORT_COMPATIBLE","unit does not implement issued operation");
        owners[token].issued=1;owners[token].expected=expected_result(t.issued[p]);issues++;
      end
      for(int lane=0;lane<6;lane++)if(t.allocated[lane].valid)begin
        token=t.allocated[lane].token;require(!owners.exists(token),"CPU14_W3_UVM_ALLOCATE_OWNER","live token reused");
        owners[token]='0;owners[token].uop=t.allocated[lane].uop;owners[token].durable=t.allocated[lane].uop.fault;allocations++;
      end
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      require(owners.num()==0&&checks>10000&&issues>1000&&durable_writes>1000&&reset_events>500,
              "CPU14_W3_UVM_NONVACUOUS","unfinished owners or insufficient independently checked work");
      require(!mutate&&!mutate_early,"CPU14_W3_UVM_MUTATION_NOT_REACHED","requested checker corruption escaped");
    endfunction
  endclass

  class cpu14_functional_coverage extends uvm_subscriber#(cpu14_observation);
    `uvm_component_utils(cpu14_functional_coverage)
    longint unsigned samples,rename_cases,schedule_cases;
    covergroup widths_cg with function sample(int dispatch_width,int retire_width);
      accepted:coverpoint dispatch_width {bins widths[]={[0:6]};illegal_bins invalid=default;}
      retired:coverpoint retire_width {bins widths[]={[0:6]};illegal_bins invalid=default;}
    endgroup
    covergroup rename_cg with function sample(int point,int mode);
      legal_point:coverpoint point {bins cases[]={[0:411]};illegal_bins invalid=default;}
      organization:coverpoint mode {bins central={0};bins banked={1};bins clustered={2};illegal_bins invalid=default;}
      configuration_point:cross legal_point,organization;
    endgroup
    covergroup schedule_cg with function sample(int point,int mode,int policy);
      legal_point:coverpoint point {bins cases[]={[0:179]};illegal_bins invalid=default;}
      organization:coverpoint mode {bins central={0};bins banked={1};bins clustered={2};illegal_bins invalid=default;}
      steering:coverpoint policy {bins balance={0};bins locality={1};illegal_bins invalid=default;}
      configuration_point:cross legal_point,organization;
    endgroup
    covergroup ports_cg with function sample(int port_kind,int age_class);
      compatible:coverpoint port_kind {bins alu0={0};bins branch0={1};bins alu1={2};bins branch1={3};bins mdu={4};bins fp={5};bins serial={6};illegal_bins invalid=default;}
      producer_age:coverpoint age_class {bins first={0};bins later={1};illegal_bins invalid=default;}
    endgroup
    covergroup routes_cg with function sample(int kind,int remote,int latency,int source,int bank,int replica);
      source_kind:coverpoint kind {bins register_file={0};bins bypass={1};bins constant={2};illegal_bins invalid=default;}
      distance:coverpoint remote {bins local_route={0};bins remote_route={1};illegal_bins invalid=default;}
      capture_delay:coverpoint latency {bins immediate={0};bins short_route={[1:2]};bins long_route={[3:32]};illegal_bins invalid=default;}
      operand:coverpoint source {bins sources[]={[0:2]};illegal_bins invalid=default;}
      physical_bank:coverpoint bank {bins banks[]={[0:3]};illegal_bins invalid=default;}
      read_replica:coverpoint replica {bins copies[]={[0:1]};illegal_bins invalid=default;}
    endgroup
    covergroup writes_cg with function sample(int bank,int ns,int replicas);
      physical_bank:coverpoint bank {bins banks[]={[0:3]};illegal_bins invalid=default;}
      name_space:coverpoint ns {bins integer_file={0};bins floating_file={1};illegal_bins invalid=default;}
      broadcast:coverpoint replicas {bins atomic_both={3};illegal_bins partial_or_absent=default;}
      bank_namespace:cross physical_bank,name_space;
    endgroup
    covergroup pressure_cg with function sample(int reason);
      retry:coverpoint reason {bins producer={0};bins bank={1};bins remote={2};illegal_bins invalid=default;}
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);widths_cg=new();rename_cg=new();schedule_cg=new();ports_cg=new();routes_cg=new();writes_cg=new();pressure_cg=new();
    endfunction
    function int rename_index(int width_value,alias_value,shortage,fault_value);
      int index;
      index=shortage*103;
      for(int w=0;w<width_value;w++)index+=(w<2?1:4)*(w+1);
      return index+alias_value*(width_value+1)+fault_value+1;
    endfunction
    function void write(cpu14_observation t);
      int accepted,retired,port_kind;
      if(t.reset)return;
      if(t.case_event)begin
        if(t.kind==1)begin rename_cg.sample(rename_index(t.width_value,t.alias_value,t.shortage,t.fault_value),t.mode);rename_cases++;end
        if(t.kind==2)begin schedule_cg.sample(((t.ready_set*6+t.capability)*3+t.skew)*2+t.chain,t.mode,t.policy);schedule_cases++;end
        return;
      end
      accepted=0;retired=0;samples++;
      for(int lane=0;lane<6;lane++)begin if(t.allocated[lane].valid)accepted++;if(t.retired[lane].valid)retired++;end
      widths_cg.sample(accepted,retired);
      for(int p=0;p<FU_COUNT;p++)if(t.issue_accept[p])begin
        port_kind=p<2?p*2+int'(t.issued[p].uop.kind==OP_CONTROL):p+2;
        ports_cg.sample(port_kind,int'(t.issued[p].token>1));
      end
      for(int e=0;e<16;e++)for(int s=0;s<3;s++)begin
        if(t.launches[e][s].valid)routes_cg.sample(int'(t.launches[e][s].kind),int'(t.mode==2&&t.launches[e][s].home!=t.launches[e][s].cluster),
          int'(t.launches[e][s].due_cycle-t.launches[e][s].cycle),s,int'(t.launches[e][s].bank),int'(t.launches[e][s].replica));
        if(t.arrivals[e][s].valid&&t.arrivals[e][s].kind==cpu14_scalable_pkg::ROUTE_CONSTANT)
          routes_cg.sample(2,0,0,s,0,0);
        if(t.waits[e][s].valid)pressure_cg.sample(int'(t.waits[e][s].kind));
      end
      for(int p=0;p<2;p++)if(t.writes[p].valid)writes_cg.sample(int'(t.writes[p].bank),int'(t.writes[p].fp),int'(t.writes[p].replicas));
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(rename_cases!=412||schedule_cases!=180||samples<10000)`uvm_fatal("CPU14_W3_UVM_CASE_INVENTORY","passive observer did not receive every completed checked case")
    endfunction
  endclass

  class cpu14_qualification_env extends uvm_env;
    `uvm_component_utils(cpu14_qualification_env)
    uvm_sequencer#(cpu14_command) sequencer;
    cpu14_command_driver driver;cpu14_passive_monitor monitor;
    cpu14_protocol_scoreboard scoreboard;cpu14_functional_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=new("sequencer",this);driver=cpu14_command_driver::type_id::create("driver",this);
      monitor=cpu14_passive_monitor::type_id::create("monitor",this);
      scoreboard=cpu14_protocol_scoreboard::type_id::create("scoreboard",this);coverage=cpu14_functional_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.observed.connect(scoreboard.analysis_export);monitor.observed.connect(coverage.analysis_export);
    endfunction
  endclass

  class cpu14_qualification_test extends uvm_test;
    `uvm_component_utils(cpu14_qualification_test)
    cpu14_qualification_env env;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);super.build_phase(phase);env=cpu14_qualification_env::type_id::create("env",this);endfunction
    task run_phase(uvm_phase phase);
      cpu14_matrix_sequence sequence_handle;
      phase.raise_objection(this);sequence_handle=cpu14_matrix_sequence::type_id::create("matrix");
      sequence_handle.start(env.sequencer);#20;phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
      int seed;
      seed=1;void'($value$plusargs("SEED=%d",seed));
      super.report_phase(phase);
      `uvm_info("CPU14_W3_UVM_PASS",$sformatf("rename_cases=%0d schedule_cases=%0d samples=%0d checks=%0d allocations=%0d issues=%0d ingress=%0d durable=%0d retired=%0d resets=%0d mode=%0d steering=%0d seed=%0d",
        env.coverage.rename_cases,env.coverage.schedule_cases,env.coverage.samples,env.scoreboard.checks,
        env.scoreboard.allocations,env.scoreboard.issues,env.scoreboard.ingresses,env.scoreboard.durable_writes,env.scoreboard.retirements,env.scoreboard.reset_events,env.driver.vif.mode,env.driver.vif.policy,seed),UVM_LOW)
    endfunction
  endclass
endpackage
