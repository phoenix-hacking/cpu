`timescale 1ns/1ps
// IEEE 1800.2 UVM components; no private DUT state and no DPI reference model.
package cpu01_uvm_pkg;
  import uvm_pkg::*;
  import cpu01_pkg::*;
  import cpu01_ref_pkg::*;
  import cpu01_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_start)
  `uvm_analysis_imp_decl(_done)
  `uvm_analysis_imp_decl(_retire)
  `uvm_analysis_imp_decl(_bus)

  class cpu01_case extends uvm_sequence_item;
    `uvm_object_utils(cpu01_case)
    rand int unsigned request_delay;
    rand int unsigned response_delay;
    rand bit [31:0] operand;
    constraint legal_delays {request_delay inside {[0:12]}; response_delay inside {[0:24]};}
    bit [31:0] image[$];
    bit fetch_fault, data_fault, reset_during_request;
    int unsigned reset_phase, reset_duration = 3;
    bit [31:0] fault_address;
    int unsigned minimum_events = 2;
    function new(string name="cpu01_case"); super.new(name); endfunction
  endclass

  class cpu01_retire_item extends uvm_sequence_item;
    `uvm_object_utils(cpu01_retire_item)
    cpu01_retire_t value;
    function new(string name="cpu01_retire_item"); super.new(name); endfunction
  endclass

  class cpu01_bus_item extends uvm_sequence_item;
    `uvm_object_utils(cpu01_bus_item)
    bit instruction, write_access, error;
    bit [31:0] address, write_data, read_data;
    bit [3:0] strobes;
    int unsigned request_wait, response_wait;
    function new(string name="cpu01_bus_item"); super.new(name); endfunction
  endclass

  class cpu01_sequencer extends uvm_sequencer#(cpu01_case);
    `uvm_component_utils(cpu01_sequencer)
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
  endclass

  // Independent passive monitor checks transaction accounting, including reset.
  class cpu01_bus_monitor extends uvm_monitor;
    `uvm_component_utils(cpu01_bus_monitor)
    virtual cpu01_uvm_if vif;
    uvm_analysis_port#(cpu01_bus_item) ap;
    uvm_analysis_imp_done#(cpu01_case,cpu01_bus_monitor) done_export;
    cpu01_bus_item active;
    int unsigned waiting, accepted, responded, reset_canceled;
    int unsigned sample_cycle, accept_cycle;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);done_export=new("done_export",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu01_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","Bus monitor needs interface")
    endfunction
    function void check_quiescent(string boundary);
      if(active!=null)
        `uvm_fatal("BUS_PENDING",$sformatf("%s with an unanswered request at %08x",boundary,active.address))
      if(accepted!=responded+reset_canceled)
        `uvm_fatal("BUS_ACCOUNTING",$sformatf("%s accepted=%0d responded=%0d reset_canceled=%0d",
          boundary,accepted,responded,reset_canceled))
    endfunction
    function void write_done(cpu01_case item);
      check_quiescent(item.get_name());
      if(vif.req_valid)
        `uvm_fatal("BUS_AFTER_HALT","A completed program still presents a memory request")
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);check_quiescent("end of test");
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU01_BUS_ACCOUNTED",$sformatf("accepted=%0d responded=%0d reset_canceled=%0d",
        accepted,responded,reset_canceled),UVM_LOW)
    endfunction
    task run_phase(uvm_phase phase);
      waiting=0;
      forever begin
        @(posedge vif.clk);
        sample_cycle++;
        if(!vif.rst_n) begin
          // Reset cancels the endpoint and fabric together. Count each live
          // request once, even if reset remains asserted for several cycles.
          if(active!=null) reset_canceled++;
          active=null;waiting=0;
        end
        else begin
          if(vif.req_valid && !vif.req_ready) waiting++;
          if(vif.req_valid && vif.req_ready) begin
            if(active!=null) `uvm_fatal("BUS_CREDIT","Second request while one is outstanding")
            active=cpu01_bus_item::type_id::create("active");
            active.instruction=vif.req_instr;active.write_access=vif.req_write;
            active.address=vif.req_addr;active.write_data=vif.req_wdata;
            active.strobes=vif.req_wstrb;active.request_wait=waiting;waiting=0;
            accepted++;accept_cycle=sample_cycle;
          end
          if(vif.rsp_valid && vif.rsp_ready) begin
            if(active==null) `uvm_fatal("BUS_CREDIT","Response without a live request")
            // Handshake-to-handshake latency: next-cycle response is one,
            // independent of how many cycles valid was offered beforehand.
            active.response_wait=sample_cycle-accept_cycle;
            if(active.response_wait==0)
              `uvm_fatal("BUS_LATENCY","CPU1 accepted a response on its request-acceptance edge")
            active.error=vif.rsp_error;active.read_data=vif.rsp_rdata;
            responded++;ap.write(active);active=null;
          end
        end
      end
    endtask
  endclass

  class cpu01_retire_monitor extends uvm_monitor;
    `uvm_component_utils(cpu01_retire_monitor)
    virtual cpu01_uvm_if vif;
    uvm_analysis_port#(cpu01_retire_item) ap;
    function new(string name,uvm_component parent);
      super.new(name,parent);ap=new("ap",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu01_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","Retirement monitor needs interface")
    endfunction
    virtual function void transform(cpu01_retire_item item); endfunction
    virtual function void publish(cpu01_retire_item item);ap.write(item);endfunction
    task run_phase(uvm_phase phase);
      cpu01_retire_item item;
      forever begin
        @(posedge vif.clk);#1;
        if(vif.rst_n && vif.retired.valid) begin
          item=cpu01_retire_item::type_id::create("item");item.value=vif.retired;
          transform(item);publish(item);
        end
      end
    endtask
  endclass

  // Negative test: a factory override must be detected by the normal checker.
  class cpu01_corrupt_monitor extends cpu01_retire_monitor;
    `uvm_component_utils(cpu01_corrupt_monitor)
    bit corrupted;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void transform(cpu01_retire_item item);
      if(item.value.rd_we && item.value.mem_rmask!=0 && !corrupted) begin
        item.value.rd_wdata ^= 32'h1;corrupted=1;
      end
    endfunction
  endclass

  // Repeat one genuine observed retirement on the normal analysis boundary.
  // The reference/checker must reject the duplicate before consuming a fetch.
  class cpu01_duplicate_monitor extends cpu01_retire_monitor;
    `uvm_component_utils(cpu01_duplicate_monitor)
    bit duplicated;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    virtual function void publish(cpu01_retire_item item);
      ap.write(item);
      if(!duplicated)begin duplicated=1;ap.write(item);end
    endfunction
  endclass

  class cpu01_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(cpu01_scoreboard)
    uvm_analysis_imp_start#(cpu01_case,cpu01_scoreboard) start_export;
    uvm_analysis_imp_done#(cpu01_case,cpu01_scoreboard) done_export;
    uvm_analysis_imp_retire#(cpu01_retire_item,cpu01_scoreboard) retire_export;
    uvm_analysis_imp_bus#(cpu01_bus_item,cpu01_scoreboard) bus_export;
    cpu01_reference reference;
    cpu01_case current;
    cpu01_bus_item fetch_responses[$];
    cpu01_bus_item data_responses[$];
    int unsigned compared, cases_completed, case_events, epochs;
    int unsigned reset_zero_checks,reset_dirty_checks,reset_prefix_epochs;
    bit [31:0] epoch_zero_reads,epoch_dirty_writes;
    bit have_last_order;
    bit [63:0] last_order;
    function new(string name,uvm_component parent);
      super.new(name,parent);start_export=new("start_export",this);
      done_export=new("done_export",this);retire_export=new("retire_export",this);
      bus_export=new("bus_export",this);
    endfunction
    function void write_start(cpu01_case item);
      // The endpoint and fabric reset together. Completed observations from
      // an interrupted epoch must not be paired with the restarted program.
      current=item;reference=new();fetch_responses.delete();data_responses.delete();
      case_events=0;epochs++;have_last_order=0;epoch_zero_reads=0;epoch_dirty_writes=0;
      foreach(item.image[i]) reference.put_word(4*i,item.image[i]);
    endfunction
    function void write_bus(cpu01_bus_item item);
      if(item.instruction) fetch_responses.push_back(item);
      else data_responses.push_back(item);
    endfunction
    function void write_retire(cpu01_retire_item item);
      cpu01_retire_t expected;
      cpu01_bus_item bus;
      bit fetch_error, data_error;
      bit [31:0] model_pc, model_instruction, data_address, data_beat;
      int signed store_offset;
      if(reference==null || current==null) `uvm_fatal("NO_PROGRAM","Retirement before reset/image setup")
      if(have_last_order && item.value.order<=last_order)begin
        `uvm_fatal("CPU01_DUPLICATE_RETIRE","Retirement order repeated or moved backwards within one reset epoch")
        return;
      end
      last_order=item.value.order;have_last_order=1;
      // Snapshot the independent fetch before step can advance PC or modify
      // reference memory (including a store to the instruction's own word).
      // Fetch-fault retirement has insn=0, so the trace is never the oracle.
      model_pc=reference.pc;model_instruction=reference.get_word(model_pc);
      fetch_error=model_pc>REF_MEM_BYTES-4 ||
        (current.fetch_fault && {model_pc[31:2],2'b0}==current.fault_address);
      if(model_pc[1:0]==0) begin
        if(fetch_responses.size()!=1)
          `uvm_fatal("FETCH_RETIRE","Retirement lacks exactly one completed instruction fetch")
        bus=fetch_responses.pop_front();
        if(bus.address!=model_pc || bus.write_access || bus.strobes!=0 || bus.error!=fetch_error)
          `uvm_fatal("FETCH_RETIRE",$sformatf("Expected fetch pc=%08x error=%0b; observed address=%08x write=%0b strobes=%x error=%0b",
            model_pc,fetch_error,bus.address,bus.write_access,bus.strobes,bus.error))
        if(!fetch_error && bus.read_data!=model_instruction)
          `uvm_fatal("FETCH_DATA",$sformatf("Expected instruction %08x at %08x, bus returned %08x",
            model_instruction,model_pc,bus.read_data))
      end else if(fetch_responses.size()!=0)
        `uvm_fatal("FETCH_RETIRE","A misaligned instruction address issued a memory transaction")

      // Match the memory endpoint's beat-address fault policy using only
      // independently modeled source registers and ISA immediate fields.
      // The reference step separately checks legality and alignment first.
      data_error=0;data_address=0;data_beat=0;store_offset=0;
      if(!fetch_error && model_pc[1:0]==0) begin
        if(model_instruction[6:0]==7'h03) begin
          data_address=reference.regs[model_instruction[19:15]]+
            $unsigned($signed(model_instruction) >>> 20);
        end else if(model_instruction[6:0]==7'h23) begin
          store_offset=-int'(model_instruction[31])*2048+
            int'(model_instruction[30:25])*32+int'(model_instruction[11:7]);
          data_address=reference.regs[model_instruction[19:15]]+$unsigned(store_offset);
        end
        if(model_instruction[6:0]==7'h03 || model_instruction[6:0]==7'h23) begin
          data_beat={data_address[31:2],2'b0};
          data_error=data_beat>REF_MEM_BYTES-4 ||
            (current.data_fault && data_beat==current.fault_address);
        end
      end
      expected=reference.step(fetch_error,data_error);
      if(item.value !== expected)
        `uvm_fatal("CPU01_DIFF",$sformatf("case=%s order=%0d expected=%p observed=%p",
                    current.get_name(),expected.order,expected,item.value))
      if(current.reset_during_request && model_pc<248)begin
        int regno;
        regno=int'(model_pc/4)%31+1;
        if(!item.value.rd_we || int'(item.value.rd_addr)!=regno ||
           item.value.rd_wdata!=(model_pc<124?32'b0:32'(regno)))begin
          `uvm_fatal("CPU01_RESET_GPR","Reset prefix did not expose zero state followed by distinct dirty registers")
          return;
        end
        if(model_pc<124)begin epoch_zero_reads[regno]=1;reset_zero_checks++;end
        else begin epoch_dirty_writes[regno]=1;reset_dirty_checks++;end
        if(model_pc==244)begin
          if(epoch_zero_reads!=32'hfffffffe || epoch_dirty_writes!=32'hfffffffe)
            `uvm_fatal("CPU01_RESET_GPR","Reset prefix omitted an architectural register")
          reset_prefix_epochs++;
          `uvm_info("CPU01_RESET_PRELUDE",$sformatf("epoch=%0d zero_registers=%08h dirty_registers=%08h",
            epochs,epoch_zero_reads,epoch_dirty_writes),UVM_LOW)
        end
      end
      if(expected.mem_rmask!=0 || expected.mem_wmask!=0 ||
         (expected.trap && (expected.cause==5 || expected.cause==7))) begin
        if(data_responses.size()!=1) `uvm_fatal("BUS_RETIRE","Memory retirement lacks exactly one bus response")
        bus=data_responses.pop_front();
        if(expected.trap) begin
          if(!bus.error || bus.address!={expected.tval[31:2],2'b0} ||
             bus.write_access!=(expected.cause==7))
            `uvm_fatal("BUS_RETIRE","Access-fault bus address, direction or error differs from independent expectation")
        end else begin
          if(bus.error || bus.address!={expected.mem_addr[31:2],2'b0} ||
             bus.write_access!=(expected.mem_wmask!=0))
            `uvm_fatal("BUS_RETIRE","Memory trace and observed bus address/direction disagree")
          if(bus.write_access && (bus.strobes!=expected.mem_wmask || bus.write_data!=expected.mem_wdata))
            `uvm_fatal("BUS_RETIRE","Store bus payload differs from architectural store")
          if(!bus.write_access && bus.read_data!=expected.mem_rdata)
            `uvm_fatal("BUS_RETIRE","Load bus data differs from independent memory")
        end
      end else if(data_responses.size()!=0)
        `uvm_fatal("BUS_RETIRE","An instruction without a data transaction produced a memory response")
      compared++;case_events++;
    endfunction
    function void write_done(cpu01_case item);
      if(reference==null || !reference.halted || case_events<item.minimum_events ||
         fetch_responses.size()!=0 || data_responses.size()!=0)
        `uvm_fatal("INCOMPLETE_CASE",$sformatf("%s incomplete, %0d events",item.get_name(),case_events))
      cases_completed++;
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(compared==0 || cases_completed==0) `uvm_fatal("VACUOUS_PASS","No completed checked programs")
      if(fetch_responses.size()!=0) `uvm_fatal("PENDING_FETCH","Unchecked instruction fetches at end of test")
      if(data_responses.size()!=0) `uvm_fatal("PENDING_DATA","Unchecked memory actions at end of test")
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU01_CHECKED",$sformatf("completed_cases=%0d compared_retirements=%0d reset_epochs=%0d",
        cases_completed,compared,epochs),UVM_LOW)
      if(reset_prefix_epochs!=0)
        `uvm_info("CPU01_RESET_GPRS",$sformatf("prefix_epochs=%0d zero_checks=%0d dirty_checks=%0d",
          reset_prefix_epochs,reset_zero_checks,reset_dirty_checks),UVM_LOW)
    endfunction
  endclass

  class cpu01_coverage extends uvm_component;
    `uvm_component_utils(cpu01_coverage)
    uvm_analysis_imp_retire#(cpu01_retire_item,cpu01_coverage) retire_export;
    uvm_analysis_imp_bus#(cpu01_bus_item,cpu01_coverage) bus_export;
    covergroup retire_cg with function sample(bit [6:0] opcode,bit [2:0] funct3,
                       bit trap,int unsigned cause,bit rd_zero,bit [1:0] lane,
                       bit memory_access,bit store);
      option.per_instance=1;
      operation: coverpoint opcode iff(!trap) {
        bins lui={'h37};bins auipc={'h17};bins jal={'h6f};bins jalr={'h67};
        bins branch={'h63};bins load={'h03};bins store_op={'h23};
        bins immediate={'h13};bins register_op={'h33};bins fence={'h0f};
      }
      alu_function: coverpoint funct3 iff(!trap && (opcode=='h13 || opcode=='h33)) {bins all_functions[]={[0:7]};}
      trap_reason: coverpoint cause iff(trap) {bins instruction_access={1};bins illegal={2};
        bins breakpoint={3};bins load_alignment={4};bins load_access={5};
        bins store_alignment={6};bins store_access={7};bins ecall={11};}
      destination: coverpoint rd_zero iff(!trap &&
        (opcode inside {7'h37,7'h17,7'h6f,7'h67,7'h03,7'h13,7'h33})) {
        bins zero={1};bins nonzero={0};
      }
      byte_lane: coverpoint lane iff(memory_access && funct3==0) {bins lanes[]={[0:3]};}
      memory_direction: coverpoint store iff(memory_access && funct3==0) {bins load={0};bins store={1};}
      byte_direction_lane: cross byte_lane,memory_direction;
    endgroup
    covergroup bus_cg with function sample(int unsigned reqwait,int unsigned rspwait,
                                           bit instruction,bit error);
      option.per_instance=1;
      request_wait: coverpoint reqwait {bins zero={0};bins short_wait={[1:3]};bins long_wait={[4:64]};}
      response_wait: coverpoint rspwait {bins short_wait={[1:3]};bins medium_wait={[4:12]};bins long_wait={[13:128]};}
      kind: coverpoint instruction {bins data={0};bins fetch={1};}
      status: coverpoint error {bins success={0};bins fault={1};}
      request_kind: cross request_wait,kind;
      response_kind: cross response_wait,kind;
      fault_kind: cross status,kind;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);retire_export=new("retire_export",this);
      bus_export=new("bus_export",this);retire_cg=new();bus_cg=new();
    endfunction
    function void write_retire(cpu01_retire_item item);
      retire_cg.sample(item.value.insn[6:0],item.value.insn[14:12],item.value.trap,
        int'(item.value.cause),item.value.insn[11:7]==0,item.value.mem_addr[1:0],
        (item.value.mem_rmask|item.value.mem_wmask)!=0,item.value.mem_wmask!=0);
    endfunction
    function void write_bus(cpu01_bus_item item);
      bus_cg.sample(item.request_wait,item.response_wait,item.instruction,item.error);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("CPU01_COVERAGE",$sformatf("retirement=%0.2f%% bus=%0.2f%% (coverage is not an ISA proof)",
        retire_cg.get_inst_coverage(),bus_cg.get_inst_coverage()),UVM_LOW)
    endfunction
  endclass

  class cpu01_memory_driver extends uvm_driver#(cpu01_case);
    `uvm_component_utils(cpu01_memory_driver)
    virtual cpu01_uvm_if vif;
    uvm_analysis_port#(cpu01_case) start_ap,done_ap;
    bit [7:0] memory[REF_MEM_BYTES];
    bit [33:0] observed_reset_phases;
    covergroup reset_cg with function sample(int unsigned phase_id,int unsigned duration);
      option.per_instance=1;
      phase:coverpoint phase_id {bins phases[]={[0:16]};}
      length:coverpoint duration {bins one={1};bins four={4};}
      phase_length:cross phase,length;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);start_ap=new("start_ap",this);done_ap=new("done_ap",this);reset_cg=new();
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu01_uvm_if)::get(this,"","vif",vif))
        `uvm_fatal("NO_VIF","Driver needs interface")
    endfunction
    task initialize_case(cpu01_case item,bit interrupted=0,bit response_collision=0,bit request_collision=0);
      vif.rst_n=0;
      // On an acceptance collision the endpoint's ready remains asserted
      // across the reset edge. Reset takes priority at both endpoints.
      if(!request_collision)vif.req_ready=0;
      // A collision keeps the already offered response visible on the first
      // reset edge. It must neither retire nor acquire a new-epoch owner.
      if(!response_collision)begin vif.rsp_valid=0;vif.rsp_error=0;vif.rsp_rdata=0;end
      foreach(memory[i]) memory[i]=0;
      foreach(item.image[i]) for(int b=0;b<4;b++) memory[4*i+b]=item.image[i][8*b+:8];
      repeat(interrupted?item.reset_duration:3) @(negedge vif.clk);
      vif.req_ready=0;vif.rsp_valid=0;vif.rsp_error=0;vif.rsp_rdata=0;
      if(vif.retired!='0 || vif.halted || vif.instret!=0 || vif.cycles!=0 ||
         vif.trap_pc!=0 || vif.trap_cause!=0 || vif.trap_value!=0 ||
         vif.req_valid || vif.rsp_ready)
        `uvm_fatal("CPU01_RESET_STATE","Reset retained trace, trap, counter, halt, or bus ownership state")
      start_ap.write(item);vif.rst_n=1;
    endtask
    task execute_case(cpu01_case item);
      bit pending,saved_write,saved_error,saved_instruction,did_reset;
      bit reset_now,fetch_completed,data_read_completed,data_write_completed;
      bit [31:0] address,write_data;
      bit [3:0] strobes;
      int unsigned request_left,response_left,cycles;
      pending=0;did_reset=0;cycles=0;
      request_left=item.request_delay;response_left=0;
      @(negedge vif.clk);initialize_case(item);
      while(!vif.halted || (item.reset_during_request && !did_reset)) begin
        if(cycles++>200000) `uvm_fatal("WATCHDOG",$sformatf("Program %s did not halt",item.get_name()))
        vif.req_ready=!pending && request_left==0;
        vif.rsp_valid=pending && response_left==0;
        vif.rsp_error=saved_error;vif.rsp_rdata=0;
        if(pending && !saved_error && !saved_write)
          for(int b=0;b<4;b++) vif.rsp_rdata[8*b+:8]=memory[address+b];
        // Observe public handshakes and the single-cycle gap after a completed
        // instruction fetch. No private state is used to choose a reset phase.
        reset_now=0;
        // Every reset target is armed only after the independently checked
        // program has read all reset GPR values and dirtied x1 through x31.
        if(item.reset_during_request && !did_reset && vif.instret>=62)case(item.reset_phase)
          0:reset_now=vif.req_valid&&vif.req_instr&&!vif.req_ready;
          1:reset_now=pending&&saved_instruction&&!vif.rsp_valid;
          2:reset_now=pending&&saved_instruction&&vif.rsp_valid&&vif.rsp_ready;
          3:reset_now=fetch_completed&&!vif.req_valid&&!vif.rsp_ready&&!vif.halted;
          4:reset_now=vif.req_valid&&!vif.req_instr&&!vif.req_write&&!vif.req_ready;
          5:reset_now=vif.req_valid&&!vif.req_instr&&vif.req_write&&!vif.req_ready;
          6:reset_now=pending&&!saved_instruction&&!saved_write&&!vif.rsp_valid;
          7:reset_now=pending&&!saved_instruction&&saved_write&&!vif.rsp_valid;
          8:reset_now=pending&&!saved_instruction&&!saved_write&&vif.rsp_valid&&vif.rsp_ready;
          9:reset_now=pending&&!saved_instruction&&saved_write&&vif.rsp_valid&&vif.rsp_ready;
          10:reset_now=vif.retired.valid&&!vif.retired.trap;
          11:reset_now=vif.halted;
          12:reset_now=vif.req_valid&&vif.req_instr&&vif.req_ready;
          13:reset_now=vif.req_valid&&!vif.req_instr&&!vif.req_write&&vif.req_ready;
          14:reset_now=vif.req_valid&&!vif.req_instr&&vif.req_write&&vif.req_ready;
          15:reset_now=data_read_completed&&vif.retired.valid&&vif.retired.mem_rmask!=0;
          16:reset_now=data_write_completed&&vif.retired.valid&&vif.retired.mem_wmask!=0;
          default:`uvm_fatal("CPU01_RESET_PHASE","Unknown directed reset phase")
        endcase
        if(reset_now)begin
          reset_cg.sample(item.reset_phase,item.reset_duration);
          observed_reset_phases[item.reset_phase*2+(item.reset_duration==4)]=1;
          `uvm_info("CPU01_RESET_PHASE",$sformatf("phase=%0d duration=%0d pending=%0b response_collision=%0b request_collision=%0b armed_retirements=%0d",
            item.reset_phase,item.reset_duration,pending,vif.rsp_valid&&vif.rsp_ready,
            vif.req_valid&&vif.req_ready,vif.instret),UVM_LOW)
          initialize_case(item,1,vif.rsp_valid&&vif.rsp_ready,vif.req_valid&&vif.req_ready);
          pending=0;did_reset=1;fetch_completed=0;data_read_completed=0;data_write_completed=0;
          request_left=item.request_delay;response_left=0;
          continue;
        end
        fetch_completed=0;data_read_completed=0;data_write_completed=0;
        @(posedge vif.clk);
        if(vif.req_valid && !vif.req_ready && request_left!=0) request_left--;
        if(pending && response_left!=0) response_left--;
        if(vif.req_valid && vif.req_ready) begin
          pending=1;address=vif.req_addr;write_data=vif.req_wdata;strobes=vif.req_wstrb;
          saved_write=vif.req_write;saved_instruction=vif.req_instr;
          saved_error=address>REF_MEM_BYTES-4 || (address==item.fault_address &&
            (vif.req_instr ? item.fetch_fault : item.data_fault));
          response_left=item.response_delay;
        end
        if(vif.rsp_valid && vif.rsp_ready) begin
          fetch_completed=saved_instruction&&!saved_error;
          data_read_completed=!saved_instruction&&!saved_write&&!saved_error;
          data_write_completed=!saved_instruction&&saved_write&&!saved_error;
          if(!saved_error && saved_write)
            for(int b=0;b<4;b++) if(strobes[b]) memory[address+b]=write_data[8*b+:8];
          pending=0;request_left=item.request_delay;
        end
        @(negedge vif.clk);
      end
      if(item.reset_during_request&&!did_reset)
        `uvm_fatal("CPU01_RESET_MISSED","Directed reset phase was never reached")
      if(pending)
        `uvm_fatal("DRIVER_PENDING","Core halted while its accepted memory request was unanswered")
      vif.req_ready=0;vif.rsp_valid=0;
      done_ap.write(item);
    endtask
    task run_phase(uvm_phase phase);
      cpu01_case item;
      forever begin
        seq_item_port.get_next_item(item);execute_case(item);seq_item_port.item_done();
      end
    endtask
  endclass

  class cpu01_agent extends uvm_agent;
    `uvm_component_utils(cpu01_agent)
    cpu01_sequencer sequencer;
    cpu01_memory_driver driver;
    cpu01_bus_monitor monitor;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);monitor=cpu01_bus_monitor::type_id::create("monitor",this);
      if(get_is_active()==UVM_ACTIVE) begin
        sequencer=cpu01_sequencer::type_id::create("sequencer",this);
        driver=cpu01_memory_driver::type_id::create("driver",this);
      end
    endfunction
    function void connect_phase(uvm_phase phase);
      if(get_is_active()==UVM_ACTIVE) driver.seq_item_port.connect(sequencer.seq_item_export);
    endfunction
  endclass

  class cpu01_env extends uvm_env;
    `uvm_component_utils(cpu01_env)
    cpu01_agent memory_agent;
    cpu01_retire_monitor retire_monitor;
    cpu01_scoreboard scoreboard;
    cpu01_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      memory_agent=cpu01_agent::type_id::create("memory_agent",this);
      retire_monitor=cpu01_retire_monitor::type_id::create("retire_monitor",this);
      scoreboard=cpu01_scoreboard::type_id::create("scoreboard",this);
      coverage=cpu01_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      if(memory_agent.get_is_active()!=UVM_ACTIVE)
        `uvm_fatal("ACTIVE_REQUIRED","CPU1 top requires a memory responder; passive agent is for later SoC reuse")
      memory_agent.driver.start_ap.connect(scoreboard.start_export);
      memory_agent.driver.done_ap.connect(scoreboard.done_export);
      memory_agent.driver.done_ap.connect(memory_agent.monitor.done_export);
      retire_monitor.ap.connect(scoreboard.retire_export);
      retire_monitor.ap.connect(coverage.retire_export);
      memory_agent.monitor.ap.connect(scoreboard.bus_export);
      memory_agent.monitor.ap.connect(coverage.bus_export);
    endfunction
  endclass

  class cpu01_program_sequence extends uvm_sequence#(cpu01_case);
    `uvm_object_utils(cpu01_program_sequence)
    int unsigned programs=8;
    bit faults,reset_stress,latency_stress;
    function new(string name="cpu01_program_sequence");super.new(name);endfunction
    task body();
      cpu01_case item;
      for(int n=0;n<int'(programs);n++) begin
        item=cpu01_case::type_id::create($sformatf("program_%0d",n));
        start_item(item);
        if(!item.randomize()) `uvm_fatal("RANDOMIZE","Constraint solving failed; install/configure Z3")
        if(latency_stress) begin item.request_delay=31;item.response_delay=63;end
        item.reset_during_request=reset_stress;
        if(reset_stress)begin
          item.request_delay=5;item.response_delay=7;
          item.reset_phase=n/2;item.reset_duration=(n%2)?4:1;
          item.minimum_events=63;
          // These first 31 real instructions expose each reset GPR value to
          // the independent ISA scoreboard before any nonzero overwrite.
          for(int r=1;r<32;r++)item.image.push_back(i_insn(0,r,0,r));
          // Distinct nonzero values make failure to reset a register visible
          // when the same prefix runs in the restarted architectural epoch.
          for(int r=1;r<32;r++)item.image.push_back(i_insn(r,0,0,r));
        end
        item.image.push_back(32'h000010b7); // lui x1,1 -> data at 0x1000
        item.image.push_back({item.operand[31:12],5'd2,7'h37});
        item.image.push_back(i_insn(int'(item.operand[11:0]),2,0,2));
        if(faults) begin
          case(n%8)
            0: begin item.fetch_fault=1;item.fault_address=4;end
            1: item.image.push_back(32'hffffffff);
            2: item.image.push_back(i_insn(1,1,2,3,'h03));
            3: item.image.push_back(s_insn(1,2,1,2));
            4: begin
              item.data_fault=1;item.fault_address='h1000;
              if(n>=8) begin
                // Safe traffic must complete before the selected beat faults.
                // A negative immediate names byte 0x1001 in fault beat 0x1000.
                item.image.push_back(s_insn(4,2,1,2));
                item.image.push_back(i_insn(4,1,2,3,'h03));
                item.image.push_back(i_insn(4,1,0,4));
                item.image.push_back(i_insn(-3,4,0,3,'h03));
              end else item.image.push_back(i_insn(0,1,2,3,'h03));
            end
            5: begin
              item.data_fault=1;item.fault_address='h1000;
              if(n>=8) begin
                item.image.push_back(s_insn(4,2,1,2));
                item.image.push_back(i_insn(4,1,2,3,'h03));
                item.image.push_back(i_insn(4,1,0,4));
                item.image.push_back(s_insn(-3,2,4,0));
              end else item.image.push_back(s_insn(0,2,1,2));
            end
            6: item.image.push_back(32'h00000073);
            7: item.image.push_back(32'h40001013); // reserved SLLI encoding
          endcase
        end else begin
          for(int f=0;f<8;f++) begin
            item.image.push_back(r_insn(0,2,2,f,3+f));
            item.image.push_back(i_insn(f==1 || f==5 ? 31 : -7,2,f,12+f));
          end
          item.image.push_back(r_insn('h20,2,2,0,4));
          item.image.push_back(i_insn('h41f,2,5,5));
          item.image.push_back(r_insn('h20,2,2,5,6));
          item.image.push_back(s_insn(0,2,1,2));
          for(int lane=0;lane<4;lane++) begin
            item.image.push_back(s_insn(lane,2,1,0));
            item.image.push_back(i_insn(lane,1,0,7,'h03));
            item.image.push_back(i_insn(lane,1,4,8,'h03));
          end
          item.image.push_back(s_insn(2,2,1,1));
          item.image.push_back(i_insn(2,1,1,9,'h03));
          item.image.push_back(i_insn(2,1,5,10,'h03));
          item.image.push_back(i_insn(0,1,2,11,'h03));
          item.image.push_back(b_insn(8,2,2,0)); // taken, must skip poison
          item.image.push_back(32'hffffffff);
          item.image.push_back(32'h00800c6f); // jal x24,+8
          item.image.push_back(32'hffffffff);
          item.image.push_back(32'h00000c97); // auipc x25,0
          item.image.push_back(i_insn(13,25,0,25)); // target+1 exercises JALR bit 0
          item.image.push_back(i_insn(0,25,0,26,'h67));
          item.image.push_back(32'h0ff0000f); // fence
          item.image.push_back(i_insn(99,0,0,0));
        end
        item.image.push_back(32'h00100073); // terminal EEI breakpoint
        finish_item(item);
      end
    endtask
  endclass

  class cpu01_base_test extends uvm_test;
    `uvm_component_utils(cpu01_base_test)
    cpu01_env env;
    int unsigned programs=8;
    bit faults,reset_stress,latency_stress;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);env=cpu01_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu01_program_sequence seq;
      phase.raise_objection(this);
      seq=cpu01_program_sequence::type_id::create("seq");
      seq.programs=programs;seq.faults=faults;seq.reset_stress=reset_stress;seq.latency_stress=latency_stress;
      seq.start(env.memory_agent.sequencer);
      if(reset_stress && env.memory_agent.driver.observed_reset_phases!=34'h3ffffffff)
        `uvm_fatal("CPU01_RESET_MATRIX","The 17 reset phases by 2 reset durations were not all exercised")
      phase.drop_objection(this);
    endtask
  endclass
  class cpu01_smoke_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_smoke_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=2;endfunction
  endclass
  class cpu01_random_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_random_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=40;endfunction
  endclass
  class cpu01_fault_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_fault_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=16;faults=1;endfunction
  endclass
  class cpu01_reset_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=34;reset_stress=1;endfunction
  endclass
  class cpu01_latency_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_latency_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=4;latency_stress=1;endfunction
  endclass
  class cpu01_mutation_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu01_retire_monitor::type_id::set_type_override(cpu01_corrupt_monitor::get_type());
      super.build_phase(phase);
    endfunction
  endclass
  class cpu01_duplicate_retirement_mutation_test extends cpu01_base_test;
    `uvm_component_utils(cpu01_duplicate_retirement_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);programs=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu01_retire_monitor::type_id::set_type_override(cpu01_duplicate_monitor::get_type());
      super.build_phase(phase);
    endfunction
  endclass
endpackage
