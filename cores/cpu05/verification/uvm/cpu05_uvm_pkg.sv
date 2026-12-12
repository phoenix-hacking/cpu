`timescale 1ns/1ps
package cpu05_uvm_pkg;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_program)
  `uvm_analysis_imp_decl(_observe)

  class cpu05_program_item extends uvm_sequence_item;
    `uvm_object_utils(cpu05_program_item)
    rand int unsigned profile,variant,max_wait,ready_gap;
    bit reset_midflight,restart;
    program_image image_data;
    constraint bounded {profile inside {[0:7]};variant inside {[0:65535]};max_wait inside {0,3,7,31};ready_gap inside {[0:3]};}
    function new(string name="cpu05_program_item");super.new(name);endfunction
  endclass
  class cpu05_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu05_observation)
    int kind;
    bit[63:0] time_value;
    mem_req_t request;
    mem_rsp_t response;
    retire_t retirement;
    function new(string name="cpu05_observation");super.new(name);endfunction
  endclass
  class cpu05_sequence extends uvm_sequence#(cpu05_program_item);
    `uvm_object_utils(cpu05_sequence)
    int scenario,count;
    bit reset_work;
    function new(string name="cpu05_sequence");super.new(name);scenario=0;count=2;endfunction
    task body();
      for(int n=0;n<count;n++)begin
        cpu05_program_item item_data=cpu05_program_item::type_id::create($sformatf("program_%0d",n));
        start_item(item_data);
        if(!item_data.randomize() with {profile==local::scenario;})`uvm_fatal("CPU05_RANDOMIZE","Constrained transaction failed")
        if(scenario==4||scenario==7)item_data.variant=32'(n);
        item_data.reset_midflight=reset_work;
        if(reset_work)item_data.max_wait=31;
        finish_item(item_data);
      end
    endtask
  endclass
  class cpu05_driver extends uvm_driver#(cpu05_program_item);
    `uvm_component_utils(cpu05_driver)
    virtual cpu05_uvm_if vif;
    uvm_analysis_port#(cpu05_program_item) start_ap;
    rv64_memory physical;
    cpu05_program_item current;
    mem_req_t pending;
    mem_rsp_t response;
    bit memory_busy;
    int delay_count;
    function new(string name,uvm_component parent);super.new(name,parent);start_ap=new("start_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu05_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU05_CONFIG","Missing virtual interface")
    endfunction
    task cold_start(cpu05_program_item item_data);
      @(negedge vif.clk);vif.rst_n=0;vif.active=0;vif.done=0;
      item_data.image_data=new(int'(item_data.profile),item_data.variant);
      if (item_data.profile == 5) item_data.image_data.pending_alias_suite();
      physical=new();
      foreach(item_data.image_data.memory.bytes[address])physical.bytes[address]=item_data.image_data.memory.bytes[address];
      current=item_data;start_ap.write(item_data);
      repeat(5)@(negedge vif.clk);
      vif.rst_n=1;vif.active=1;
    endtask
    task drive_programs();
      forever begin
        cpu05_program_item item_data;
        int cycles;
        bit reset_done;
        seq_item_port.get_next_item(item_data);item_data.restart=0;
        cold_start(item_data);cycles=0;reset_done=0;
        while(!vif.done && cycles<200000)begin
          @(negedge vif.clk);cycles++;
          if(item_data.reset_midflight&&!reset_done&&cycles>20&&memory_busy&&!vif.mrvalid)begin
            item_data.restart=1;reset_done=1;cold_start(item_data);cycles=0;
          end
        end
        if(!vif.done)`uvm_fatal("CPU05_TIMEOUT","Program did not reach independently checked terminal event")
        if(item_data.reset_midflight&&!reset_done)`uvm_fatal("CPU05_RESET","Reset did not overlap accepted memory work")
        vif.active=0;seq_item_port.item_done();
      end
    endtask
    task memory_agent();
      vif.mready=0;vif.mrvalid=0;vif.mrsp='0;memory_busy=0;delay_count=0;
      forever begin
        @(posedge vif.clk);
        if(!vif.rst_n)begin memory_busy=0;delay_count=0;response='0;end
        else if(vif.active)begin
          if(vif.mvalid&&vif.mready)begin
            if(memory_busy)`uvm_fatal("CPU05_AGENT_OWNER","Duplicate physical request")
            pending=vif.mreq;memory_busy=1;delay_count=int'($urandom_range(current.max_wait,0));
            response='0;response.id=pending.id;response.error=physical.fault(pending.addr,8);
            if(pending.kind==MEM_READ)response.rdata=physical.read(pending.addr&~64'd7,8);
            else if(pending.kind!=MEM_WRITE)`uvm_fatal("CPU05_ATOMIC_ESCAPE","Atomic escaped the L2 serialization point")
          end
          if(vif.mrvalid&&vif.mrready)begin
            if(!memory_busy)`uvm_fatal("CPU05_AGENT_OWNER","Response without an outstanding request")
            if(!response.error&&pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
            memory_busy=0;
          end
        end
        @(negedge vif.clk);
        if(!vif.rst_n||!vif.active)begin vif.mready=0;vif.mrvalid=0;vif.mrsp='0;end
        else begin
          vif.mready=!memory_busy&&($urandom_range(current.ready_gap,0)==0);
          if(memory_busy&&delay_count>0)delay_count--;
          vif.mrvalid=memory_busy&&delay_count==0;vif.mrsp=response;
        end
      end
    endtask
    task run_phase(uvm_phase phase);
      vif.rst_n=0;vif.active=0;vif.done=0;
      fork drive_programs();memory_agent();join
    endtask
  endclass
  class cpu05_monitor extends uvm_component;
    `uvm_component_utils(cpu05_monitor)
    virtual cpu05_uvm_if vif;
    uvm_analysis_port#(cpu05_observation) observed_ap;
    function new(string name,uvm_component parent);super.new(name,parent);observed_ap=new("observed_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu05_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU05_CONFIG","Missing monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n&&vif.active)begin
          cpu05_observation o;
          o=new();o.kind=0;o.time_value=vif.time_value;observed_ap.write(o);
          if(vif.cvalid&&vif.cready)begin o=new();o.kind=1;o.request=vif.creq;observed_ap.write(o);end
          if(vif.crvalid&&vif.crready)begin o=new();o.kind=2;o.response=vif.crsp;observed_ap.write(o);end
          if(vif.mvalid&&vif.mready)begin o=new();o.kind=4;o.request=vif.mreq;observed_ap.write(o);end
          #1;
          if(vif.retired.valid)begin o=new();o.kind=3;o.retirement=vif.retired;observed_ap.write(o);end
        end
      end
    endtask
  endclass
  class cpu05_scoreboard extends uvm_component;
    `uvm_component_utils(cpu05_scoreboard)
    uvm_analysis_imp_program#(cpu05_program_item,cpu05_scoreboard) program_in;
    uvm_analysis_imp_observe#(cpu05_observation,cpu05_scoreboard) observation_in;
    virtual cpu05_uvm_if vif;
    rv64_model model;
    fp_vectors golden;
    program_image image_data;
    mem_req_t held_core;
    bit core_busy,expected_sc,mutated;
    bit[63:0] expected_word;
    int mutation_mode,completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events;
    function new(string name,uvm_component parent);
      super.new(name,parent);program_in=new("program_in",this);observation_in=new("observation_in",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);golden=new();
      if(!uvm_config_db#(virtual cpu05_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU05_CONFIG","Missing scoreboard interface")
      void'(uvm_config_db#(int)::get(this,"","mutation_mode",mutation_mode));
    endfunction
    function void write_program(cpu05_program_item p);
      image_data=p.image_data;model=new(image_data.memory,golden);model.reset(64'h80000000,0);
      core_busy=0;if(p.restart)reset_epochs++;
    endfunction
    function void write_observe(cpu05_observation o);
      retire_t got;
      string error_text,fatal_id;
      if(model==null)begin `uvm_fatal("CPU05_NO_MODEL","Observation before program configuration") return;end
      case(o.kind)
        0:model.tick(o.time_value);
        1:begin
          if(core_busy)begin `uvm_fatal("CPU05_BUS_OWNER","Two accepted core transactions") return;end
          core_busy=1;held_core=o.request;expected_word=model.memory.read(held_core.addr&~64'd7,8);
          expected_sc=model.reservation_valid&&model.reservation_byte_address==held_core.addr&&model.reservation_bytes==(1<<int'(held_core.size));
        end
        2:begin
          if(!core_busy||o.response.id!=held_core.id)begin `uvm_fatal("CPU05_BUS_OWNER","Response identity mismatch") return;end
          if(o.response.error)begin `uvm_fatal("CPU05_BUS_ERROR","Unexpected memory error") return;end
          if((held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)&&o.response.rdata!=expected_word)begin
            `uvm_fatal("CPU05_BUS_VALUE",$sformatf("Independent memory differs addr=%h got=%h expected=%h",held_core.addr,o.response.rdata,expected_word)) return;
          end
          if(held_core.kind==MEM_SC&&o.response.sc_success!=expected_sc)begin `uvm_fatal("CPU05_RESERVATION","False SC outcome") return;end
          if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
          core_busy=0;bus_checks++;
        end
        3:begin
          got=o.retirement;fatal_id="CPU05_DIFF";
          if(got.insn[6:0]==7'h1b||got.insn[6:0]==7'h3b)word_events++;
          if(got.fp_write)fp_events++;
          if(mutation_mode==1&&!mutated&&got.rd_write&&(got.insn[6:0]==7'h1b||got.insn[6:0]==7'h3b))begin
            got.rd_data^=64'h8000000000000000;mutated=1;fatal_id="CPU05_WORD_EXT";
          end
          if(mutation_mode==2&&!mutated&&got.fp_write&&(got.insn[6:0]==7'h53||got.insn[6:0]==7'h43))begin
            got.fd_data^=1;mutated=1;fatal_id="CPU05_FP_ROUND";
          end
          error_text=model.check(got);
          if(error_text!="")begin `uvm_fatal(fatal_id,error_text) return;end
          compared_events++;
          if(got.trap)begin
            if(got.pc!=image_data.finish_pc||got.cause!=image_data.finish_cause)begin
              `uvm_fatal("CPU05_EARLY_TRAP","Unexpected terminal event") return;
            end
            completed_cases++;vif.done=1;
          end
        end
        4:if(o.request.kind==MEM_WRITE)begin
          for(int k=0;k<8;k++)if(o.request.wstrb[k]&&o.request.wdata[k*8+:8]!=model.memory.get8((o.request.addr&~64'd7)+64'(k)))begin
            `uvm_fatal("CPU05_WRITEBACK","Writeback differs from independently retired stores") return;
          end
        end
        default:begin `uvm_fatal("CPU05_MONITOR","Unknown observation kind") return;end
      endcase
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(completed_cases==0||compared_events==0||bus_checks==0)`uvm_error("CPU05_EMPTY","No completed checked execution")
      if(mutation_mode!=0)`uvm_error("CPU05_MUTATION_MISSED","Required checker corruption escaped detection")
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info("CPU05_CHECKED",$sformatf("completed_cases=%0d compared_events=%0d bus_checks=%0d reset_epochs=%0d word_events=%0d fp_events=%0d",completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events),UVM_LOW)
    endfunction
  endclass
  class cpu05_coverage extends uvm_subscriber#(cpu05_observation);
    `uvm_component_utils(cpu05_coverage)
    covergroup retire_cg with function sample(int category,bit compressed,bit trap,int bytes,bit sign_bit,bit fp_write,bit[4:0] flags);
      operation:coverpoint category {bins integer64={0};bins word={1};bins muldiv={2};bins memory={3};bins atomic={4};bins compressed_op={5};bins fp={6};bins csr={7};bins fence={8};bins control={9};bins trap_op={10};}
      length_kind:coverpoint compressed {bins full={0};bins half={1};}
      trap_kind:coverpoint trap {bins normal={0};bins exception={1};}
      memory_bytes:coverpoint bytes {bins no_bytes={0};bins byte_access={1};bins half_access={2};bins word_access={4};bins double_access={8};}
      result_sign:coverpoint sign_bit {bins positive={0};bins negative={1};}
      floating_write:coverpoint fp_write {bins integer_only={0};bins float_register={1};}
      floating_flags:coverpoint flags {bins exact={0};bins inexact={1};bins underflow={3};bins overflow={5};bins divide_zero={8};bins invalid={16};}
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);retire_cg=new();endfunction
    function void write(cpu05_observation t);
      int category;
      retire_t e;
      if(t.kind!=3)return;e=t.retirement;
      if(e.length==0)return;
      category=0;
      if(e.length==2)category=5;
      else case(e.insn[6:0])
        'h1b,'h3b:category=1;'h33:category=e.insn[31:25]==1 ? 2 : 0;
        'h03,'h23,'h07,'h27:category=3;'h2f:category=4;
        'h43,'h47,'h4b,'h4f,'h53:category=6;'h73:category=7;'h0f:category=8;
        'h63,'h67,'h6f:category=9;default:;
      endcase
      if(e.trap)category=10;
      retire_cg.sample(category,e.length==2,e.trap,$countones(e.mem_mask),e.rd_data[63],e.fp_write,e.fflags);
    endfunction
  endclass
  class cpu05_env extends uvm_env;
    `uvm_component_utils(cpu05_env)
    uvm_sequencer#(cpu05_program_item) sequencer;
    cpu05_driver driver;cpu05_monitor monitor;cpu05_scoreboard scoreboard;cpu05_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=uvm_sequencer#(cpu05_program_item)::type_id::create("sequencer",this);
      driver=cpu05_driver::type_id::create("driver",this);monitor=cpu05_monitor::type_id::create("monitor",this);
      scoreboard=cpu05_scoreboard::type_id::create("scoreboard",this);coverage=cpu05_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      driver.start_ap.connect(scoreboard.program_in);monitor.observed_ap.connect(scoreboard.observation_in);
      monitor.observed_ap.connect(coverage.analysis_export);
    endfunction
  endclass
  class cpu05_base_test extends uvm_test;
    `uvm_component_utils(cpu05_base_test)
    cpu05_env env;
    int scenario,count,mutation_mode;
    bit reset_work;
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);uvm_config_db#(int)::set(this,"env.scoreboard","mutation_mode",mutation_mode);
      env=cpu05_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu05_sequence seq;
      phase.raise_objection(this);seq=cpu05_sequence::type_id::create("sequence");
      seq.scenario=scenario;seq.count=count;seq.reset_work=reset_work;seq.start(env.sequencer);
      if(env.scoreboard.completed_cases!=count)`uvm_fatal("CPU05_COMPLETION","Missing checked program")
      phase.drop_objection(this);
    endtask
  endclass
  `define CPU05_TEST(NAME,SCENARIO,COUNT) \
    class NAME extends cpu05_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;count=COUNT;endfunction \
    endclass
  `CPU05_TEST(cpu05_smoke_test,0,2)
  `CPU05_TEST(cpu05_integer_test,1,4)
  `CPU05_TEST(cpu05_atomic_test,2,4)
  `CPU05_TEST(cpu05_compressed_test,3,4)
  `CPU05_TEST(cpu05_fp_test,4,5)
  `CPU05_TEST(cpu05_csr_test,5,4)
  `CPU05_TEST(cpu05_memory_test,6,4)
  `CPU05_TEST(cpu05_fault_test,7,6)
  `undef CPU05_TEST
  class cpu05_reset_test extends cpu05_base_test;
    `uvm_component_utils(cpu05_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=6;count=3;reset_work=1;endfunction
  endclass
  class cpu05_word_mutation_test extends cpu05_base_test;
    `uvm_component_utils(cpu05_word_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=1;count=1;mutation_mode=1;endfunction
  endclass
  class cpu05_fp_round_mutation_test extends cpu05_base_test;
    `uvm_component_utils(cpu05_fp_round_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=4;count=1;mutation_mode=2;endfunction
  endclass
endpackage
