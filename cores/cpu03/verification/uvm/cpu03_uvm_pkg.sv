`timescale 1ns/1ps
// Pin-driven UVM with independently authored ISA and physical-memory oracles.
// Architectural memory includes retired cached stores; physical memory changes
// only on successful external write responses. Keeping these states separate
// makes dirty eviction and FENCE.I observable rather than assumed coherent.
package cpu03_uvm_pkg;
  import uvm_pkg::*;
  import cpu01_pkg::*;
  import cpu03_pkg::*;
  import cpu03_ref_pkg::*;
  import cpu01_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_cstart)
  `uvm_analysis_imp_decl(_cdone)
  `uvm_analysis_imp_decl(_cretire)
  `uvm_analysis_imp_decl(_cbus)
  `uvm_analysis_imp_decl(_ccache)
  `uvm_analysis_imp_decl(_cclock)

  class cpu03_case extends uvm_sequence_item;
    `uvm_object_utils(cpu03_case)
    rand int unsigned i_request_delay,i_response_delay,d_request_delay,d_response_delay;
    rand bit [31:0] operand,operand2;
    constraint delays {
      i_request_delay inside {[0:3]};i_response_delay inside {[0:9]};
      d_request_delay inside {[0:7]};d_response_delay inside {[0:15]};
    }
    bit [7:0] image[65536];
    bit [7:0] final_memory[65536];
    bit [7:0] final_device[4096];
    int unsigned cursor,requirement=1,minimum_events=2;
    bit flush_check,fetch_fault,data_fault,data_fault_write,reset_stress;
    bit [31:0] fetch_fault_address,data_fault_address;
    bit [31:0] fetch_fault_pc=32'hffffffff,data_fault_pc=32'hffffffff;
    bit [31:0] fetch_fault_tval=32'hffffffff,stop_pc=32'hffffffff;
    int unsigned reset_kind;
    // CPU4-only stimulus, driven from the test rather than inferred from DUT CSR values.
    bit irq_software,irq_timer,irq_external,debug_stress;
    int unsigned irq_after_cycle=0,irq_duration=0;
    function new(string name="cpu03_case");super.new(name);endfunction
    function void word_at(int unsigned a,bit [31:0] v);
      if(a>65532) `uvm_fatal("IMAGE_RANGE","Program exceeds RAM")
      for(int b=0;b<4;b++) image[a+32'(b)]=v[b*8+:8];
    endfunction
    function void emit(bit [31:0] v);word_at(cursor,v);cursor+=4;endfunction
    function void half(bit [15:0] v);
      if(cursor>65534) `uvm_fatal("IMAGE_RANGE","Program exceeds RAM")
      image[cursor]=v[7:0];image[cursor+1]=v[15:8];cursor+=2;
    endfunction
    function void li(int rd,bit [31:0] value);
      bit [31:0] high;
      high=(value+32'h800)&32'hfffff000;
      emit(high|(32'(rd)<<7)|32'h37);
      emit(i_insn(int'(value[11:0]),rd,0,rd));
    endfunction
    function void finish_program();emit(32'h0000100f);emit(32'h00000073);flush_check=1;endfunction
  endclass

  class cpu03_retire_item extends uvm_sequence_item;
    `uvm_object_utils(cpu03_retire_item)
    cpu01_retire_t value;
    bit interrupt_event;
    function new(string name="cpu03_retire_item");super.new(name);endfunction
  endclass
  class cpu03_bus_item extends uvm_sequence_item;
    `uvm_object_utils(cpu03_bus_item)
    bit instruction,accepted,write_access,error;
    bit [31:0] address,write_data,read_data;
    bit [3:0] strobes;
    longint unsigned identity;
    int unsigned request_wait,response_wait;
    function new(string name="cpu03_bus_item");super.new(name);endfunction
  endclass
  class cpu03_cache_item extends uvm_sequence_item;
    `uvm_object_utils(cpu03_cache_item)
    bit instruction;
    cache_debug_t value;
    function new(string name="cpu03_cache_item");super.new(name);endfunction
  endclass
  class cpu03_clock_item extends uvm_sequence_item;
    `uvm_object_utils(cpu03_clock_item)
    bit [63:0] timer;
    bit software_irq,timer_irq,external_irq;
    priv_req_t control;
    cpu03_debug_t debug_state;
    function new(string name="cpu03_clock_item");super.new(name);endfunction
  endclass
  class cpu03_sequencer extends uvm_sequencer#(cpu03_case);
    `uvm_component_utils(cpu03_sequencer)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
  endclass

  class cpu03_bus_monitor extends uvm_monitor;
    `uvm_component_utils(cpu03_bus_monitor)
    virtual cpu03_uvm_if vif;
    uvm_analysis_port#(cpu03_bus_item) ap;
    uvm_analysis_imp_cdone#(cpu03_case,cpu03_bus_monitor) done_export;
    cpu03_bus_item pending[2];
    longint unsigned accepted[2],responded[2],canceled[2],at_cycle[2],cycle,next_identity[2];
    int unsigned wait_cycles[2];
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);done_export=new("done_export",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu03_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("NO_VIF","Missing cached-core interface")
    endfunction
    virtual function void transform(cpu03_bus_item item);endfunction
    function void check_quiescent();
      for(int p=0;p<2;p++) if(pending[p]!=null || accepted[p]!=responded[p]+canceled[p])
        `uvm_fatal("CACHE_BUS_ACCOUNTING",$sformatf("port=%0d accepted=%0d responded=%0d canceled=%0d",p,accepted[p],responded[p],canceled[p]))
    endfunction
    function void write_cdone(cpu03_case item);check_quiescent();endfunction
    function void check_phase(uvm_phase phase);super.check_phase(phase);check_quiescent();endfunction
    task run_phase(uvm_phase phase);
      bit req_valid,req_ready,rsp_valid,rsp_ready;
      cpu03_bus_item item;
      forever begin
        @(posedge vif.clk);cycle++;
        if(!vif.rst_n) begin
          for(int p=0;p<2;p++) begin
            if(pending[p]!=null)canceled[p]++;
            pending[p]=null;wait_cycles[p]=0;next_identity[p]=0;
          end
        end else begin
          // Same ordering as the external memory contract: complete both old
          // responses before accepting either new request on this edge.
          for(int p=0;p<2;p++) begin
            rsp_valid=p==0?vif.i_rsp_valid:vif.d_rsp_valid;
            rsp_ready=p==0?vif.i_rsp_ready:vif.d_rsp_ready;
            if(rsp_valid && rsp_ready) begin
              if(pending[p]==null || at_cycle[p]==cycle) `uvm_fatal("CACHE_BUS_CREDIT","Response has no older owner")
              item=pending[p];item.accepted=0;
              item.error=p==0?vif.i_rsp_error:vif.d_rsp_error;
              item.read_data=p==0?vif.i_rsp_rdata:vif.d_rsp_rdata;
              item.response_wait=int'(cycle-at_cycle[p]);
              transform(item);ap.write(item);responded[p]++;pending[p]=null;
            end
          end
          for(int p=0;p<2;p++) begin
            req_valid=p==0?vif.i_req_valid:vif.d_req_valid;
            req_ready=p==0?vif.i_req_ready:vif.d_req_ready;
            if(req_valid && !req_ready) wait_cycles[p]++;
            if(req_valid && req_ready) begin
              if(pending[p]!=null) `uvm_fatal("CACHE_BUS_CREDIT","Channel accepted two outstanding owners")
              item=cpu03_bus_item::type_id::create("request");item.accepted=1;
              item.instruction=p==0;item.address=p==0?vif.i_req_addr:vif.d_req_addr;
              item.write_access=p==1 && vif.d_req_write;
              item.write_data=p==0?0:vif.d_req_wdata;item.strobes=p==0?0:vif.d_req_wstrb;
              item.identity=next_identity[p]++;item.request_wait=wait_cycles[p];wait_cycles[p]=0;
              pending[p]=item;at_cycle[p]=cycle;accepted[p]++;
              transform(item);ap.write(item);
            end
          end
        end
      end
    endtask
    function void report_phase(uvm_phase phase);
      `uvm_info("CACHE_BUS_ACCOUNTED",$sformatf("I=%0d/%0d canceled=%0d D=%0d/%0d canceled=%0d",accepted[0],responded[0],canceled[0],accepted[1],responded[1],canceled[1]),UVM_LOW)
    endfunction
  endclass

  class cpu03_retire_monitor extends uvm_monitor;
    `uvm_component_utils(cpu03_retire_monitor)
    virtual cpu03_uvm_if vif;
    uvm_analysis_port#(cpu03_retire_item) ap;
    uvm_analysis_port#(cpu03_clock_item) clock_ap;
    function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);clock_ap=new("clock_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu03_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("NO_VIF","Missing cached-core interface")
    endfunction
    virtual function void transform(cpu03_retire_item item);endfunction
    task run_phase(uvm_phase phase);
      cpu03_clock_item tick;
      cpu03_retire_item item;
      bit was_reset,interrupt_taken;
      forever begin
        @(posedge vif.clk);was_reset=!vif.rst_n;
        interrupt_taken=vif.control.trap_valid && vif.control.trap_interrupt;
        if(!was_reset) begin
          tick=cpu03_clock_item::type_id::create("tick");tick.timer=vif.timer;
          tick.software_irq=vif.irq_software;tick.timer_irq=vif.irq_timer;tick.external_irq=vif.irq_external;
          tick.control=vif.control;tick.debug_state=vif.debug_state;clock_ap.write(tick);
        end
        #1;
        if(!was_reset && vif.rst_n && vif.retired.valid) begin
          item=cpu03_retire_item::type_id::create("retirement");item.value=vif.retired;
          item.interrupt_event=interrupt_taken;transform(item);ap.write(item);
        end
      end
    endtask
  endclass
  class cpu03_bad_length_monitor extends cpu03_retire_monitor;
    `uvm_component_utils(cpu03_bad_length_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu03_retire_item item);
      if(!corrupted && !item.value.trap && item.value.insn[1:0]!=3) begin
        item.value.next_pc+=2;corrupted=1;
      end
    endfunction
  endclass
  class cpu03_cache_monitor extends uvm_monitor;
    `uvm_component_utils(cpu03_cache_monitor)
    virtual cpu03_uvm_if vif;
    uvm_analysis_port#(cpu03_cache_item) ap;
    function new(string name,uvm_component parent);super.new(name,parent);ap=new("ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu03_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("NO_VIF","Missing cached-core interface")
    endfunction
    virtual function void transform(cpu03_cache_item item);endfunction
    task run_phase(uvm_phase phase);
      cache_debug_t sampled[2];
      bit enabled;
      cpu03_cache_item item;
      forever begin
        @(posedge vif.clk);enabled=vif.rst_n;
        sampled[0]=vif.debug_state.icache;sampled[1]=vif.debug_state.dcache;
        // Bus response analysis completes before the install event consumes it.
        #2;
        if(enabled && vif.rst_n) for(int p=0;p<2;p++)
          if(sampled[p].miss || sampled[p].hit || sampled[p].install || sampled[p].invalidate) begin
            item=cpu03_cache_item::type_id::create("cache_event");
            item.instruction=p==0;item.value=sampled[p];transform(item);ap.write(item);
          end
      end
    endtask
  endclass
  class cpu03_stale_install_monitor extends cpu03_cache_monitor;
    `uvm_component_utils(cpu03_stale_install_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu03_cache_item item);
      if(!corrupted && item.instruction && item.value.install && item.value.generation!=0) begin
        item.value.owner_generation=item.value.generation-1;corrupted=1;
      end
    endfunction
  endclass

  class cpu03_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(cpu03_scoreboard)
    virtual cpu03_uvm_if vif;
    uvm_analysis_imp_cstart#(cpu03_case,cpu03_scoreboard) start_export;
    uvm_analysis_imp_cdone#(cpu03_case,cpu03_scoreboard) done_export;
    uvm_analysis_imp_cretire#(cpu03_retire_item,cpu03_scoreboard) retire_export;
    uvm_analysis_imp_cbus#(cpu03_bus_item,cpu03_scoreboard) bus_export;
    uvm_analysis_imp_ccache#(cpu03_cache_item,cpu03_scoreboard) cache_export;
    uvm_analysis_imp_cclock#(cpu03_clock_item,cpu03_scoreboard) clock_export;
    cpu03_reference reference,physical;
    cpu03_case current;
    bit active,stop_seen;
    bit [31:0] expected_read[2],fill_base[2];
    bit [3:0] fill_beats[2];
    bit filling[2];
    bit [63:0] epoch[2];
    bit dirty_line[4096];
    bit [3:0] writeback_beats[4096];
    longint unsigned case_device_writes,retired_device_writes;
    longint unsigned events,case_events,epochs,completed_cases,cache_installs,writebacks,device_writes;
    longint unsigned op_counts[40],m_counts[8],c_counts[26];
    string prefix="CPU03";
    function new(string name,uvm_component parent);
      super.new(name,parent);
      start_export=new("start_export",this);done_export=new("done_export",this);
      retire_export=new("retire_export",this);bus_export=new("bus_export",this);
      cache_export=new("cache_export",this);clock_export=new("clock_export",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu03_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("NO_VIF","Missing cached-core interface")
      if(vif.privileged)prefix="CPU04";
    endfunction
    virtual function cpu03_reference make_reference();cpu03_reference result=new;return result;endfunction
    virtual function void write_cstart(cpu03_case item);
      current=item;reference=make_reference();physical=make_reference();
      foreach(item.image[a]) begin reference.put_byte(32'(a),item.image[a]);physical.put_byte(32'(a),item.image[a]);end
      active=1;case_events=0;epochs++;stop_seen=0;
      for(int p=0;p<2;p++) begin epoch[p]=0;fill_beats[p]=0;filling[p]=0;end
      foreach(dirty_line[i])begin dirty_line[i]=0;writeback_beats[i]=0;end
      case_device_writes=0;retired_device_writes=0;
    endfunction
    virtual function void write_cclock(cpu03_clock_item item);endfunction
    virtual function cpu01_retire_t predict(cpu03_retire_item item);
      return reference.step(reference.pc==current.fetch_fault_pc,
                            reference.pc==current.data_fault_pc,current.fetch_fault_tval);
    endfunction
    virtual function bit store_is_cached(cpu01_retire_t item);
      return item.mem_addr<65536;
    endfunction
    virtual function void write_cretire(cpu03_retire_item item);
      cpu01_retire_t expected;
      if(!active) `uvm_fatal({prefix,"_DIFF"},"Retirement outside an active program epoch")
      expected=predict(item);
      if(expected!==item.value)
        `uvm_fatal({prefix,"_DIFF"},$sformatf("%s event=%0d expected=%p observed=%p",current.get_name(),case_events,expected,item.value))
      events++;case_events++;
      if(|expected.mem_wmask)begin
        if(store_is_cached(expected))dirty_line[expected.mem_addr>>4]=1;
        else if(expected.mem_addr>=32'h10000000)retired_device_writes++;
      end
      if(expected.pc==current.stop_pc && !expected.trap)stop_seen=1;
    endfunction
    virtual function void authorize_ram_write(cpu03_bus_item item);
      if(!dirty_line[item.address>>4] || item.strobes!=4'hf || item.write_data!==reference.get_word(item.address))
        `uvm_fatal({prefix,"_WRITEBACK_OWNER"},$sformatf("address=%08h dirty=%0b expected=%08h data=%08h mask=%b",item.address,dirty_line[item.address>>4],reference.get_word(item.address),item.write_data,item.strobes))
    endfunction
    virtual function void write_cbus(cpu03_bus_item item);
      int p;
      bit [31:0] value;
      if(!active) `uvm_fatal({prefix,"_BUS_OWNER"},"Bus transaction outside a program epoch")
      p=item.instruction?0:1;
      if(item.accepted) begin
        if(item.write_access && item.address<65536)authorize_ram_write(item);
        expected_read[p]=physical.get_word(item.address);
      end else if(item.error) begin
        filling[p]=0;
      end else begin
        if(item.write_access) begin
          value=physical.get_word(item.address);
          for(int b=0;b<4;b++) if(item.strobes[b]) value[b*8+:8]=item.write_data[b*8+:8];
          physical.put_word(item.address,value);
          if(item.address>=32'h10000000)begin device_writes++;case_device_writes++;end
          else begin
            writebacks++;writeback_beats[item.address>>4][item.address[3:2]]=1;
            if(writeback_beats[item.address>>4]==4'b1111)begin dirty_line[item.address>>4]=0;writeback_beats[item.address>>4]=0;end
          end
        end else begin
          if(item.read_data!==expected_read[p])
            `uvm_fatal({prefix,"_BUS_DATA"},$sformatf("address=%08h expected=%08h observed=%08h",item.address,expected_read[p],item.read_data))
          if(filling[p] && (item.address&32'hfffffff0)==fill_base[p])
            fill_beats[p][item.address[3:2]]=1;
        end
      end
    endfunction
    virtual function void write_ccache(cpu03_cache_item item);
      int p;
      p=item.instruction?0:1;
      if(!active)return;
      if(item.value.invalidate) begin
        if(filling[p]) `uvm_fatal({prefix,"_REFILL_OWNER"},"Invalidation accepted while refill owner is outstanding")
        epoch[p]++;
      end
      if(item.value.miss) begin
        filling[p]=1;fill_base[p]=item.value.owner_addr&32'hfffffff0;fill_beats[p]=0;
      end
      if(item.value.install) begin
        if(!filling[p] || fill_beats[p]!=4'b1111 || item.value.owner_generation!=epoch[p])
          `uvm_fatal({prefix,"_REFILL_OWNER"},$sformatf("port=%0d fill=%0b beats=%b epoch=%0d owner=%0d",p,filling[p],fill_beats[p],epoch[p],item.value.owner_generation))
        filling[p]=0;cache_installs++;
      end
    endfunction
    virtual function void write_cdone(cpu03_case item);
      if(!active || case_events<item.minimum_events || (!vif.privileged && !reference.halted) || (vif.privileged && !stop_seen))
        `uvm_fatal({prefix,"_INCOMPLETE"},$sformatf("%s events=%0d terminal=%0b stop=%0b",item.get_name(),case_events,reference.halted,stop_seen))
      if(case_device_writes!=retired_device_writes)
        `uvm_fatal({prefix,"_MMIO_OWNER"},$sformatf("external effects=%0d retired stores=%0d",case_device_writes,retired_device_writes))
      if(item.flush_check) begin
        foreach(item.final_memory[a]) if(reference.get_byte(32'(a))!==item.final_memory[a])
          `uvm_fatal({prefix,"_MEMORY"},$sformatf("FENCE.I failed to publish RAM byte %08h",a))
        foreach(item.final_device[a]) if(reference.get_byte(32'h10000000+32'(a))!==item.final_device[a])
          `uvm_fatal({prefix,"_MEMORY"},$sformatf("Device byte mismatch %08h",32'h10000000+32'(a)))
      end
      foreach(op_counts[i])op_counts[i]+=reference.op_hits[i];
      foreach(m_counts[i])m_counts[i]+=reference.m_hits[i];
      foreach(c_counts[i])c_counts[i]+=reference.compressed_hits[i];
      completed_cases++;active=0;
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(active || completed_cases==0 || events==0) `uvm_fatal({prefix,"_INCOMPLETE"},"No complete checked programs")
    endfunction
    function void report_phase(uvm_phase phase);
      int ops,ms,cs;
      ops=0;ms=0;cs=0;
      foreach(op_counts[i])if(op_counts[i]!=0)ops++;
      foreach(m_counts[i])if(m_counts[i]!=0)ms++;
      foreach(c_counts[i])if(c_counts[i]!=0)cs++;
      `uvm_info({prefix,"_CHECKED"},$sformatf("completed_cases=%0d epochs=%0d compared_events=%0d base_operations=%0d/40 m_operations=%0d/8 compressed_families=%0d/26",completed_cases,epochs,events,ops,ms,cs),UVM_LOW)
      `uvm_info({prefix,"_OWNERSHIP"},$sformatf("cache_installs=%0d writeback_words=%0d uncached_write_words=%0d",cache_installs,writebacks,device_writes),UVM_LOW)
    endfunction
  endclass

  class cpu03_coverage extends uvm_subscriber#(cpu03_retire_item);
    `uvm_component_utils(cpu03_coverage)
    uvm_analysis_imp_cbus#(cpu03_bus_item,cpu03_coverage) bus_export;
    uvm_analysis_imp_ccache#(cpu03_cache_item,cpu03_coverage) cache_export;
    int operation,compressed_family,m_function,cache_kind,channel,delay_bucket,lane;
    bit trapped,compressed,mem_write,has_instruction;
    covergroup retire_cg;
      operation_cp:coverpoint operation iff(has_instruction) {bins base[]={[0:127]};ignore_bins unused[]={[0:2],[4:14],[16:18],[20:22],[24:34],[36:50],[52:54],[56:98],[100:102],[104:110],[112:114],[116:127]};}
      compressed_cp:coverpoint compressed iff(has_instruction);
      compressed_family_cp:coverpoint compressed_family iff(has_instruction) {bins family[]={[0:25]};ignore_bins other={-1};}
      m_function_cp:coverpoint m_function {bins operations[]={[0:7]};ignore_bins other={-1};}
      trap_cp:coverpoint trapped;
      lane_cp:coverpoint lane {bins byte_lane[]={[0:3]};ignore_bins no_memory={-1};}
    endgroup
    covergroup bus_cg;
      channel_cp:coverpoint channel {bins instruction={0};bins data={1};}
      delay_cp:coverpoint delay_bucket {bins immediate={0};bins short_wait={1};bins long_wait={2};}
      write_cp:coverpoint mem_write;
      bus_delay_cross:cross channel_cp,delay_cp;
    endgroup
    covergroup cache_cg;
      kind_cp:coverpoint cache_kind {bins hit={0};bins miss={1};bins install={2};bins invalidate={3};}
      channel_cp:coverpoint channel {bins instruction={0};bins data={1};}
      cache_action_cross:cross kind_cp,channel_cp;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);bus_export=new("bus_export",this);cache_export=new("cache_export",this);
      retire_cg=new;bus_cg=new;cache_cg=new;
    endfunction
    function void write(cpu03_retire_item item);
      bit legal;
      bit [31:0] normalized;
      operation=int'(item.value.insn[6:0]);compressed=item.value.insn[1:0]!=3;
      compressed_family=-1;normalized=item.value.insn;
      has_instruction=!item.interrupt_event && !(item.value.trap && item.value.cause==1 && item.value.insn==0);
      if(compressed)begin
        normalized=ref_expand16(item.value.insn[15:0],legal,compressed_family);
        if(!legal)begin compressed_family=-1;normalized=0;end
      end
      operation=int'(normalized[6:0]);trapped=item.value.trap;
      m_function=has_instruction && !trapped && normalized[6:0]==7'h33 && normalized[31:25]==1 ? int'(normalized[14:12]) : -1;
      lane=(|item.value.mem_rmask || |item.value.mem_wmask)?int'(item.value.mem_addr[1:0]):-1;
      retire_cg.sample();
    endfunction
    function void write_cbus(cpu03_bus_item item);
      if(item.accepted)return;
      channel=item.instruction?0:1;mem_write=item.write_access;
      delay_bucket=item.request_wait+item.response_wait<=1?0:(item.request_wait+item.response_wait<=8?1:2);
      bus_cg.sample();
    endfunction
    function void write_ccache(cpu03_cache_item item);
      channel=item.instruction?0:1;
      if(item.value.hit)begin cache_kind=0;cache_cg.sample();end
      if(item.value.miss)begin cache_kind=1;cache_cg.sample();end
      if(item.value.install)begin cache_kind=2;cache_cg.sample();end
      if(item.value.invalidate)begin cache_kind=3;cache_cg.sample();end
    endfunction
  endclass

  class cpu03_driver extends uvm_driver#(cpu03_case);
    `uvm_component_utils(cpu03_driver)
    virtual cpu03_uvm_if vif;
    uvm_analysis_port#(cpu03_case) start_ap,done_ap;
    cpu03_reference memory;
    bit pending[2],response_error[2],write_access[2];
    bit [31:0] address[2],write_data[2],response_data[2];
    bit [3:0] strobes[2];
    int unsigned response_delay[2],request_delay[2];
    function new(string name,uvm_component parent);super.new(name,parent);start_ap=new("start_ap",this);done_ap=new("done_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu03_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("NO_VIF","Missing cached-core interface")
    endfunction
    virtual function cpu03_reference make_memory();cpu03_reference result=new;return result;endfunction
    virtual task reset_epoch(cpu03_case item);
      @(negedge vif.clk);vif.rst_n=0;vif.i_req_ready=0;vif.d_req_ready=0;
      vif.i_rsp_valid=0;vif.d_rsp_valid=0;vif.timer=0;
      vif.debug_halt=0;vif.debug_resume=0;vif.debug_step=0;
      vif.irq_software=0;vif.irq_timer=0;vif.irq_external=0;
      for(int p=0;p<2;p++)begin pending[p]=0;response_delay[p]=0;request_delay[p]=0;end
      repeat(3)@(posedge vif.clk);
      @(negedge vif.clk);
      memory=make_memory();foreach(item.image[a])memory.put_byte(32'(a),item.image[a]);
      start_ap.write(item);vif.rst_n=1;
    endtask
    virtual function void prepare_cycle(cpu03_case item,int unsigned cycles);endfunction
    virtual function void observe_cycle(cpu03_case item);endfunction
    virtual function bit program_complete(cpu03_case item);
      return vif.halted && !pending[0] && !pending[1];
    endfunction
    function bit reset_trigger(cpu03_case item);
      case(item.reset_kind)
        0:return vif.debug_state.m_busy;
        1:return vif.debug_state.icache.refill;
        2:return vif.debug_state.dcache.refill;
        3:return vif.debug_state.dcache.writeback;
        default:return vif.debug_state.maintenance;
      endcase
    endfunction
    virtual task drive_case(cpu03_case item);
      int unsigned cycles;
      bit reset_done,complete;
      bit [31:0] value;
      reset_epoch(item);cycles=0;reset_done=0;complete=0;
      while(!complete)begin
        @(negedge vif.clk);cycles++;
        if(cycles>150000) `uvm_fatal("CACHE_WATCHDOG",$sformatf("%s timed out pc=%08h",item.get_name(),vif.debug_state.pipe.wb_pc))
        if(item.reset_stress && !reset_done && reset_trigger(item))begin
          reset_done=1;reset_epoch(item);cycles=0;
        end
        prepare_cycle(item,cycles);
        vif.timer++;
        vif.irq_software=item.irq_software && cycles>=item.irq_after_cycle && cycles<item.irq_after_cycle+item.irq_duration;
        vif.irq_timer=item.irq_timer && cycles>=item.irq_after_cycle && cycles<item.irq_after_cycle+item.irq_duration;
        vif.irq_external=item.irq_external && cycles>=item.irq_after_cycle && cycles<item.irq_after_cycle+item.irq_duration;
        for(int p=0;p<2;p++)if(pending[p] && response_delay[p]!=0)response_delay[p]--;
        vif.i_rsp_valid=pending[0] && response_delay[0]==0;vif.i_rsp_rdata=response_data[0];vif.i_rsp_error=response_error[0];
        vif.d_rsp_valid=pending[1] && response_delay[1]==0;vif.d_rsp_rdata=response_data[1];vif.d_rsp_error=response_error[1];
        #1;
        for(int p=0;p<2;p++)if(request_delay[p]!=0)request_delay[p]--;
        vif.i_req_ready=(!pending[0] || (vif.i_rsp_valid && vif.i_rsp_ready)) && request_delay[0]==0;
        vif.d_req_ready=(!pending[1] || (vif.d_rsp_valid && vif.d_rsp_ready)) && request_delay[1]==0;
        @(posedge vif.clk);
        for(int p=0;p<2;p++)if((p==0?vif.i_rsp_valid && vif.i_rsp_ready:vif.d_rsp_valid && vif.d_rsp_ready))begin
          if(!pending[p]) `uvm_fatal("DRIVER_OWNER","Memory driver lost response owner")
          if(write_access[p] && !response_error[p])begin
            value=memory.get_word(address[p]);
            for(int b=0;b<4;b++)if(strobes[p][b])value[b*8+:8]=write_data[p][b*8+:8];
            memory.put_word(address[p],value);
          end
          pending[p]=0;
        end
        for(int p=0;p<2;p++)if((p==0?vif.i_req_valid && vif.i_req_ready:vif.d_req_valid && vif.d_req_ready))begin
          if(pending[p]) `uvm_fatal("DRIVER_OWNER","Second request exceeded memory credit")
          pending[p]=1;address[p]=p==0?vif.i_req_addr:vif.d_req_addr;
          write_access[p]=p==1 && vif.d_req_write;write_data[p]=p==0?0:vif.d_req_wdata;strobes[p]=p==0?0:vif.d_req_wstrb;
          response_data[p]=memory.get_word(address[p]);
          response_error[p]=!memory.address_valid(address[p],4) ||
            (p==0 && item.fetch_fault && address[p]==item.fetch_fault_address) ||
            (p==1 && item.data_fault && address[p]==item.data_fault_address && write_access[p]==item.data_fault_write);
          response_delay[p]=1+(p==0?item.i_response_delay:item.d_response_delay);
          request_delay[p]=p==0?item.i_request_delay:item.d_request_delay;
        end
        #3;
        if(vif.privileged && vif.retired.valid && !vif.retired.trap && vif.retired.pc==item.stop_pc)vif.debug_halt=1;
        observe_cycle(item);
        if(program_complete(item))complete=1;
      end
      if(item.reset_stress && !reset_done) `uvm_fatal("RESET_VACUITY","Requested reset state was never reached")
      foreach(item.final_memory[a])item.final_memory[a]=memory.get_byte(32'(a));
      foreach(item.final_device[a])item.final_device[a]=memory.get_byte(32'h10000000+32'(a));
      done_ap.write(item);
      @(negedge vif.clk);vif.rst_n=0;vif.i_req_ready=0;vif.d_req_ready=0;vif.i_rsp_valid=0;vif.d_rsp_valid=0;
    endtask
    task run_phase(uvm_phase phase);
      cpu03_case item;
      forever begin seq_item_port.get_next_item(item);drive_case(item);seq_item_port.item_done();end
    endtask
  endclass

  class cpu03_env extends uvm_env;
    `uvm_component_utils(cpu03_env)
    cpu03_sequencer sequencer;
    cpu03_driver driver;
    cpu03_retire_monitor retire_monitor;
    cpu03_bus_monitor bus_monitor;
    cpu03_cache_monitor cache_monitor;
    cpu03_scoreboard scoreboard;
    cpu03_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=cpu03_sequencer::type_id::create("sequencer",this);
      driver=cpu03_driver::type_id::create("driver",this);
      retire_monitor=cpu03_retire_monitor::type_id::create("retire_monitor",this);
      bus_monitor=cpu03_bus_monitor::type_id::create("bus_monitor",this);
      cache_monitor=cpu03_cache_monitor::type_id::create("cache_monitor",this);
      scoreboard=cpu03_scoreboard::type_id::create("scoreboard",this);
      coverage=cpu03_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      driver.start_ap.connect(scoreboard.start_export);driver.done_ap.connect(scoreboard.done_export);
      driver.done_ap.connect(bus_monitor.done_export);
      retire_monitor.ap.connect(scoreboard.retire_export);retire_monitor.ap.connect(coverage.analysis_export);
      retire_monitor.clock_ap.connect(scoreboard.clock_export);
      bus_monitor.ap.connect(scoreboard.bus_export);bus_monitor.ap.connect(coverage.bus_export);
      cache_monitor.ap.connect(scoreboard.cache_export);cache_monitor.ap.connect(coverage.cache_export);
    endfunction
  endclass

  class cpu03_sequence extends uvm_sequence#(cpu03_case);
    `uvm_object_utils(cpu03_sequence)
    string scenario="smoke";
    function new(string name="cpu03_sequence");super.new(name);endfunction
    function void arithmetic(cpu03_case item,int n);
      item.half(16'h0085); // C.ADDI x1,1: also activates the length-negative oracle.
      item.li(2,scenario=="random"?item.operand:32'h80000000);item.li(3,scenario=="random"?item.operand2:32'hffffffff);item.li(10,32'h4000);
      item.emit(32'h00001e97); // AUIPC x29,1, independently checked at this PC.
      item.emit(b_insn(8,0,0,0));item.emit(32'hffffffff);
      for(int k=0;k<n;k++)begin
        item.emit(r_insn(1,3,2,k%8,4+k%5));
        item.emit(i_insn(k*13,1,k%4==0?4:0,1));
        item.emit(s_insn((k%8)*4,4+k%5,10,2));
        item.emit(i_insn((k%8)*4,10,2,11,'h03));
      end
      item.finish_program();
    endfunction
    function void cache_program(cpu03_case item,int variant);
      item.li(10,32'h4000);item.li(11,32'h4400);item.li(1,item.operand);
      for(int k=0;k<4;k++)begin
        item.emit(s_insn(k*4,1,10,2));item.emit(i_insn(1,1,0,1));
      end
      for(int k=0;k<4;k++)item.emit(s_insn(k,1,10,0));
      item.emit(s_insn(6,1,10,1));item.emit(i_insn(0,11,2,12,'h03));
      for(int k=0;k<4;k++)item.emit(i_insn(k*4,10,2,12+k,'h03));
      if(variant!=0)begin
        item.li(20,32'h10000000);item.emit(s_insn(0,1,20,2));
        item.emit(s_insn(3,1,20,0));item.emit(i_insn(0,20,2,21,'h03));
      end
      item.finish_program();
    endfunction
    function void compressed_program(cpu03_case item,int variant);
      item.li(2,32'h4800);item.li(8,32'h4000);item.li(9,32'h80000001);
      item.half(16'h0001);item.half(16'h0085);item.half(16'h4105);
      // Useful independent integer-C families, with constrained reserved bits.
      for(int k=0;k<32;k++)begin
        case((k+variant)%9)
          0:item.half(16'h0485); // ADDI x9,1
          1:item.half(16'h8485); // SRAI x9,1
          2:item.half(16'h8085); // SRLI x9,1
          3:item.half(16'h9881); // ANDI x9,-32
          4:item.half(16'h8c25); // XOR x8,x9
          5:item.half(16'h8c45); // OR x8,x9
          6:item.half(16'h0492); // SLLI x9,4
          7:item.half(16'h94a6); // ADD x9,x9
          8:item.half(16'h84a2); // MV x9,x8
        endcase
      end
      item.finish_program();
    endfunction
    function void compressed_family_body(cpu03_case item,int family);
      bit [15:0] examples[26];
      examples='{16'h0040,16'h4004,16'hc004,16'h0485,16'h2009,16'h4485,
        16'h6141,16'h6485,16'h8005,16'h8405,16'h8805,16'h8c05,
        16'h8c25,16'h8c45,16'h8c65,16'ha009,16'hc009,16'he009,
        16'h0486,16'h4482,16'h8282,16'h84aa,16'h9002,16'h9282,
        16'h94aa,16'hc026};
      if(family<0 || family>=26) `uvm_fatal("C_FAMILY","Invalid directed compressed family")
      item.li(2,32'h8000);item.li(8,32'h8000);item.li(9,7);item.li(10,9);
      item.word_at(32'h8000,32'hcafebabe);
      if(family==16)item.li(8,0);
      if(family==20 || family==23)item.li(5,item.cursor+10);
      item.half(examples[family]);
    endfunction
    function void compressed_family_program(cpu03_case item,int family);
      compressed_family_body(item,family);
      if(family!=22)item.finish_program();
    endfunction
    function void selfmod_program(cpu03_case item);
      item.li(10,32'h100);item.emit(32'h0f8000ef); // pc8 -> 0x100, link x1.
      item.li(11,32'h00700f93);item.emit(s_insn(0,11,10,2));
      item.emit(32'h0000100f);item.emit(32'h0e4000ef); // pc28 -> 0x100.
      item.finish_program();
      item.word_at('h100,32'h00100f93);item.word_at('h104,32'h00008067);
    endfunction
    virtual task body();
      cpu03_case item;
      int count;
      count=scenario=="smoke"?2:scenario=="random"?16:scenario=="muldiv"?12:scenario=="reset"?5:scenario=="fault"?4:scenario=="compressed"?34:8;
      for(int n=0;n<count;n++)begin
        item=cpu03_case::type_id::create($sformatf("%s_%0d",scenario,n));
        start_item(item);
        if(!item.randomize()) `uvm_fatal("RANDOMIZE","Cached-core scenario randomization failed")
        if(scenario=="cache" || scenario=="latency" || scenario=="reset")cache_program(item,n%2);
        else if(scenario=="compressed")begin
          if(n<8)compressed_program(item,n);else compressed_family_program(item,n-8);
        end
        else if(scenario=="selfmod")selfmod_program(item);
        else arithmetic(item,scenario=="random"?24:8);
        if(scenario=="muldiv")begin
          bit [31:0] a,b;
          case(n%6)
            0:begin a=0;b=0;end
            1:begin a=32'h80000000;b=32'hffffffff;end
            2:begin a=32'hffffffff;b=0;end
            3:begin a=7;b=32'hfffffff9;end
            4:begin a=32'hffffffff;b=32'hffffffff;end
            default:begin a=item.operand;b=item.operand2;end
          endcase
          item.cursor=0;item.li(2,a);item.li(3,b);
          for(int f=0;f<8;f++)item.emit(r_insn(1,3,2,f,4+f));
          item.finish_program();
        end
        if(scenario=="latency")begin
          item.i_request_delay=n%4;item.i_response_delay=n*3;
          item.d_request_delay=n%3;item.d_response_delay=n*5;
        end
        if(scenario=="fault")begin
          foreach(item.image[a])item.image[a]=0;
          item.cursor=0;item.flush_check=0;
          case(n)
            0:begin item.fetch_fault=1;item.fetch_fault_address=0;item.fetch_fault_pc=0;item.minimum_events=1;end
            1:begin
              repeat(7)item.half(16'h0001);item.emit(i_insn(1,0,0,1));item.emit(32'h00000073);
              item.fetch_fault=1;item.fetch_fault_address=16;item.fetch_fault_pc=14;item.fetch_fault_tval=16;
            end
            2:begin
              item.li(10,32'h5000);item.emit(i_insn(0,10,2,1,'h03));item.emit(32'h00000073);
              item.data_fault=1;item.data_fault_address=32'h5008;item.data_fault_pc=8;
            end
            3:begin item.half(16'h0001);item.half(16'h0000);end
          endcase
        end
        if(scenario=="reset")begin
          item.reset_stress=1;item.reset_kind=n;
          if(n==0)begin foreach(item.image[a])item.image[a]=0;item.cursor=0;arithmetic(item,8);end
          item.d_response_delay=12;item.i_response_delay=5;
        end
        finish_item(item);
      end
    endtask
  endclass
  class cpu03_base_test extends uvm_test;
    `uvm_component_utils(cpu03_base_test)
    cpu03_env env;
    string scenario="smoke";
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);super.build_phase(phase);env=cpu03_env::type_id::create("env",this);endfunction
    task run_phase(uvm_phase phase);
      cpu03_sequence sequence_item;
      phase.raise_objection(this);sequence_item=cpu03_sequence::type_id::create("sequence_item");
      sequence_item.scenario=scenario;sequence_item.start(env.sequencer);phase.drop_objection(this);
    endtask
  endclass
  `define CPU03_TEST(NAME,SCENARIO) \
    class NAME extends cpu03_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;endfunction \
    endclass
  `CPU03_TEST(cpu03_smoke_test,"smoke")
  `CPU03_TEST(cpu03_random_test,"random")
  `CPU03_TEST(cpu03_muldiv_test,"muldiv")
  `CPU03_TEST(cpu03_compressed_test,"compressed")
  `CPU03_TEST(cpu03_cache_test,"cache")
  `CPU03_TEST(cpu03_selfmod_test,"selfmod")
  `CPU03_TEST(cpu03_fault_test,"fault")
  `CPU03_TEST(cpu03_reset_test,"reset")
  `CPU03_TEST(cpu03_latency_test,"latency")
  `undef CPU03_TEST
  class cpu03_mutation_test extends cpu03_base_test;
    `uvm_component_utils(cpu03_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu03_retire_monitor::type_id::set_type_override(cpu03_bad_length_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu03_stale_refill_mutation_test extends cpu03_base_test;
    `uvm_component_utils(cpu03_stale_refill_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      cpu03_cache_monitor::type_id::set_type_override(cpu03_stale_install_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
endpackage
