`timescale 1ns/1ps
// CPU2 architectural checking is independent of pipeline implementation.
// The immutable instruction image and independently writable data memory are
// a verification configuration, not a claim about instruction-cache coherence.
package cpu02_uvm_pkg;
  import uvm_pkg::*;
  import cpu01_pkg::*;
  import cpu02_pkg::*;
  import cpu01_ref_pkg::*;
  import cpu01_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_start)
  `uvm_analysis_imp_decl(_done)
  `uvm_analysis_imp_decl(_retire)
  `uvm_analysis_imp_decl(_bus)
  `uvm_analysis_imp_decl(_request)
  `uvm_analysis_imp_decl(_pipe)

  class cpu02_case extends uvm_sequence_item;
    `uvm_object_utils(cpu02_case)
    rand int unsigned i_request_delay,i_response_delay,d_request_delay,d_response_delay;
    rand bit [31:0] operand;
    constraint delays {
      i_request_delay inside {[0:3]};i_response_delay inside {[0:5]};
      d_request_delay inside {[0:9]};d_response_delay inside {[0:19]};
    }
    bit [31:0] image[$];
    bit [7:0] final_memory[REF_MEM_BYTES];
    bit fetch_fault,data_fault,slow_fetch,reset_stress;
    bit [31:0] fetch_fault_address,data_fault_address,slow_fetch_address;
    int unsigned slow_i_request_delay,slow_i_response_delay,reset_kind;
    int unsigned requirement=1;
    int unsigned minimum_events=2;
    function new(string name="cpu02_case");super.new(name);endfunction
  endclass

  class cpu02_retire_item extends uvm_sequence_item;
    `uvm_object_utils(cpu02_retire_item)
    cpu01_retire_t value;
    bit [63:0] sequence_id;
    function new(string name="cpu02_retire_item");super.new(name);endfunction
  endclass

  class cpu02_bus_item extends uvm_sequence_item;
    `uvm_object_utils(cpu02_bus_item)
    bit instruction,write_access,error;
    bit [31:0] address,write_data,read_data;
    bit [3:0] strobes;
    bit [63:0] sequence_id;
    int unsigned request_wait,response_wait;
    function new(string name="cpu02_bus_item");super.new(name);endfunction
  endclass

  class cpu02_pipe_item extends uvm_sequence_item;
    `uvm_object_utils(cpu02_pipe_item)
    cpu02_debug_t value;
    function new(string name="cpu02_pipe_item");super.new(name);endfunction
  endclass

  class cpu02_sequencer extends uvm_sequencer#(cpu02_case);
    `uvm_component_utils(cpu02_sequencer)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
  endclass

  class cpu02_bus_monitor extends uvm_monitor;
    `uvm_component_utils(cpu02_bus_monitor)
    virtual cpu02_uvm_if vif;
    bit instruction;
    cpu02_bus_item active;
    uvm_analysis_port#(cpu02_bus_item) ap,request_ap;
    uvm_analysis_imp_done#(cpu02_case,cpu02_bus_monitor) done_export;
    longint unsigned accepted,responded,canceled,cycle,accepted_at;
    longint unsigned next_sequence;
    int unsigned request_wait;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);request_ap=new("request_ap",this);done_export=new("done_export",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu02_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","CPU2 bus monitor requires interface")
    endfunction
    function void check_quiescent(string where_at);
      if(active!=null || accepted!=responded+canceled)
        `uvm_fatal("CPU02_BUS_ACCOUNTING",$sformatf("%s at %s: accepted=%0d responded=%0d canceled=%0d pending=%0b",
          get_name(),where_at,accepted,responded,canceled,active!=null))
    endfunction
    function void write_done(cpu02_case item);check_quiescent(item.get_name());endfunction
    function void check_phase(uvm_phase phase);super.check_phase(phase);check_quiescent("end");endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU02_BUS_ACCOUNTED",$sformatf("%s accepted=%0d responded=%0d canceled=%0d",
        get_name(),accepted,responded,canceled),UVM_LOW)
    endfunction
    virtual function void transform_request(cpu02_bus_item item);endfunction
    task run_phase(uvm_phase phase);
      bit req_valid,req_ready,rsp_valid,rsp_ready;
      forever begin
        @(posedge vif.clk);cycle++;
        if(!vif.rst_n) begin
          if(active!=null) canceled++;
          active=null;request_wait=0;next_sequence=0;
        end else begin
          req_valid=instruction?vif.i_req_valid:vif.d_req_valid;
          req_ready=instruction?vif.i_req_ready:vif.d_req_ready;
          rsp_valid=instruction?vif.i_rsp_valid:vif.d_rsp_valid;
          rsp_ready=instruction?vif.i_rsp_ready:vif.d_rsp_ready;
          // CPU2 can recycle a credit on this edge. Observe the old response
          // before the new request; a response can never answer the new one.
          if(rsp_valid && rsp_ready) begin
            if(active==null || cycle==accepted_at)
              `uvm_fatal("CPU02_BUS_CREDIT","Response has no older accepted request")
            active.response_wait=int'(cycle-accepted_at);
            active.error=instruction?vif.i_rsp_error:vif.d_rsp_error;
            active.read_data=instruction?vif.i_rsp_rdata:vif.d_rsp_rdata;
            responded++;ap.write(active);active=null;
          end
          if(req_valid && !req_ready) request_wait++;
          if(req_valid && req_ready) begin
            if(active!=null) `uvm_fatal("CPU02_BUS_CREDIT","More than one outstanding request on a channel")
            active=cpu02_bus_item::type_id::create("transfer");
            active.instruction=instruction;
            active.address=instruction?vif.i_req_addr:vif.d_req_addr;
            active.write_access=!instruction && vif.d_req_write;
            active.write_data=instruction?0:vif.d_req_wdata;
            active.strobes=instruction?0:vif.d_req_wstrb;
            active.request_wait=request_wait;request_wait=0;
            active.sequence_id=next_sequence;next_sequence++;
            accepted++;accepted_at=cycle;
            transform_request(active);
            request_ap.write(active);
          end
        end
      end
    endtask
  endclass

  // The identity-negative program begins with two identical NOPs. Changing
  // only the first observed request address therefore passes a data-only
  // fetch check, but must fail independent request-to-admission ownership.
  class cpu02_wrong_fetch_monitor extends cpu02_bus_monitor;
    `uvm_component_utils(cpu02_wrong_fetch_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform_request(cpu02_bus_item item);
      if(item.instruction && !corrupted) begin item.address^=32'd4;corrupted=1;end
    endfunction
  endclass

  class cpu02_retire_monitor extends uvm_monitor;
    `uvm_component_utils(cpu02_retire_monitor)
    virtual cpu02_uvm_if vif;
    uvm_analysis_port#(cpu02_retire_item) ap;
    uvm_analysis_port#(cpu02_pipe_item) pipe_ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);pipe_ap=new("pipe_ap",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu02_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","CPU2 retirement monitor requires interface")
    endfunction
    virtual function void transform(cpu02_retire_item item);endfunction
    task run_phase(uvm_phase phase);
      cpu02_pipe_item pipeline;
      cpu02_retire_item retired_item;
      bit was_reset,wb_fire;
      bit [63:0] wb_sequence;
      forever begin
        @(posedge vif.clk);
        was_reset=!vif.rst_n;wb_fire=vif.debug_state.wb_fire;wb_sequence=vif.debug_state.wb_seq;
        if(!was_reset) begin
          pipeline=cpu02_pipe_item::type_id::create("pipeline");pipeline.value=vif.debug_state;
          pipe_ap.write(pipeline);
        end
        #1;
        if(!was_reset && vif.rst_n && vif.retired.valid) begin
          if(!wb_fire) `uvm_fatal("CPU02_RETIRE_BOUNDARY","Retirement without a pre-edge writeback transfer")
          retired_item=cpu02_retire_item::type_id::create("retirement");
          retired_item.value=vif.retired;retired_item.sequence_id=wb_sequence;
          transform(retired_item);ap.write(retired_item);
        end
      end
    endtask
  endclass

  class cpu02_corrupt_monitor extends cpu02_retire_monitor;
    `uvm_component_utils(cpu02_corrupt_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu02_retire_item item);
      if(item.value.rd_we && !corrupted) begin item.value.rd_wdata^=1;corrupted=1;end
    endfunction
  endclass

  class cpu02_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(cpu02_scoreboard)
    uvm_analysis_imp_start#(cpu02_case,cpu02_scoreboard) start_export;
    uvm_analysis_imp_done#(cpu02_case,cpu02_scoreboard) done_export;
    uvm_analysis_imp_retire#(cpu02_retire_item,cpu02_scoreboard) retire_export;
    uvm_analysis_imp_bus#(cpu02_bus_item,cpu02_scoreboard) bus_export;
    uvm_analysis_imp_request#(cpu02_bus_item,cpu02_scoreboard) request_export;
    uvm_analysis_imp_pipe#(cpu02_pipe_item,cpu02_scoreboard) pipe_export;
    cpu02_case current;
    cpu01_reference reference,fetch_image;
    cpu01_retire_t expected_events[$];
    cpu02_bus_item expected_data[$];
    cpu02_bus_item pending_data;
    bit admitted[longint unsigned],killed[longint unsigned];
    bit [31:0] admitted_pc[longint unsigned];
    bit [31:0] accepted_fetch_pc[longint unsigned],returned_fetch_insn[longint unsigned];
    bit fetch_completed[longint unsigned],fetch_response_discarded[longint unsigned];
    longint unsigned accepted_fetch_count;
    longint unsigned last_sequence;
    bit have_sequence;
    int unsigned compared,cases_completed,epochs,case_events,fetches,data_transfers;
    function new(string name,uvm_component parent);
      super.new(name,parent);start_export=new("start_export",this);done_export=new("done_export",this);
      retire_export=new("retire_export",this);bus_export=new("bus_export",this);
      request_export=new("request_export",this);pipe_export=new("pipe_export",this);
    endfunction
    function void write_start(cpu02_case item);
      cpu01_retire_t e;
      cpu02_bus_item access;
      bit [31:0] insn,address,beat,source;
      int signed offset;
      int unsigned size;
      bit fetch_error,data_error;
      current=item;reference=new();fetch_image=new();
      expected_events.delete();expected_data.delete();pending_data=null;
      admitted.delete();admitted_pc.delete();killed.delete();
      accepted_fetch_pc.delete();returned_fetch_insn.delete();fetch_completed.delete();
      fetch_response_discarded.delete();accepted_fetch_count=0;
      case_events=0;have_sequence=0;epochs++;
      foreach(item.image[i]) begin reference.put_word(4*i,item.image[i]);fetch_image.put_word(4*i,item.image[i]);end
      // Predict a bounded architectural execution before stimulus. This permits
      // checking the memory transaction before its later WB retirement, while
      // keeping the oracle independent from every speculative DUT decision.
      for(int n=0;n<20000 && !reference.halted;n++) begin
        insn=reference.get_word(reference.pc);address=0;beat=0;source=0;offset=0;size=0;
        fetch_error=reference.pc>REF_MEM_BYTES-4 || (item.fetch_fault && reference.pc==item.fetch_fault_address);
        data_error=0;
        if(insn[6:0]==7'h03 || insn[6:0]==7'h23) begin
          offset=insn[6:0]==7'h03 ? ($signed(insn) >>> 20) :
            (-int'(insn[31])*2048+int'(insn[30:25])*32+int'(insn[11:7]));
          address=reference.regs[insn[19:15]]+$unsigned(offset);beat={address[31:2],2'b0};
          source=reference.regs[insn[24:20]];
          case(insn[14:12]) 0,4:size=1;1,5:size=2;2:size=4;default:size=0;endcase
          data_error=beat>REF_MEM_BYTES-4 || (item.data_fault && beat==item.data_fault_address);
        end
        e=reference.step(fetch_error,data_error);expected_events.push_back(e);
        if(e.mem_rmask!=0 || e.mem_wmask!=0 || (e.trap && (e.cause==5 || e.cause==7))) begin
          access=cpu02_bus_item::type_id::create("expected_data");
          access.address=beat;access.write_access=insn[6:0]==7'h23;access.error=data_error;
          access.read_data=e.mem_rdata;
          access.strobes=access.write_access ? (4'((1<<size)-1)<<address[1:0]) : 0;
          access.write_data=source<<(8*int'(address[1:0]));
          expected_data.push_back(access);
        end
      end
      if(!reference.halted || expected_events.size()<item.minimum_events)
        `uvm_fatal("CPU02_BAD_PROGRAM","Independent program did not reach a non-vacuous terminal event")
    endfunction
    function void write_pipe(cpu02_pipe_item item);
      cpu02_debug_t p;
      p=item.value;
      if(p.if_fire) begin
        if(!accepted_fetch_pc.exists(p.if_seq) || !fetch_completed.exists(p.if_seq) ||
           fetch_response_discarded.exists(p.if_seq) || accepted_fetch_pc[p.if_seq]!=p.if_pc ||
           returned_fetch_insn[p.if_seq]!=p.if_insn)
          `uvm_fatal("CPU02_FETCH_OWNER",$sformatf("IF admission seq=%0d pc=%08x insn=%08x has no matching completed fetch owner",
            p.if_seq,p.if_pc,p.if_insn))
        if(admitted.exists(p.if_seq)) `uvm_fatal("CPU02_IDENTITY","Instruction entered decode twice")
        admitted[p.if_seq]=1;admitted_pc[p.if_seq]=p.if_pc;
      end
      if(p.redirect) foreach(admitted[id]) if(id>p.redirect_seq) killed[id]=1;
      if(p.fetch_discard) begin
        if(!accepted_fetch_pc.exists(p.discard_seq) || admitted.exists(p.discard_seq) ||
           fetch_response_discarded.exists(p.discard_seq))
          `uvm_fatal("CPU02_FETCH_OWNER","Discard has no unique unadmitted accepted fetch owner")
        fetch_response_discarded[p.discard_seq]=1;killed[p.discard_seq]=1;
      end
    endfunction
    function void write_retire(cpu02_retire_item item);
      cpu01_retire_t e;
      if(expected_events.size()==0) `uvm_fatal("CPU02_DIFF","Unexpected or duplicate architectural retirement")
      e=expected_events.pop_front();
      if(item.value!==e)
        `uvm_fatal("CPU02_DIFF",$sformatf("case=%s order=%0d pc=%08x expected=%p observed=%p",
          current.get_name(),e.order,e.pc,e,item.value))
      if(!admitted.exists(item.sequence_id) || killed.exists(item.sequence_id) ||
         admitted_pc[item.sequence_id]!=e.pc || (have_sequence && item.sequence_id<=last_sequence))
        `uvm_fatal("CPU02_IDENTITY",$sformatf("Unknown, killed, or reordered instruction ID %0d at pc=%08x",
          item.sequence_id,e.pc))
      if(e.trap) foreach(admitted[id]) if(id>item.sequence_id) killed[id]=1;
      last_sequence=item.sequence_id;have_sequence=1;case_events++;compared++;
    endfunction
    function void write_request(cpu02_bus_item item);
      cpu02_bus_item e;
      if(item.instruction) begin
        if(current==null || item.sequence_id!=accepted_fetch_count || accepted_fetch_pc.exists(item.sequence_id))
          `uvm_fatal("CPU02_FETCH_OWNER","Instruction request has a duplicate or nonsequential passive-monitor identity")
        accepted_fetch_pc[item.sequence_id]=item.address;accepted_fetch_count++;
        return;
      end
      if(current==null || expected_data.size()==0 || pending_data!=null)
        `uvm_fatal("CPU02_MEMORY_AUTHORITY","Data request has no next architectural memory operation")
      e=expected_data.pop_front();
      if(item.address!=e.address || item.write_access!=e.write_access || item.strobes!=e.strobes ||
         (item.write_access && item.write_data!=e.write_data))
        `uvm_fatal("CPU02_MEMORY_AUTHORITY",$sformatf("case=%s accepted data request differs from independent program at address=%08x",current.get_name(),item.address))
      pending_data=e;
    endfunction
    function void write_bus(cpu02_bus_item item);
      cpu02_bus_item e;
      bit error_expected;
      if(current==null) `uvm_fatal("CPU02_BUS_EPOCH","Memory observation before program setup")
      if(item.instruction) begin
        if(!accepted_fetch_pc.exists(item.sequence_id) || fetch_completed.exists(item.sequence_id) ||
           accepted_fetch_pc[item.sequence_id]!=item.address)
          `uvm_fatal("CPU02_FETCH_OWNER","Instruction response has no unique matching accepted request")
        fetch_completed[item.sequence_id]=1;
        returned_fetch_insn[item.sequence_id]=item.error?0:item.read_data;
        error_expected=item.address>REF_MEM_BYTES-4 ||
          (current.fetch_fault && item.address==current.fetch_fault_address);
        if(item.address[1:0]!=0 || item.write_access || item.strobes!=0 || item.error!=error_expected)
          `uvm_fatal("CPU02_FETCH","Instruction transaction violates independent fetch policy")
        if(!error_expected && item.read_data!=fetch_image.get_word(item.address))
          `uvm_fatal("CPU02_FETCH","Instruction bus data differs from independent immutable image")
        fetches++;
      end else begin
        if(pending_data==null)
          `uvm_fatal("CPU02_MEMORY","Unexpected data access, possibly from a killed instruction")
        e=pending_data;pending_data=null;
        if(item.address!=e.address || item.write_access!=e.write_access || item.error!=e.error ||
           item.strobes!=e.strobes || (item.write_access && item.write_data!=e.write_data) ||
           (!item.write_access && !item.error && item.read_data!=e.read_data))
          `uvm_fatal("CPU02_MEMORY",$sformatf("case=%s expected addr=%08x wr=%0b data=%08x mask=%x error=%0b; observed addr=%08x wr=%0b data=%08x mask=%x error=%0b",
            current.get_name(),e.address,e.write_access,e.write_access?e.write_data:e.read_data,e.strobes,e.error,
            item.address,item.write_access,item.write_access?item.write_data:item.read_data,item.strobes,item.error))
        data_transfers++;
      end
    endfunction
    function void write_done(cpu02_case item);
      if(case_events<item.minimum_events || expected_events.size()!=0 || expected_data.size()!=0 || pending_data!=null)
        `uvm_fatal("CPU02_INCOMPLETE",$sformatf("%s events=%0d remaining retirements=%0d memory=%0d",
          item.get_name(),case_events,expected_events.size(),expected_data.size()))
      foreach(accepted_fetch_pc[id]) if(!fetch_completed.exists(id))
        `uvm_fatal("CPU02_FETCH_OWNER","Completed case retains an unanswered fetch owner")
      foreach(reference.memory[i]) if(item.final_memory[i]!==reference.memory[i])
        `uvm_fatal("CPU02_MEMORY_IMAGE",$sformatf("case=%s final byte %08x expected=%02x observed=%02x",
          item.get_name(),i,reference.memory[i],item.final_memory[i]))
      cases_completed++;
      `uvm_info("CPU02_REQUIREMENT",$sformatf("CPU02-V%03d case=%s events=%0d checked",
        item.requirement,item.get_name(),case_events),UVM_MEDIUM)
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(cases_completed==0 || compared==0 || expected_events.size()!=0 || expected_data.size()!=0 || pending_data!=null)
        `uvm_fatal("CPU02_VACUOUS","No complete checked campaign")
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU02_CHECKED",$sformatf("completed_cases=%0d compared_retirements=%0d reset_epochs=%0d fetches=%0d data_transfers=%0d",
        cases_completed,compared,epochs,fetches,data_transfers),UVM_LOW)
    endfunction
  endclass

  class cpu02_coverage extends uvm_component;
    `uvm_component_utils(cpu02_coverage)
    uvm_analysis_imp_pipe#(cpu02_pipe_item,cpu02_coverage) pipe_export;
    uvm_analysis_imp_bus#(cpu02_bus_item,cpu02_coverage) bus_export;
    uvm_analysis_imp_retire#(cpu02_retire_item,cpu02_coverage) retire_export;
    longint unsigned mem_forward,wb_forward,mem_consumed,wb_consumed,held_wb_capture;
    longint unsigned load_stalls,redirects,discards,overlap;
    int unsigned max_occupancy;
    bit require_forward,require_load,require_redirect,require_discard,require_overlap;
    covergroup pipeline_cg with function sample(int unsigned occupancy,bit [1:0] rs1,bit [1:0] rs2,
                                              bit load_wait,bit redirect,bit pending,bit discard);
      option.per_instance=1;
      occupied:coverpoint occupancy {bins counts[]={[0:5]};}
      first_source:coverpoint rs1 {bins retained={0};bins wb={1};bins mem={2};}
      second_source:coverpoint rs2 {bins retained={0};bins wb={1};bins mem={2};}
      sources:cross first_source,second_source;
      load_interlock:coverpoint load_wait;
      branch_redirect:coverpoint redirect;
      pending_on_redirect:coverpoint pending iff(redirect);
      stale_fetch:coverpoint discard;
    endgroup
    covergroup bus_cg with function sample(bit instruction,bit write_access,bit error,
                                           int unsigned reqwait,int unsigned rspwait);
      option.per_instance=1;
      port_kind:coverpoint instruction;
      access:coverpoint write_access iff(!instruction);
      fault:coverpoint error;
      request_delay:coverpoint reqwait {bins immediate={0};bins short_wait={[1:3]};bins long_wait={[4:128]};}
      response_delay:coverpoint rspwait {bins fast={1};bins short_wait={[2:5]};bins long_wait={[6:256]};}
      port_fault:cross port_kind,fault;
      port_latency:cross port_kind,response_delay;
    endgroup
    covergroup retire_cg with function sample(bit [6:0] opcode,bit trap,int unsigned cause);
      option.per_instance=1;
      operation:coverpoint opcode iff(!trap) {
        bins lui={'h37};bins auipc={'h17};bins jal={'h6f};bins jalr={'h67};
        bins branch={'h63};bins load={'h03};bins store_op={'h23};
        bins immediate={'h13};bins register_op={'h33};bins fence={'h0f};
      }
      fault_cause:coverpoint cause iff(trap) {bins supported[]={0,1,2,3,4,5,6,7,11};}
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);pipe_export=new("pipe_export",this);bus_export=new("bus_export",this);
      retire_export=new("retire_export",this);pipeline_cg=new();bus_cg=new();retire_cg=new();
    endfunction
    function void write_pipe(cpu02_pipe_item item);
      cpu02_debug_t p;
      int unsigned occupied;
      p=item.value;occupied=$countones(p.stage_valid);
      pipeline_cg.sample(occupied,p.forward_rs1,p.forward_rs2,p.load_use_stall,p.redirect,p.if_response_pending,p.fetch_discard);
      if(p.forward_rs1==2 || p.forward_rs2==2) mem_forward++;
      if(p.forward_rs1==1 || p.forward_rs2==1) wb_forward++;
      if(p.ex_fire && (p.forward_rs1==2 || p.forward_rs2==2)) mem_consumed++;
      if(p.ex_fire && (p.forward_rs1==1 || p.forward_rs2==1)) wb_consumed++;
      if(p.ex_stall && (p.forward_rs1==1 || p.forward_rs2==1)) held_wb_capture++;
      if(p.load_use_stall) load_stalls++;
      if(p.redirect) redirects++;
      if(p.fetch_discard) discards++;
      if(occupied>=3) overlap++;
      if(occupied>max_occupancy) max_occupancy=occupied;
    endfunction
    function void write_bus(cpu02_bus_item item);
      bus_cg.sample(item.instruction,item.write_access,item.error,item.request_wait,item.response_wait);
    endfunction
    function void write_retire(cpu02_retire_item item);
      retire_cg.sample(item.value.insn[6:0],item.value.trap,int'(item.value.cause));
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if((require_forward && (mem_consumed==0 || wb_consumed==0)) ||
         (require_load && load_stalls==0) || (require_redirect && redirects==0) ||
         (require_discard && discards==0) || (require_overlap && overlap==0))
        `uvm_fatal("CPU02_VACUOUS_HAZARD","The campaign did not exercise its required pipeline mechanisms")
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU02_COVERAGE",$sformatf("pipeline=%0.2f%% bus=%0.2f%% retirement=%0.2f%%",
        pipeline_cg.get_inst_coverage(),bus_cg.get_inst_coverage(),retire_cg.get_inst_coverage()),UVM_LOW)
      `uvm_info("CPU02_PIPELINE",$sformatf("mem_forward=%0d wb_forward=%0d mem_consumed=%0d wb_consumed=%0d held_wb_capture=%0d load_stalls=%0d redirects=%0d discarded_fetches=%0d overlap_cycles=%0d max_occupancy=%0d",
        mem_forward,wb_forward,mem_consumed,wb_consumed,held_wb_capture,load_stalls,redirects,discards,overlap,max_occupancy),UVM_LOW)
    endfunction
  endclass

  class cpu02_memory_driver extends uvm_driver#(cpu02_case);
    `uvm_component_utils(cpu02_memory_driver)
    virtual cpu02_uvm_if vif;
    uvm_analysis_port#(cpu02_case) start_ap,done_ap;
    bit [7:0] memory[REF_MEM_BYTES];
    function new(string name,uvm_component parent);
      super.new(name,parent);start_ap=new("start_ap",this);done_ap=new("done_ap",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu02_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","CPU2 memory driver requires interface")
    endfunction
    function bit [31:0] read_word(bit [31:0] address);
      bit [31:0] result=0;
      if(address<=REF_MEM_BYTES-4) for(int b=0;b<4;b++) result[8*b+:8]=memory[address+b];
      return result;
    endfunction
    task initialize_case(cpu02_case item);
      vif.rst_n=0;vif.i_req_ready=0;vif.d_req_ready=0;
      vif.i_rsp_valid=0;vif.d_rsp_valid=0;vif.i_rsp_error=0;vif.d_rsp_error=0;
      vif.i_rsp_rdata=0;vif.d_rsp_rdata=0;
      foreach(memory[i]) memory[i]=0;
      foreach(item.image[i]) for(int b=0;b<4;b++) memory[4*i+b]=item.image[i][8*b+:8];
      repeat(3) @(negedge vif.clk);
      start_ap.write(item);vif.rst_n=1;
    endtask
    task execute_case(cpu02_case item);
      bit ipending,dpending,iseen,dseen,iwait_reset,did_reset;
      bit ierror,derror,dwrite;
      bit [31:0] iaddress,daddress,ddata,irdata,drdata;
      bit [3:0] dstrobes;
      int unsigned ireq_left,dreq_left,irsp_left,drsp_left,cycles;
      ipending=0;dpending=0;iseen=0;dseen=0;did_reset=0;
      ireq_left=0;dreq_left=0;irsp_left=0;drsp_left=0;cycles=0;
      @(negedge vif.clk);initialize_case(item);
      while(!vif.halted) begin
        if(cycles++>250000) `uvm_fatal("CPU02_WATCHDOG",item.get_name())
        vif.i_rsp_valid=ipending && irsp_left==0;
        vif.i_rsp_error=ierror;vif.i_rsp_rdata=irdata;
        vif.d_rsp_valid=dpending && drsp_left==0;
        vif.d_rsp_error=derror;vif.d_rsp_rdata=drdata;
        vif.i_req_ready=0;vif.d_req_ready=0;
        // Let response-dependent request presentation settle before deciding
        // request acceptance. All inputs still settle before the rising edge.
        #1;
        if(vif.i_req_valid && !iseen) begin
          iseen=1;ireq_left=item.slow_fetch && vif.i_req_addr==item.slow_fetch_address ?
            item.slow_i_request_delay : item.i_request_delay;
        end
        if(vif.d_req_valid && !dseen) begin dseen=1;dreq_left=item.d_request_delay;end
        vif.i_req_ready=iseen && ireq_left==0 && (!ipending || (vif.i_rsp_valid && vif.i_rsp_ready));
        vif.d_req_ready=dseen && dreq_left==0 && (!dpending || (vif.d_rsp_valid && vif.d_rsp_ready));
        @(posedge vif.clk);
        if(vif.i_req_valid && !vif.i_req_ready && ireq_left!=0) ireq_left--;
        if(vif.d_req_valid && !vif.d_req_ready && dreq_left!=0) dreq_left--;
        if(ipending && irsp_left!=0) irsp_left--;
        if(dpending && drsp_left!=0) drsp_left--;
        // Complete old transactions first, then accept recycled credits.
        if(vif.i_rsp_valid && vif.i_rsp_ready) ipending=0;
        if(vif.d_rsp_valid && vif.d_rsp_ready) begin
          if(!derror && dwrite) for(int b=0;b<4;b++) if(dstrobes[b]) memory[daddress+b]=ddata[8*b+:8];
          dpending=0;
        end
        if(vif.i_req_valid && vif.i_req_ready) begin
          ipending=1;iseen=0;iaddress=vif.i_req_addr;
          ierror=iaddress>REF_MEM_BYTES-4 || (item.fetch_fault && iaddress==item.fetch_fault_address);
          irdata=ierror?0:read_word(iaddress);
          irsp_left=item.slow_fetch && iaddress==item.slow_fetch_address ?
            item.slow_i_response_delay : item.i_response_delay;
        end
        if(vif.d_req_valid && vif.d_req_ready) begin
          dpending=1;dseen=0;daddress=vif.d_req_addr;dwrite=vif.d_req_write;
          ddata=vif.d_req_wdata;dstrobes=vif.d_req_wstrb;
          derror=daddress>REF_MEM_BYTES-4 || (item.data_fault && daddress==item.data_fault_address);
          drdata=derror?0:read_word(daddress);drsp_left=item.d_response_delay;
        end
        @(negedge vif.clk);
        iwait_reset=vif.i_req_valid && !vif.i_req_ready;
        if(item.reset_stress && !did_reset &&
           ((item.reset_kind==0 && ipending) || (item.reset_kind==1 && dpending) ||
            (item.reset_kind==2 && iwait_reset) || (item.reset_kind==3 && $countones(vif.debug_state.stage_valid)>=3))) begin
          initialize_case(item);ipending=0;dpending=0;iseen=0;dseen=0;
          ireq_left=0;dreq_left=0;irsp_left=0;drsp_left=0;did_reset=1;
        end
      end
      if(ipending || dpending || vif.i_req_valid || vif.d_req_valid)
        `uvm_fatal("CPU02_DRIVER_PENDING","Halted before the memory fabric drained")
      if(item.reset_stress && !did_reset) `uvm_fatal("CPU02_RESET_MISSED","Requested reset condition was never reached")
      vif.i_req_ready=0;vif.d_req_ready=0;vif.i_rsp_valid=0;vif.d_rsp_valid=0;
      foreach(memory[i]) item.final_memory[i]=memory[i];
      done_ap.write(item);
    endtask
    task run_phase(uvm_phase phase);
      cpu02_case item;
      forever begin seq_item_port.get_next_item(item);execute_case(item);seq_item_port.item_done();end
    endtask
  endclass

  class cpu02_agent extends uvm_agent;
    `uvm_component_utils(cpu02_agent)
    cpu02_sequencer sequencer;
    cpu02_memory_driver driver;
    cpu02_bus_monitor instruction_monitor,data_monitor;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      instruction_monitor=cpu02_bus_monitor::type_id::create("instruction_monitor",this);
      data_monitor=cpu02_bus_monitor::type_id::create("data_monitor",this);
      instruction_monitor.instruction=1;data_monitor.instruction=0;
      if(get_is_active()==UVM_ACTIVE) begin
        driver=cpu02_memory_driver::type_id::create("driver",this);
        sequencer=cpu02_sequencer::type_id::create("sequencer",this);
      end
    endfunction
    function void connect_phase(uvm_phase phase);
      if(get_is_active()==UVM_ACTIVE) driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
  endclass

  class cpu02_env extends uvm_env;
    `uvm_component_utils(cpu02_env)
    cpu02_agent memory_agent;
    cpu02_retire_monitor retire_monitor;
    cpu02_scoreboard scoreboard;
    cpu02_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);memory_agent=cpu02_agent::type_id::create("memory_agent",this);
      retire_monitor=cpu02_retire_monitor::type_id::create("retire_monitor",this);
      scoreboard=cpu02_scoreboard::type_id::create("scoreboard",this);coverage=cpu02_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      if(memory_agent.get_is_active()!=UVM_ACTIVE) `uvm_fatal("ACTIVE_REQUIRED","CPU2 top needs a memory responder")
      memory_agent.driver.start_ap.connect(scoreboard.start_export);
      memory_agent.driver.done_ap.connect(scoreboard.done_export);
      memory_agent.driver.done_ap.connect(memory_agent.instruction_monitor.done_export);
      memory_agent.driver.done_ap.connect(memory_agent.data_monitor.done_export);
      memory_agent.instruction_monitor.ap.connect(scoreboard.bus_export);
      memory_agent.data_monitor.ap.connect(scoreboard.bus_export);
      memory_agent.data_monitor.request_ap.connect(scoreboard.request_export);
      memory_agent.instruction_monitor.request_ap.connect(scoreboard.request_export);
      memory_agent.instruction_monitor.ap.connect(coverage.bus_export);
      memory_agent.data_monitor.ap.connect(coverage.bus_export);
      retire_monitor.ap.connect(scoreboard.retire_export);retire_monitor.ap.connect(coverage.retire_export);
      retire_monitor.pipe_ap.connect(scoreboard.pipe_export);retire_monitor.pipe_ap.connect(coverage.pipe_export);
    endfunction
  endclass

  class cpu02_program_sequence extends uvm_sequence#(cpu02_case);
    `uvm_object_utils(cpu02_program_sequence)
    int unsigned programs=2,mode;
    function new(string name="cpu02_program_sequence");super.new(name);endfunction
    function void prefix(cpu02_case item);
      item.image.push_back(32'h000010b7);
      item.image.push_back({item.operand[31:12],5'd2,7'h37});
      item.image.push_back(i_insn(int'(item.operand[11:0]),2,0,2));
    endfunction
    function void common_program(cpu02_case item);
      int unsigned here;
      prefix(item);
      item.image.push_back(i_insn(7,2,0,3));
      item.image.push_back(i_insn(11,2,0,3));
      item.image.push_back(r_insn(0,3,3,0,4));
      item.image.push_back(s_insn(0,4,1,2));
      item.image.push_back(i_insn(0,1,2,5,'h03));
      item.image.push_back(r_insn(0,5,4,0,6));
      item.image.push_back(s_insn(4,6,1,2));
      for(int lane=0;lane<4;lane++) begin
        item.image.push_back(s_insn(lane,2,1,0));
        item.image.push_back(i_insn(lane,1,0,7,'h03));
        item.image.push_back(i_insn(lane,1,4,8,'h03));
      end
      item.image.push_back(b_insn(8,6,6,0));
      item.image.push_back(s_insn(12,2,1,2));
      item.image.push_back(32'h00800c6f);
      item.image.push_back(32'hffffffff);
      here=4*item.image.size();
      item.image.push_back(i_insn(int'(here+13),0,0,25));
      item.image.push_back(i_insn(0,25,0,26,'h67));
      item.image.push_back(32'hffffffff);
      item.image.push_back(32'h0ff0000f);
      item.image.push_back(32'h00001e97); // AUIPC x29,1 is checked at its actual PC.
      item.image.push_back(i_insn(-17,29,0,30));
      item.image.push_back(i_insn(99,0,0,0));
    endfunction
    task body();
      cpu02_case item;
      int unsigned choice,f3,rd,rs1,rs2,offset,branch_pc;
      for(int n=0;n<int'(programs);n++) begin
        item=cpu02_case::type_id::create($sformatf("program_%0d",n));start_item(item);
        if(!item.randomize()) `uvm_fatal("RANDOMIZE","CPU2 randomization failed")
        case(mode)
          1: begin // Seeded architectural programs with many short dependencies.
            item.requirement=11;prefix(item);
            for(int k=0;k<96;k++) begin
              choice=$urandom_range(0,5);rd=$urandom_range(3,15);rs1=$urandom_range(2,15);rs2=$urandom_range(2,15);
              f3=$urandom_range(0,7);offset=4*$urandom_range(0,7);
              case(choice)
                0,1:item.image.push_back(r_insn((f3==0 || f3==5) && (k%2)!=0 ? 'h20:0,rs2,rs1,f3,rd));
                2:item.image.push_back(i_insn(f3==1 || f3==5 ? k%32 : k-48,rs1,f3,rd));
                3:item.image.push_back(s_insn(int'(offset),rs2,1,2));
                4:item.image.push_back(i_insn(int'(offset),1,2,rd,'h03));
                5:begin item.image.push_back(b_insn(8,rs1,rs1,0));item.image.push_back(i_insn(31,0,0,rd));end
              endcase
            end
          end
          2: begin // Full-rate fetch ensures hazards are actually reachable.
            item.requirement=n%4+1;item.i_request_delay=0;item.i_response_delay=0;
            item.d_request_delay=0;item.d_response_delay=8+n%4;
            prefix(item);
            item.image.push_back(s_insn(0,2,1,2));
            item.image.push_back(i_insn(0,1,2,3,'h03));
            item.image.push_back(i_insn(7,3,0,4));
            item.image.push_back(i_insn(13,3,0,4));
            for(int k=0;k<n%4;k++) item.image.push_back(i_insn(k,0,0,0));
            item.image.push_back(r_insn(0,4,4,0,5));
            item.image.push_back(i_insn(4,1,0,6));
            item.image.push_back(i_insn(9,5,0,7));
            item.image.push_back(s_insn(0,7,6,2));
            item.image.push_back(i_insn(0,6,2,8,'h03));
            item.image.push_back(b_insn(8,8,7,0));
            item.image.push_back(32'hffffffff);
            item.image.push_back(r_insn(0,8,7,0,9));
          end
          3: begin
            item.requirement=(n%2)==0?5:8;
            item.i_request_delay=0;item.i_response_delay=0;item.d_request_delay=0;item.d_response_delay=12;
            prefix(item);item.image.push_back(s_insn(0,2,1,2));item.image.push_back(i_insn(0,1,2,3,'h03));
            branch_pc=4*item.image.size();item.image.push_back(b_insn(16,2,3,0));
            item.image.push_back(s_insn(8,2,1,2));item.image.push_back(32'hffffffff);item.image.push_back(i_insn(44,0,0,9));
            item.image.push_back(i_insn(77,0,0,9));
            item.slow_fetch=1;item.slow_fetch_address=branch_pc+4;
            item.slow_i_request_delay=(n%2)==0?0:31;item.slow_i_response_delay=(n%2)==0?63:1;
            if(n%3==0) begin item.fetch_fault=1;item.fetch_fault_address=branch_pc+4;end
          end
          4: begin
            item.requirement=6;item.i_request_delay=0;item.i_response_delay=0;
            item.d_request_delay=2;item.d_response_delay=17;prefix(item);
            case(n%10)
              0:begin item.fetch_fault=1;item.fetch_fault_address=4;end
              1:item.image.push_back(32'hffffffff);
              2:item.image.push_back(i_insn(1,1,2,3,'h03));
              3:item.image.push_back(s_insn(1,2,1,2));
              4,5:begin
                item.image.push_back(s_insn(4,2,1,2));item.image.push_back(i_insn(4,1,2,3,'h03));
                item.data_fault=1;item.data_fault_address='h1000;
                if(n%10==4)item.image.push_back(i_insn(0,1,2,4,'h03));
                else item.image.push_back(s_insn(0,2,1,2));
                item.image.push_back(b_insn(8,0,0,0));item.image.push_back(s_insn(8,2,1,2));
              end
              6:item.image.push_back(32'h00000073);
              7:item.image.push_back(32'h40001013);
              8:item.image.push_back(b_insn(2,0,0,0));
              9:item.image.push_back(i_insn(3,0,0,3,'h67));
            endcase
            item.image.push_back(s_insn(12,2,1,2));
          end
          7: begin
            item.requirement=8;item.i_request_delay=0;item.i_response_delay=0;
            item.image.push_back(i_insn(0,0,0,0));
            item.image.push_back(i_insn(0,0,0,0));
            item.image.push_back(i_insn(5,0,0,3));
          end
          default:begin
            common_program(item);
            if(mode==5) begin
              item.requirement=12;item.reset_stress=1;item.reset_kind=n%4;
              item.i_request_delay=item.reset_kind==2?6:0;item.i_response_delay=item.reset_kind==0?17:0;
              item.d_request_delay=1;item.d_response_delay=19;
            end else if(mode==6) begin
              item.requirement=9;item.i_request_delay=n%2==0?0:7;item.i_response_delay=n%2==0?1:13;
              item.d_request_delay=31;item.d_response_delay=63;
            end else item.requirement=10;
          end
        endcase
        item.image.push_back(32'h00100073);finish_item(item);
      end
    endtask
  endclass

  class cpu02_base_test extends uvm_test;
    `uvm_component_utils(cpu02_base_test)
    cpu02_env env;
    int unsigned programs=2,mode;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);super.build_phase(phase);env=cpu02_env::type_id::create("env",this);endfunction
    function void end_of_elaboration_phase(uvm_phase phase);
      super.end_of_elaboration_phase(phase);
      env.coverage.require_forward=mode==2;
      env.coverage.require_load=mode==2;
      env.coverage.require_redirect=mode==2 || mode==3;
      env.coverage.require_discard=mode==3;
      env.coverage.require_overlap=mode==2 || mode==3;
    endfunction
    task run_phase(uvm_phase phase);
      cpu02_program_sequence seq;
      phase.raise_objection(this);seq=cpu02_program_sequence::type_id::create("seq");
      seq.programs=programs;seq.mode=mode;seq.start(env.memory_agent.sequencer);phase.drop_objection(this);
    endtask
  endclass
  class cpu02_smoke_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
  endclass
  class cpu02_random_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_random_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=1;programs=32;endfunction
  endclass
  class cpu02_hazard_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_hazard_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=2;programs=16;endfunction
  endclass
  class cpu02_redirect_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_redirect_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=3;programs=8;endfunction
  endclass
  class cpu02_fault_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=4;programs=20;endfunction
  endclass
  class cpu02_reset_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=5;programs=12;endfunction
  endclass
  class cpu02_latency_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_latency_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=6;programs=4;endfunction
  endclass
  class cpu02_mutation_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu02_retire_monitor::type_id::set_type_override(cpu02_corrupt_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu02_fetch_identity_mutation_test extends cpu02_base_test;
    `uvm_component_utils(cpu02_fetch_identity_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);mode=7;programs=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu02_bus_monitor::type_id::set_type_override(cpu02_wrong_fetch_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
endpackage
