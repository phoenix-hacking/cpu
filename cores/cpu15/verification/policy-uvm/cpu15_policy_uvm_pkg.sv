`timescale 1ns/1ps
package cpu15_policy_uvm_pkg;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu15_policy_ref_pkg::*;
  import cpu15_policy_pkg::*;
  `include "uvm_macros.svh"

  class policy_command extends uvm_sequence_item;
    `uvm_object_utils(policy_command)
    int profile;
    function new(string name="policy_command");super.new(name);endfunction
  endclass

  class policy_sequence extends uvm_sequence#(policy_command);
    `uvm_object_utils(policy_sequence)
    function new(string name="policy_sequence");super.new(name);endfunction
    task body();
      for(int p=0;p<10;p++)begin
        policy_command item=policy_command::type_id::create($sformatf("profile_%0d",p));
        start_item(item);item.profile=p;finish_item(item);
      end
    endtask
  endclass

  class policy_driver extends uvm_driver#(policy_command);
    `uvm_component_utils(policy_driver)
    virtual cpu15_policy_uvm_if vif;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu15_policy_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_UVM_NO_VIF","driver lacks command channel")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        seq_item_port.get_next_item(req);
        vif.command=req.profile;vif.request=1;
        wait(vif.done);vif.request=0;wait(!vif.done);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class policy_observation extends uvm_sequence_item;
    `uvm_object_utils(policy_observation)
    int kind,profile,width;
    logic[63:0] cycle;
    rv64_memory image;
    retire_t records[6];
    policy_debug_t before_policy,after_policy;
    bit store_accepted;
    mem_req_t store_request;
    int predictions,uses;
    function new(string name="policy_observation");super.new(name);endfunction
  endclass

  class policy_monitor extends uvm_component;
    `uvm_component_utils(policy_monitor)
    virtual cpu15_policy_uvm_if vif;
    uvm_analysis_port#(policy_observation) observed;
    bit mutated;
    function new(string name,uvm_component parent);super.new(name,parent);observed=new("observed",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu15_policy_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_UVM_NO_VIF","monitor lacks passive channel")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        policy_observation item;
        @(vif.sample);
        item=policy_observation::type_id::create("public_event");
        item.kind=vif.sample_kind;item.profile=vif.profile;item.width=vif.width;
        item.cycle=vif.sample_time;item.image=vif.initial_image;
        item.before_policy=vif.policy_before;item.after_policy=vif.policy_after;
        item.store_accepted=vif.store_accepted;item.store_request=vif.store_request;
        item.predictions=vif.prediction_admitted;item.uses=vif.prediction_uses;
        foreach(item.records[i])item.records[i]=vif.retire_record[i];
        if($test$plusargs("MUTATE_UVM_RETIRE")&&!mutated&&item.kind==1)
          foreach(item.records[i])if(!mutated&&item.records[i].valid&&item.records[i].rd_write&&item.records[i].rd!=0)begin
            item.records[i].rd_data^=64'd1;mutated=1;
            $display("CPU15_UVM_MONITOR_MUTATION pc=%h",item.records[i].pc);
          end
        observed.write(item);
      end
    endtask
  endclass

  class policy_scoreboard extends uvm_subscriber#(policy_observation);
    `uvm_component_utils(policy_scoreboard)
    rv64_model model;
    bit active,seen[10];
    int current_profile=-1;
    longint unsigned cases,cycles,records,stores,checks,policy_writes,predictions,uses;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void require(input bit good,input string id,input string detail);
      checks++;if(!good)`uvm_fatal(id,detail)
    endfunction
    function void write(policy_observation item);
      require(item.width==4||item.width==6,"CPU15_UVM_WIDTH","unexpected architectural width");
      if(item.kind==0)begin
        rv64_memory memory=new();
        require(!active&&item.profile>=0&&item.profile<10&&!seen[item.profile],"CPU15_UVM_CASE_BEGIN","duplicate or overlapping command");
        require(item.image!=null,"CPU15_UVM_IMAGE","missing immutable initial program image");
        foreach(item.image.bytes[a])memory.bytes[a]=item.image.bytes[a];
        model=new(memory,null);model.reset(64'h80000000,0);
        current_profile=item.profile;active=1;
      end else if(item.kind==1)begin
        int writes=0;
        require(active&&item.profile==current_profile,"CPU15_UVM_ACTIVE_CASE","retirement without live command");
        cycles++;model.tick(item.cycle,12'b0);
        if(item.store_accepted)begin
          rv64_model preview=new model;
          retire_t expected;
          preview.memory=new();foreach(model.memory.bytes[a])preview.memory.bytes[a]=model.memory.bytes[a];
          expected=preview.step('0);
          require(!expected.trap&&expected.mem_valid&&expected.mem_write&&
            expected.mem_addr==item.store_request.addr&&expected.mem_mask==item.store_request.wstrb&&
            expected.mem_wdata==item.store_request.wdata,"CPU15_UVM_STORE_AUTHORIZATION","physical store differs from independent next architectural operation");
          stores++;
        end
        for(int lane=0;lane<6;lane++)begin
          require(lane<item.width||!item.records[lane].valid,"CPU15_UVM_INACTIVE_LANE","record beyond configured core width");
          if(item.records[lane].valid)begin
            string mismatch=model.check(item.records[lane]);
            bit custom_access;
            int form,source;
            require(mismatch=="","CPU15_UVM_ARCH_MISMATCH",mismatch);
            records++;
            form=int'(item.records[lane].insn[14:12]);source=int'(item.records[lane].insn[19:15]);
            custom_access=item.records[lane].insn[6:0]==7'h73&&form!=0&&
              (item.records[lane].insn[31:20]==12'h7c0||item.records[lane].insn[31:20]==12'h7c1);
            if(custom_access&&!item.records[lane].trap&&((form==1||form==5)||source!=0))writes++;
          end
        end
        require(item.before_policy.write_commit==(writes==1),"CPU15_UVM_POLICY_COMMIT","policy write is not its legal architectural retirement");
        require(item.after_policy.control==2'(model.policy_control)&&item.after_policy.label==12'(model.policy_label),
          "CPU15_UVM_POLICY_STATE","retired software policy differs from independent model");
        policy_writes+=64'(writes);predictions+=64'(item.predictions);uses+=64'(item.uses);
      end else if(item.kind==2)begin
        require(active&&item.profile==current_profile,"CPU15_UVM_CASE_END","completion without corresponding command");
        seen[item.profile]=1;active=0;cases++;
        $display("CPU15_UVM_CASE profile=%0d width=%0d total_records=%0d total_checks=%0d",item.profile,item.width,records,checks);
      end else `uvm_fatal("CPU15_UVM_EVENT","unknown observation type")
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      require(!active&&cases==10&&records==382&&stores>0&&policy_writes>0&&predictions==8&&uses>=8,
        "CPU15_UVM_INVENTORY","missing actual architectural/policy/consumer observations");
      foreach(seen[i])require(seen[i],"CPU15_UVM_INVENTORY","missing sequenced profile");
    endfunction
  endclass

  class policy_coverage extends uvm_subscriber#(policy_observation);
    `uvm_component_utils(policy_coverage)
    bit completed[10],privileges[3],kinds[5],forms[6];
    covergroup architecture_cg with function sample(int kind,privilege);
      instruction: coverpoint kind {bins legal[5]={[0:4]};illegal_bins invalid=default;}
      mode: coverpoint privilege {bins user_mode={0};bins supervisor_mode={1};bins machine_mode={3};illegal_bins invalid=default;}
    endgroup
    covergroup profile_cg with function sample(int profile);
      completed:coverpoint profile {bins legal[10]={[0:9]};illegal_bins invalid=default;}
    endgroup
    covergroup csr_cg with function sample(int form);
      form:coverpoint form {bins rw={1};bins rs={2};bins rc={3};bins rwi={5};bins rsi={6};bins rci={7};illegal_bins invalid=default;}
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);architecture_cg=new();profile_cg=new();csr_cg=new();endfunction
    function void write(policy_observation item);
      if(item.kind==2)begin completed[item.profile]=1;profile_cg.sample(item.profile);end
      if(item.kind==1)foreach(item.records[l])if(item.records[l].valid)begin
        int kind,mode,form;
        mode=int'(item.records[l].privilege);
        case(item.records[l].insn[6:0])
          7'h03:kind=1;7'h23:kind=2;7'h63,7'h67,7'h6f:kind=3;7'h73:kind=4;default:kind=0;
        endcase
        kinds[kind]=1;privileges[mode==3?2:mode]=1;architecture_cg.sample(kind,mode);
        form=int'(item.records[l].insn[14:12]);
        if(kind==4&&form!=0&&!item.records[l].trap)begin
          forms[form>3?form-2:form-1]=1;csr_cg.sample(form);
        end
      end
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      foreach(completed[i])if(!completed[i])`uvm_fatal("CPU15_UVM_COVERAGE","missing profile")
      foreach(privileges[i])if(!privileges[i])`uvm_fatal("CPU15_UVM_COVERAGE","missing privilege")
      foreach(kinds[i])if(!kinds[i])`uvm_fatal("CPU15_UVM_COVERAGE","missing instruction class")
      foreach(forms[i])if(!forms[i])`uvm_fatal("CPU15_UVM_COVERAGE","missing CSR form")
    endfunction
  endclass

  class policy_env extends uvm_env;
    `uvm_component_utils(policy_env)
    uvm_sequencer#(policy_command) sequencer;
    policy_driver driver;policy_monitor monitor;policy_scoreboard scoreboard;policy_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=uvm_sequencer#(policy_command)::type_id::create("sequencer",this);
      driver=policy_driver::type_id::create("driver",this);monitor=policy_monitor::type_id::create("monitor",this);
      scoreboard=policy_scoreboard::type_id::create("scoreboard",this);coverage=policy_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.observed.connect(scoreboard.analysis_export);monitor.observed.connect(coverage.analysis_export);
    endfunction
  endclass

  class policy_test extends uvm_test;
    `uvm_component_utils(policy_test)
    policy_env env;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);super.build_phase(phase);env=policy_env::type_id::create("env",this);endfunction
    task run_phase(uvm_phase phase);
      policy_sequence sequence_object=policy_sequence::type_id::create("sequence_object");
      phase.raise_objection(this);sequence_object.start(env.sequencer);#10;phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info("CPU15_POLICY_UVM_PASS",$sformatf("cases=%0d records=%0d stores=%0d checks=%0d writes=%0d predictions=%0d uses=%0d cycles=%0d",env.scoreboard.cases,env.scoreboard.records,env.scoreboard.stores,env.scoreboard.checks,env.scoreboard.policy_writes,env.scoreboard.predictions,env.scoreboard.uses,env.scoreboard.cycles),UVM_NONE)
    endfunction
  endclass
endpackage
