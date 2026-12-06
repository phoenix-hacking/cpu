`timescale 1ns/1ps
// CPU4 extends the cached-core environment. The reference consumes the same
// external time/IRQ stimulus as the DUT, but computes CSR state, permissions,
// trap priority and return state independently on every architectural edge.
package cpu04_uvm_pkg;
  import uvm_pkg::*;
  import cpu01_pkg::*;
  import cpu03_ref_pkg::*;
  import cpu04_ref_pkg::*;
  import cpu03_uvm_pkg::*;
  import cpu04_pkg::*;
  import cpu01_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_state)

  class cpu04_state_item extends uvm_sequence_item;
    `uvm_object_utils(cpu04_state_item)
    csr_state_t value;
    function new(string name="cpu04_state_item");super.new(name);endfunction
  endclass
  class cpu04_state_monitor extends uvm_monitor;
    `uvm_component_utils(cpu04_state_monitor)
    virtual cpu04_state_if vif;
    uvm_analysis_port#(cpu04_state_item) ap;
    function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu04_state_if)::get(this,"","state_vif",vif)) `uvm_fatal("NO_VIF","Missing CPU4 architectural-state interface")
    endfunction
    task run_phase(uvm_phase phase);
      bit enabled;
      cpu04_state_item item;
      forever begin
        @(posedge vif.clk);enabled=vif.rst_n;
        #2;
        if(enabled && vif.rst_n)begin
          item=cpu04_state_item::type_id::create("state");item.value=vif.state;ap.write(item);
        end
      end
    endtask
  endclass
  class cpu04_scoreboard extends cpu03_scoreboard;
    `uvm_component_utils(cpu04_scoreboard)
    uvm_analysis_imp_state#(cpu04_state_item,cpu04_scoreboard) state_export;
    cpu04_reference privileged_reference;
    longint unsigned next_bus_identity[2],state_comparisons,interrupt_events,trap_events;
    function new(string name,uvm_component parent);super.new(name,parent);state_export=new("state_export",this);endfunction
    virtual function cpu03_reference make_reference();cpu04_reference result=new;return result;endfunction
    virtual function void write_cstart(cpu03_case item);
      super.write_cstart(item);
      if(!$cast(privileged_reference,reference)) `uvm_fatal("CPU04_REFERENCE","Factory failed to create privileged reference")
      next_bus_identity[0]=0;next_bus_identity[1]=0;
    endfunction
    virtual function void write_cclock(cpu03_clock_item item);
      if(active)privileged_reference.tick(item.timer,item.software_irq,item.timer_irq,item.external_irq);
    endfunction
    virtual function cpu01_retire_t predict(cpu03_retire_item item);
      if(item.interrupt_event)begin
        interrupt_events++;
        return privileged_reference.interrupt_event();
      end
      return super.predict(item);
    endfunction
    virtual function void write_cretire(cpu03_retire_item item);
      super.write_cretire(item);if(item.value.trap)trap_events++;
    endfunction
    virtual function bit store_is_cached(cpu01_retire_t item);
      bit [1:0] mode;
      mode=privileged_reference.arch.mstatus[17]?privileged_reference.arch.mstatus[12:11]:privileged_reference.arch.privilege;
      return item.mem_addr<65536 && privileged_reference.pmp_allow(item.mem_addr&32'hfffffff0,16,1,0,mode);
    endfunction
    function void write_state(cpu04_state_item item);
      if(!active)return;
      if(privileged_reference.arch!==item.value)
        `uvm_fatal("CPU04_STATE",$sformatf("pc=%08h expected=%p observed=%p",privileged_reference.pc,privileged_reference.arch,item.value))
      state_comparisons++;
    endfunction
    virtual function void authorize_ram_write(cpu03_bus_item item);
      // A small PMP region can force a legal demand to bypass the cache. Dirty
      // line writebacks still require a retired owner and exact byte values.
      bit [1:0] mode;
      mode=privileged_reference.arch.mstatus[17]?privileged_reference.arch.mstatus[12:11]:privileged_reference.arch.privilege;
      if(dirty_line[item.address>>4])super.authorize_ram_write(item);
      else if(!privileged_reference.pmp_allow(item.address,4,1,0,mode))
        `uvm_fatal("CPU04_DENIED_STORE","PMP-denied RAM demand reached the external port")
    endfunction
    virtual function void write_cbus(cpu03_bus_item item);
      int p;
      bit [1:0] mode;
      p=item.instruction?0:1;
      if(item.accepted)begin
        if(item.identity!=next_bus_identity[p])begin
          `uvm_fatal((item.write_access && item.address >= 32'h10000000 ? "CPU04_MMIO_OWNER" : "CPU04_BUS_OWNER"),"Duplicate or skipped external transaction identity")
          return;
        end
        next_bus_identity[p]++;
        if(item.write_access && item.address>=32'h10000000)begin
          mode=privileged_reference.arch.mstatus[17]?privileged_reference.arch.mstatus[12:11]:privileged_reference.arch.privilege;
          for(int lane=0;lane<4;lane++)if(item.strobes[lane] &&
              !privileged_reference.pmp_allow(item.address+32'(lane),1,1,0,mode))begin
            `uvm_fatal("CPU04_DENIED_STORE",$sformatf("Denied MMIO byte %08h reached the external port",item.address+32'(lane)))
            return;
          end
        end
      end
      super.write_cbus(item);
    endfunction
    virtual function void write_cdone(cpu03_case item);
      if(item.requirement==6 && privileged_reference.interrupt_traps==0) `uvm_fatal("CPU04_IRQ_VACUITY","IRQ scenario took no interrupt")
      if(item.requirement==4 && privileged_reference.pmp_denials[2]==0) `uvm_fatal("CPU04_PMP_VACUITY","PMP scenario denied no store")
      super.write_cdone(item);
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info("CPU04_PRIVILEGED",$sformatf("state_comparisons=%0d interrupt_events=%0d trap_events=%0d",state_comparisons,interrupt_events,trap_events),UVM_LOW)
    endfunction
  endclass
  class cpu04_driver extends cpu03_driver;
    `uvm_component_utils(cpu04_driver)
    int debug_phase,hold_cycles,stepped_events;
    bit stopped;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function cpu03_reference make_memory();cpu04_reference result=new;return result;endfunction
    virtual task reset_epoch(cpu03_case item);
      debug_phase=0;hold_cycles=0;stepped_events=0;stopped=0;super.reset_epoch(item);
    endtask
    virtual function void prepare_cycle(cpu03_case item,int unsigned cycles);
      vif.debug_resume=0;vif.debug_step=0;
      if(!item.debug_stress || stopped)return;
      case(debug_phase)
        0:if(cycles>=200)begin vif.debug_halt=1;debug_phase=1;end
        2:if(hold_cycles>=4)begin vif.debug_halt=0;vif.debug_step=1;debug_phase=3;end
        4:begin vif.debug_resume=1;debug_phase=5;end
        default:;
      endcase
    endfunction
    virtual function void observe_cycle(cpu03_case item);
      if(vif.retired.valid && !vif.retired.trap && vif.retired.pc==item.stop_pc)stopped=1;
      if(!item.debug_stress || stopped)return;
      case(debug_phase)
        1:if(vif.halted)begin debug_phase=2;hold_cycles=0;end
        2:begin
          if(vif.retired.valid) `uvm_fatal("CPU04_DEBUG","Retirement while debug halt is held")
          hold_cycles++;
        end
        3:begin
          if(vif.retired.valid)stepped_events++;
          if(vif.halted && !vif.debug_step)begin
            if(stepped_events!=1) `uvm_fatal("CPU04_DEBUG","Single step did not retire exactly one instruction")
            debug_phase=4;
          end
        end
        default:;
      endcase
    endfunction
    virtual function bit program_complete(cpu03_case item);
      if(stopped && super.program_complete(item))begin
        if(item.debug_stress && debug_phase!=5) `uvm_fatal("CPU04_DEBUG_VACUITY","Program ended before halt/step/resume completed")
        return 1;
      end
      return 0;
    endfunction
  endclass
  class cpu04_denied_store_monitor extends cpu03_bus_monitor;
    `uvm_component_utils(cpu04_denied_store_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu03_bus_item item);
      if(!corrupted && item.accepted && item.write_access && item.address==32'h10000004)begin
        item.address=32'h10000000;corrupted=1;
      end
    endfunction
  endclass
  class cpu04_duplicate_monitor extends cpu03_bus_monitor;
    `uvm_component_utils(cpu04_duplicate_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu03_bus_item item);
      if(!corrupted && item.accepted && item.write_access && item.address>=32'h10000000)begin
        corrupted=1;ap.write(item);
      end
    endfunction
  endclass
  class cpu04_coverage extends uvm_subscriber#(cpu04_state_item);
    `uvm_component_utils(cpu04_coverage)
    uvm_analysis_imp_cretire#(cpu03_retire_item,cpu04_coverage) retire_export;
    int mode,csr_form,cause;
    bit irq;
    covergroup state_cg;
      mode_cp:coverpoint mode {bins user={0};bins machine={3};illegal_bins unsupported={1,2};}
    endgroup
    covergroup instruction_cg;
      form_cp:coverpoint csr_form {bins forms[]={1,2,3,5,6,7};ignore_bins other={0};}
      trap_cp:coverpoint cause {bins sync[]={1,2,3,4,5,6,7,8,11};bins irq[]={35,39,43};ignore_bins ordinary={-1};}
      irq_cp:coverpoint irq;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);retire_export=new("retire_export",this);state_cg=new;instruction_cg=new;
    endfunction
    function void write(cpu04_state_item item);mode=int'(item.value.privilege);state_cg.sample();endfunction
    function void write_cretire(cpu03_retire_item item);
      csr_form=item.value.insn[6:0]==7'h73 && !item.value.trap?int'(item.value.insn[14:12]):0;
      irq=item.interrupt_event;cause=item.value.trap?int'(item.value.cause[4:0])+(irq?32:0):-1;
      instruction_cg.sample();
    endfunction
  endclass
  class cpu04_env extends cpu03_env;
    `uvm_component_utils(cpu04_env)
    cpu04_state_monitor state_monitor;
    cpu04_coverage privileged_coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      state_monitor=cpu04_state_monitor::type_id::create("state_monitor",this);
      privileged_coverage=cpu04_coverage::type_id::create("privileged_coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      cpu04_scoreboard protected_scoreboard;
      super.connect_phase(phase);
      if(!$cast(protected_scoreboard,scoreboard)) `uvm_fatal("CPU04_FACTORY","Wrong scoreboard type")
      state_monitor.ap.connect(protected_scoreboard.state_export);
      state_monitor.ap.connect(privileged_coverage.analysis_export);
      retire_monitor.ap.connect(privileged_coverage.retire_export);
    endfunction
  endclass

  class cpu04_sequence extends cpu03_sequence;
    `uvm_object_utils(cpu04_sequence)
    function new(string name="cpu04_sequence");super.new(name);endfunction
    function bit [31:0] csr(int number,int f3,int source,int rd);
      return {12'(number),5'(source),3'(f3),5'(rd),7'h73};
    endfunction
    function void end_program(cpu03_case item);
      item.emit(32'h0000100f);item.stop_pc=item.cursor;item.emit(32'h0000006f);item.flush_check=1;
    endfunction
    function void setup_handler(cpu03_case item,bit skip_exception=1);
      int saved;
      item.li(1,32'h180);item.emit(csr('h305,1,1,0));
      saved=item.cursor;item.cursor='h180;
      item.emit(csr('h342,2,0,20));item.emit(csr('h343,2,0,21));
      if(skip_exception)begin
        item.emit(csr('h341,2,0,22));item.emit(i_insn(4,22,0,22));item.emit(csr('h341,1,22,0));
      end else item.emit(csr('h304,1,0,0));
      item.emit(32'h30200073);item.cursor=saved;
    endfunction
    function void csr_program(cpu03_case item,int variant);
      setup_handler(item);item.half(16'h0085);
      item.li(1,item.operand);item.emit(csr('h340,1,1,2));
      item.emit(csr('h340,2,1,3));item.emit(csr('h340,3,1,4));
      item.emit(csr('h340,5,31,5));item.emit(csr('h340,6,2,6));item.emit(csr('h340,7,1,7));
      item.emit(csr('h340,2,0,8));item.emit(csr('h340,3,0,9));
      item.emit(csr('hc00,2,0,10));item.emit(csr('hc02,2,0,11));
      if(variant%2==0)begin item.emit(csr('hc00,1,0,12));item.emit(csr('h7ff,2,0,12));end
      item.li(10,32'h10000000);item.emit(s_insn(4,1,10,2));item.emit(i_insn(4,10,2,11,'h03));
      end_program(item);
    endfunction
    function void pmp_program(cpu03_case item,int variant);
      setup_handler(item);item.requirement=4;
      if(variant>=2)begin
        // U may execute the RAM image and read the protected device word,
        // but its store and its privileged CSR access must trap precisely.
        item.li(1,32'h04000000);item.emit(csr('h3b0,1,1,0));
        item.li(1,32'h00001fff);item.emit(csr('h3b1,1,1,0));
        item.li(1,32'h00001f91);item.emit(csr('h3a0,1,1,0));
        item.li(1,32'h100);item.emit(csr('h341,1,1,0));
        item.emit(csr('h300,1,0,0));item.emit(32'h30200073);
        item.cursor='h100;item.li(10,32'h10000000);item.li(1,item.operand);
        item.emit(s_insn(0,1,10,2));item.emit(i_insn(0,10,2,12,'h03));
        item.emit(csr('h340,2,0,13));item.emit(32'h00000073);
        end_program(item);return;
      end
      // Lock one read-only NA4 device word. M mode must obey a locked entry;
      // the adjacent word remains legal and exercises the denied-store negative.
      item.li(1,32'h04000000);item.emit(csr('h3b0,1,1,0));
      item.li(1,32'h91);item.emit(csr('h3a0,1,1,0));
      item.li(10,32'h10000000);item.li(1,item.operand);
      item.emit(s_insn(0,1,10,2));item.emit(s_insn(4,1,10,2));
      item.emit(i_insn(0,10,2,12,'h03));
      item.emit(csr('h3b0,1,0,0));item.emit(csr('h3a0,1,0,0));
      item.emit(csr('h3b0,2,0,13));item.emit(csr('h3a0,2,0,14));
      if(variant%2==1)item.emit(s_insn(1,1,10,0));
      end_program(item);
    endfunction
    function void interrupt_program(cpu03_case item,int variant);
      setup_handler(item,0);item.requirement=6;
      item.li(1,32'h888);item.emit(csr('h304,1,1,0));item.emit(csr('h300,6,8,0));
      item.emit(32'h10500073); // Real sleep until an independently driven IRQ.
      item.half(16'h0085);end_program(item);
      item.irq_software=variant%4==0 || variant%4==3;
      item.irq_timer=variant%4==1 || variant%4==3;
      item.irq_external=variant%4==2 || variant%4==3;
      item.irq_after_cycle=5000;item.irq_duration=1000;
    endfunction
    function void inherited_program(cpu03_case item,int variant);
      setup_handler(item);
      if(variant<26)begin
        compressed_family_body(item,variant);
        // The teaching exception handler advances four bytes. Pad C.EBREAK
        // so its return lands on the following full instruction.
        if(variant==22)item.half(16'h0001);
      end else begin
        if(variant==26)arithmetic(item,8);else cache_program(item,0);
        item.cursor-=8; // Replace the terminal CPU3 FENCE.I/ECALL with our stop.
      end
      end_program(item);
    endfunction
    function void synchronous_fault_program(cpu03_case item,int variant);
      int saved;
      // Recover to a known executable address. Incrementing a faulting fetch
      // PC could simply reaccess the same failing instruction-cache line.
      item.li(1,32'h180);item.emit(csr('h305,1,1,0));
      saved=item.cursor;item.cursor='h180;
      item.emit(csr('h342,2,0,20));item.emit(csr('h343,2,0,21));
      item.li(22,32'h100);item.emit(csr('h341,1,22,0));item.emit(32'h30200073);
      item.cursor=saved;item.li(10,32'h5000);item.li(11,32'h13579bdf);
      case(variant)
        0:begin
          item.li(5,32'h400);item.emit(i_insn(0,5,0,0,'h67));
          item.fetch_fault=1;item.fetch_fault_address=32'h400;
          item.fetch_fault_pc=32'h400;item.fetch_fault_tval=32'h400;
        end
        1:item.emit(i_insn(1,10,2,12,'h03));
        2:begin
          item.data_fault=1;item.data_fault_address=32'h5008;item.data_fault_pc=item.cursor;
          item.emit(i_insn(0,10,2,12,'h03));
        end
        3:item.emit(s_insn(1,11,10,2));
        4:item.emit(32'h00000073);
        default: `uvm_fatal("CPU04_FAULT_CASE","Unknown synchronous fault case")
      endcase
      item.cursor='h100;end_program(item);
    endfunction
    virtual task body();
      cpu03_case item;
      int count;
      count=scenario=="smoke"?2:scenario=="reset"?3:scenario=="csr"?37:4;
      for(int n=0;n<count;n++)begin
        item=cpu03_case::type_id::create($sformatf("cpu04_%s_%0d",scenario,n));
        start_item(item);if(!item.randomize()) `uvm_fatal("RANDOMIZE","CPU4 randomization failed")
        if(scenario=="csr" && n>=32)synchronous_fault_program(item,n-32);
        else if(scenario=="csr" && n>=4)inherited_program(item,n-4);
        else if(scenario=="pmp")pmp_program(item,n);
        else if(scenario=="interrupt")interrupt_program(item,n);
        else csr_program(item,n);
        if(scenario=="debug")item.debug_stress=1;
        if(scenario=="reset")begin item.reset_stress=1;item.reset_kind=n==0?1:4;item.d_response_delay=12;end
        finish_item(item);
      end
    endtask
  endclass
  class cpu04_base_test extends cpu03_base_test;
    `uvm_component_utils(cpu04_base_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu03_env::type_id::set_type_override(cpu04_env::get_type());
      cpu03_scoreboard::type_id::set_type_override(cpu04_scoreboard::get_type());
      cpu03_driver::type_id::set_type_override(cpu04_driver::get_type());
      cpu03_sequence::type_id::set_type_override(cpu04_sequence::get_type());
      super.build_phase(phase);
    endfunction
  endclass
  `define CPU04_TEST(NAME,SCENARIO) \
    class NAME extends cpu04_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;endfunction \
    endclass
  `CPU04_TEST(cpu04_smoke_test,"smoke")
  `CPU04_TEST(cpu04_csr_test,"csr")
  `CPU04_TEST(cpu04_pmp_test,"pmp")
  `CPU04_TEST(cpu04_interrupt_test,"interrupt")
  `CPU04_TEST(cpu04_debug_test,"debug")
  `CPU04_TEST(cpu04_reset_test,"reset")
  `undef CPU04_TEST
  class cpu04_mutation_test extends cpu04_base_test;
    `uvm_component_utils(cpu04_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu03_retire_monitor::type_id::set_type_override(cpu03_bad_length_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu04_denied_store_mutation_test extends cpu04_base_test;
    `uvm_component_utils(cpu04_denied_store_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario="pmp";endfunction
    function void build_phase(uvm_phase phase);
      cpu03_bus_monitor::type_id::set_type_override(cpu04_denied_store_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu04_duplicate_mmio_mutation_test extends cpu04_base_test;
    `uvm_component_utils(cpu04_duplicate_mmio_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu03_bus_monitor::type_id::set_type_override(cpu04_duplicate_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
endpackage
