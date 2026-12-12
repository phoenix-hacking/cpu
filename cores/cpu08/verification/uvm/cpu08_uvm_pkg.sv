`timescale 1ns/1ps
package cpu08_uvm_pkg;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu08_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_program)
  `uvm_analysis_imp_decl(_observe)

  class cpu08_program_item extends uvm_sequence_item;
    `uvm_object_utils(cpu08_program_item)
    rand int unsigned profile,variant,max_wait,ready_gap;
    bit reset_midflight,restart;
    scheduling_image image_data;
    constraint bounded {profile inside {[0:14]};variant inside {[0:65535]};max_wait inside {0,3,7,31};ready_gap inside {[0:3]};}
    function new(string name="cpu08_program_item");super.new(name);endfunction
  endclass
  class cpu08_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu08_observation)
    int kind;
    bit[63:0] time_value;
    mem_req_t request;
    mem_rsp_t response;
    retire_t retirement;
    allocation_t allocated[2];issue_t issued[FU_COUNT];result_t completed[FU_COUNT];
    bit[FU_COUNT-1:0] issue_ready,result_ready;
    backend_debug_t debug;
    int retire_width;
    function new(string name="cpu08_observation");super.new(name);endfunction
  endclass
  class cpu08_sequence extends uvm_sequence#(cpu08_program_item);
    `uvm_object_utils(cpu08_sequence)
    int scenario,count;
    bit reset_work;
    function new(string name="cpu08_sequence");super.new(name);scenario=0;count=2;endfunction
    task body();
      for(int n=0;n<count;n++)begin
        cpu08_program_item item_data=cpu08_program_item::type_id::create($sformatf("program_%0d",n));
        start_item(item_data);
        if(!item_data.randomize() with {profile==local::scenario;})`uvm_fatal("CPU08_RANDOMIZE","Constrained transaction failed")
        if(scenario==4||scenario==7)item_data.variant=32'(n);
        item_data.reset_midflight=reset_work;
        if(reset_work)item_data.max_wait=31;
        finish_item(item_data);
      end
    endtask
  endclass
  class cpu08_driver extends uvm_driver#(cpu08_program_item);
    `uvm_component_utils(cpu08_driver)
    virtual cpu08_uvm_if vif;
    uvm_analysis_port#(cpu08_program_item) start_ap;
    rv64_memory physical;
    cpu08_program_item current;
    mem_req_t pending;
    mem_rsp_t response;
    bit memory_busy;
    int delay_count;
    function new(string name,uvm_component parent);super.new(name,parent);start_ap=new("start_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu08_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU08_CONFIG","Missing virtual interface")
    endfunction
    task cold_start(cpu08_program_item item_data);
      @(negedge vif.clk);vif.rst_n=0;vif.active=0;vif.done=0;vif.commit_ready=0;vif.prediction_enable=1;
      item_data.image_data=new(int'(item_data.profile),item_data.variant);
      if (item_data.profile == 5) item_data.image_data.pending_alias_suite();
      if(item_data.profile==12)begin
        // Exercise the L2's uncached forwarding path with byte-backed device
        // space. Actual peripheral protocols remain the SMP/platform campaign.
        item_data.image_data.cursor=item_data.image_data.finish_pc;
        item_data.image_data.literal(29,64'h10000000);
        item_data.image_data.emit(ri(85,0,0,21));
        item_data.image_data.emit(ss(0,21,29,3));
        item_data.image_data.emit(ri(0,29,3,22,3));
        item_data.image_data.finish_pc=item_data.image_data.cursor;
        item_data.image_data.emit(32'h00100073);
      end
      physical=new();
      foreach(item_data.image_data.memory.bytes[address])physical.bytes[address]=item_data.image_data.memory.bytes[address];
      current=item_data;start_ap.write(item_data);
      repeat(5)@(negedge vif.clk);
      vif.rst_n=1;vif.active=1;vif.commit_ready=1;
    endtask
    task drive_programs();
      forever begin
        cpu08_program_item item_data;
        int cycles;
        bit reset_done;
        seq_item_port.get_next_item(item_data);item_data.restart=0;
        cold_start(item_data);cycles=0;reset_done=0;
        while(!vif.done && cycles<200000)begin
          @(negedge vif.clk);cycles++;
          if(item_data.reset_midflight&&!reset_done&&cycles>20&&vif.debug.occupancy>1&&vif.debug.issued>vif.debug.completed)begin
            item_data.restart=1;reset_done=1;cold_start(item_data);cycles=0;
          end
        end
        if(!vif.done)`uvm_fatal("CPU08_TIMEOUT","Program did not reach independently checked terminal event")
        if(item_data.reset_midflight&&!reset_done)`uvm_fatal("CPU08_RESET","Reset did not overlap occupied scheduling window and unfinished execution")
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
            if(memory_busy)`uvm_fatal("CPU08_AGENT_OWNER","Duplicate physical request")
            pending=vif.mreq;memory_busy=1;delay_count=int'($urandom_range(current.max_wait,0));
            response='0;response.id=pending.id;response.error=physical.fault(pending.addr,8);
            if(pending.kind==MEM_READ)response.rdata=physical.read(pending.addr&~64'd7,8);
            else if(pending.kind!=MEM_WRITE)`uvm_fatal("CPU08_ATOMIC_ESCAPE","Atomic escaped the L2 serialization point")
          end
          if(vif.mrvalid&&vif.mrready)begin
            if(!memory_busy)`uvm_fatal("CPU08_AGENT_OWNER","Response without an outstanding request")
            if(!response.error&&pending.kind==MEM_WRITE)physical.masked_write(pending.addr,pending.wdata,pending.wstrb);
            memory_busy=0;
          end
        end
        @(negedge vif.clk);
        if(!vif.rst_n||!vif.active)begin vif.mready=0;vif.mrvalid=0;vif.mrsp='0;vif.commit_ready=0;end
        else begin
          vif.commit_ready=$urandom_range(3,0)!=0;
          vif.mready=!memory_busy&&($urandom_range(current.ready_gap,0)==0);
          if(memory_busy&&delay_count>0)delay_count--;
          vif.mrvalid=memory_busy&&delay_count==0;vif.mrsp=response;
        end
      end
    endtask
    task run_phase(uvm_phase phase);
      vif.rst_n=0;vif.active=0;vif.done=0;vif.commit_ready=0;vif.prediction_enable=1;
      fork drive_programs();memory_agent();join
    endtask
  endclass
  class cpu08_monitor extends uvm_component;
    `uvm_component_utils(cpu08_monitor)
    virtual cpu08_uvm_if vif;
    uvm_analysis_port#(cpu08_observation) observed_ap;
    function new(string name,uvm_component parent);super.new(name,parent);observed_ap=new("observed_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu08_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU08_CONFIG","Missing monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n&&vif.active)begin
          cpu08_observation o,snapshot;
          snapshot=new();snapshot.kind=5;snapshot.debug=vif.debug;
          for(int k=0;k<2;k++)snapshot.allocated[k]=vif.allocated[k];
          for(int k=0;k<FU_COUNT;k++)begin snapshot.issued[k]=vif.issued[k];snapshot.completed[k]=vif.completed[k];end
          snapshot.issue_ready=vif.issue_ready;snapshot.result_ready=vif.result_ready;
          o=new();o.kind=0;o.time_value=vif.time_value;observed_ap.write(o);
          if(vif.cvalid&&vif.cready)begin o=new();o.kind=1;o.request=vif.creq;observed_ap.write(o);end
          if(vif.crvalid&&vif.crready)begin o=new();o.kind=2;o.response=vif.crsp;observed_ap.write(o);end
          if(vif.mvalid&&vif.mready)begin o=new();o.kind=4;o.request=vif.mreq;observed_ap.write(o);end
          #1;
          snapshot.retire_width=0;
          for(int lane=0;lane<2;lane++)if(vif.retired[lane].valid)begin
            o=new();o.kind=3;o.retirement=vif.retired[lane];observed_ap.write(o);snapshot.retire_width++;
          end
          observed_ap.write(snapshot);
        end
      end
    endtask
  endclass
  class cpu08_scoreboard extends uvm_component;
    `uvm_component_utils(cpu08_scoreboard)
    uvm_analysis_imp_program#(cpu08_program_item,cpu08_scoreboard) program_in;
    uvm_analysis_imp_observe#(cpu08_observation,cpu08_scoreboard) observation_in;
    virtual cpu08_uvm_if vif;
    rv64_model model;
    rv64_memory visible;
    retire_t expected_effect;
    fp_vectors golden;
    scheduling_image image_data;
    mem_req_t held_core;
    bit core_busy,expected_sc,mutated;
    bit[63:0] expected_word;
    int mutation_mode,completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events;
    int allocations,issue_checks,dependency_checks,completed_results,killed_results,recoveries,dual_retire,cycles;
    int max_occupancy,result_conflicts,authorized_effects,uncached_effects,direct_writes;
    bit needs_uncached;
    bit serial_effect_seen[bit[63:0]];
    typedef struct packed {bit live,launched,complete;uop_t uop;bit[2:0][63:0] source_token,initial_value;result_t result;} ledger_t;
    ledger_t ledger[bit[63:0]];
    bit[63:0] last_token;
    function new(string name,uvm_component parent);
      super.new(name,parent);program_in=new("program_in",this);observation_in=new("observation_in",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);golden=new();
      if(!uvm_config_db#(virtual cpu08_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU08_CONFIG","Missing scoreboard interface")
      void'(uvm_config_db#(int)::get(this,"","mutation_mode",mutation_mode));
    endfunction
    function void write_program(cpu08_program_item p);
      image_data=p.image_data;model=new(image_data.memory,golden);model.reset(64'h80000000,0);
      visible=new();foreach(image_data.memory.bytes[a])visible.bytes[a]=image_data.memory.bytes[a];
      expected_effect='0;core_busy=0;ledger.delete();serial_effect_seen.delete();last_token=0;
      if(p.profile==12)needs_uncached=1;
      if(p.restart)reset_epochs++;
    endfunction
    function void write_observe(cpu08_observation o);
      retire_t got;
      string error_text,fatal_id;
      if(model==null)begin `uvm_fatal("CPU08_NO_MODEL","Observation before program configuration") return;end
      case(o.kind)
        0:model.tick(o.time_value);
        1:begin
          if(core_busy)begin `uvm_fatal("CPU08_BUS_OWNER","Two accepted core transactions") return;end
          core_busy=1;held_core=o.request;expected_word=visible.read(held_core.addr&~64'd7,8);
          expected_effect='0;if(held_core.kind!=MEM_READ)authorize_effect(held_core);
          expected_sc=model.reservation_valid&&model.reservation_byte_address==held_core.addr&&model.reservation_bytes==(1<<int'(held_core.size));
        end
        2:begin
          if(!core_busy||o.response.id!=held_core.id)begin `uvm_fatal("CPU08_BUS_OWNER","Response identity mismatch") return;end
          if(o.response.error)begin `uvm_fatal("CPU08_BUS_ERROR","Unexpected memory error") return;end
          if((held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)&&o.response.rdata!=expected_word)begin
            `uvm_fatal("CPU08_BUS_VALUE",$sformatf("Independent memory differs addr=%h got=%h expected=%h",held_core.addr,o.response.rdata,expected_word)) return;
          end
          if(held_core.kind==MEM_SC&&o.response.sc_success!=expected_sc)begin `uvm_fatal("CPU08_RESERVATION","False SC outcome") return;end
          if(!held_core.instruction)begin model.bus_result_valid=1;model.bus_result=expected_word;model.bus_sc_success=expected_sc;end
          if(expected_effect.mem_write)visible.masked_write(expected_effect.mem_addr,expected_effect.mem_wdata,expected_effect.mem_mask);
          core_busy=0;bus_checks++;
        end
        3:begin
          got=o.retirement;fatal_id=$sformatf("CPU%02d_DIFF",vif.stage);
          retire_owner(got);
          if(got.insn[6:0]==7'h1b||got.insn[6:0]==7'h3b)word_events++;
          if(got.fp_write)fp_events++;
          if(mutation_mode==1&&!mutated&&got.rd_write)begin
            got.rd_data^=1;mutated=1;fatal_id=$sformatf("CPU%02d_ARCH_VALUE",vif.stage);
          end
          error_text=model.check(got);
          if(error_text!="")begin `uvm_fatal(fatal_id,error_text) return;end
          compared_events++;
          if(got.trap)begin
            if(got.pc!=image_data.finish_pc||got.cause!=image_data.finish_cause)begin
              `uvm_fatal("CPU08_EARLY_TRAP","Unexpected terminal event") return;
            end
            completed_cases++;vif.done=1;
          end
        end
        4:if(o.request.kind==MEM_WRITE)begin
          bit direct_store;
          direct_store=core_busy&&held_core.kind==MEM_WRITE&&expected_effect.mem_write&&
            o.request.addr==expected_effect.mem_addr&&o.request.wstrb==expected_effect.mem_mask;
          if(direct_store)direct_writes++;
          for(int k=0;k<8;k++)if(o.request.wstrb[k])begin
            bit[7:0] expected_byte;
            expected_byte=direct_store?expected_effect.mem_wdata[k*8+:8]:visible.get8((o.request.addr&~64'd7)+64'(k));
            if(o.request.wdata[k*8+:8]!=expected_byte)begin
              `uvm_fatal("CPU08_WRITEBACK","Physical write differs from independently authorized visible memory or outstanding direct store") return;
            end
          end
        end
        5:check_backend(o);
        default:begin `uvm_fatal("CPU08_MONITOR","Unknown observation kind") return;end
      endcase
    endfunction
    function void authorize_effect(input mem_req_t request);
      rv64_model preview;
      bit[31:0] insn;
      bit legal;
      bit[63:0] expected_operand;
      bit[7:0] expected_mask;
      mem_kind_t expected_kind;
      bit[63:0] owner;
      owner=oldest_live();
      if(owner==0)begin `uvm_fatal("CPU08_SERVICE_OWNER","No live serial owner") return;end
      if(!ledger[owner].launched||ledger[owner].uop.kind!=OP_SERIAL||ledger[owner].uop.pc!=model.pc)begin
        `uvm_fatal("CPU08_SERVICE_OWNER","Side-effect service is not the launched oldest architectural instruction") return;
      end
      if(serial_effect_seen.exists(owner))begin `uvm_fatal("CPU08_SERVICE_DUPLICATE","An unretired head instruction was serviced twice") return;end
      serial_effect_seen[owner]=1;
      // Shallow-copy architectural state, then replace memory with a private
      // byte image. Executing the next ISA instruction cannot mutate the live
      // retirement model or the accepted-service visibility ledger.
      preview=new model;preview.memory=new();preview.bus_result_valid=0;
      foreach(visible.bytes[a])preview.memory.bytes[a]=visible.bytes[a];
      expected_effect=preview.step('0);
      if(expected_effect.trap||!expected_effect.mem_valid||expected_effect.mem_addr!=request.addr)begin
        `uvm_fatal("CPU08_SERVICE_EFFECT","Side-effecting request is not the next independent architectural memory instruction") return;
      end
      insn=expected_effect.insn;
      if(expected_effect.length==2)insn=expand64(insn[15:0],legal);
      expected_kind=MEM_WRITE;expected_operand=expected_effect.mem_wdata;expected_mask=expected_effect.mem_mask;
      if(insn[6:0]==7'h2f)begin
        expected_kind=insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO);
        expected_operand=model.x[insn[24:20]]<<(int'(request.addr[2:0])*8);
        expected_mask=8'(((1<<(1<<int'(insn[13:12])))-1)<<int'(request.addr[2:0]));
        if(request.amo!=insn[31:27]||request.size!={1'b0,insn[13:12]})begin
          `uvm_fatal("CPU08_SERVICE_EFFECT","Atomic kind or width differs from independent instruction bytes") return;
        end
      end
      if(expected_kind==MEM_LR)expected_mask=0;
      if(request.size!={1'b0,insn[13:12]}||request.kind!=expected_kind||request.wstrb!=expected_mask||
         (request.kind!=MEM_LR&&((request.wdata^expected_operand)&model.mask64(expected_mask))!=0))begin
        `uvm_fatal("CPU08_SERVICE_EFFECT","Memory command/mask/data differs from independent next instruction") return;
      end
      authorized_effects++;
      if(request.addr[63:31]!=33'd1)uncached_effects++;
    endfunction
    function bit[63:0] oldest_live();
      bit[63:0] first;
      first=0;foreach(ledger[t])if(ledger[t].live&&(first==0||t<first))first=t;
      return first;
    endfunction
    function void retire_owner(input retire_t e);
      bit[63:0] token;
      token=oldest_live();
      if(token==0)begin `uvm_fatal("CPU08_RETIRE_OWNER","Retirement without an allocated owner") return;end
      if(ledger[token].uop.pc!=e.pc||ledger[token].uop.raw!=e.insn||!ledger[token].complete)begin
        `uvm_fatal("CPU08_RETIRE_OWNER","Retirement is not the completed oldest instruction") return;
      end
      ledger[token].live=0;
      if(e.trap||ledger[token].result.serial_flush)foreach(ledger[t])ledger[t].live=0;
    endfunction
    function void check_backend(cpu08_observation o);
      bit[63:0] token,source,expected,latest;
      ledger_t entry_data;
      issue_t request;
      int responses;
      cycles++;if(o.retire_width==2)dual_retire++;
      if(int'(o.debug.occupancy)>max_occupancy)max_occupancy=int'(o.debug.occupancy);
      begin int pending_results;pending_results=0;for(int p=0;p<FU_COUNT;p++)if(o.completed[p].valid)pending_results++;if(pending_results>1)result_conflicts++;end
      responses=0;
      // Snapshot is sampled before the edge; architectural commits are checked
      // first because each backend retires old entries before same-edge rename.
      for(int p=0;p<FU_COUNT;p++)if(o.completed[p].valid&&o.result_ready[p])begin
        responses++;token=o.completed[p].token;
        if(!ledger.exists(token))begin `uvm_fatal("CPU08_RESULT_OWNER","Result has no lifetime in this reset epoch") return;end
        if(!ledger[token].live)killed_results++;
        else begin
          if(!ledger[token].launched||ledger[token].complete)begin `uvm_fatal("CPU08_RESULT_OWNER","Unlaunched or duplicate completion") return;end
          ledger[token].complete=1;ledger[token].result=o.completed[p];completed_results++;
          if(ledger[token].uop.kind==OP_CONTROL&&!o.completed[p].fault&&o.completed[p].next_pc!=ledger[token].uop.predicted_pc)begin
            foreach(ledger[t])if(t>token)ledger[t].live=0;
            recoveries++;
          end
        end
      end
      if(responses>1)begin `uvm_fatal("CPU08_RESULT_WIDTH","More than one accepted shared-bus result") return;end
      for(int p=0;p<FU_COUNT;p++)if(o.issued[p].valid&&o.issue_ready[p])begin
        request=o.issued[p];token=request.token;
        if(!ledger.exists(token))begin `uvm_fatal("CPU08_ISSUE_OWNER","Issue without allocation") return;end
        if(!ledger[token].live||ledger[token].launched||ledger[token].uop!=request.uop)begin
          `uvm_fatal("CPU08_ISSUE_OWNER","Killed, duplicate or reassigned issue") return;
        end
        if(p==FU_SERIAL&&token!=oldest_live())begin `uvm_fatal("CPU08_SERIAL_ORDER","Irreversible service passed an older instruction") return;end
        for(int s=0;s<3;s++)if(request.uop.source_used[s])begin
          source=ledger[token].source_token[s];expected=ledger[token].initial_value[s];
          if(request.source_token[s]!=source)begin `uvm_fatal("CPU08_SOURCE_ID","Captured source version changed") return;end
          if(source!=0)begin
            if(!ledger.exists(source))begin `uvm_fatal("CPU08_SOURCE_ID","Missing producer lifetime") return;end
            if(!ledger[source].complete)begin `uvm_fatal("CPU08_SOURCE_READY","Consumer issued before producer completion") return;end
            expected=ledger[source].result.value;dependency_checks++;
          end
          if(mutation_mode==2&&!mutated&&source!=0)begin request.operand[s]^=1;mutated=1;end
          if(request.operand[s]!=expected)begin
            `uvm_fatal($sformatf("CPU%02d_SOURCE_VALUE",vif.stage),$sformatf("token=%0d source=%0d captured operand=%h expected=%h",token,source,request.operand[s],expected)) return;
          end
          issue_checks++;
        end
        ledger[token].launched=1;
      end
      if(o.allocated[1].valid&&!o.allocated[0].valid)begin `uvm_fatal("CPU08_DISPATCH_PREFIX","Accepted lane1 without lane0") return;end
      for(int lane=0;lane<2;lane++)if(o.allocated[lane].valid)begin
        token=o.allocated[lane].token;entry_data='0;entry_data.live=1;entry_data.uop=o.allocated[lane].uop;
        if(token!=last_token+1||ledger.exists(token))begin `uvm_fatal("CPU08_ALLOC_OWNER","Lifetime reused or skipped") return;end
        for(int s=0;s<3;s++)begin
          latest=0;
          if(entry_data.uop.source_used[s])begin
            foreach(ledger[t])if(ledger[t].live&&ledger[t].uop.destination_valid&&
              ledger[t].uop.destination_fp==entry_data.uop.source_fp[s]&&
              ledger[t].uop.destination==entry_data.uop.source_reg[s]&&t>latest)latest=t;
            entry_data.initial_value[s]=entry_data.uop.source_fp[s]?model.f[entry_data.uop.source_reg[s]]:model.x[entry_data.uop.source_reg[s]];
          end
          if(o.allocated[lane].source_token[s]!=latest)begin
            `uvm_fatal("CPU08_RENAME_MAP",$sformatf("stage=%0d token=%0d source=%0d got=%0d expected=%0d",vif.stage,token,s,o.allocated[lane].source_token[s],latest)) return;
          end
          entry_data.source_token[s]=latest;
        end
        if(vif.stage==8&&entry_data.uop.destination_valid)foreach(ledger[t])begin
          if(ledger[t].live&&ledger[t].uop.destination_valid&&ledger[t].uop.destination_fp==entry_data.uop.destination_fp&&
            ledger[t].uop.destination==entry_data.uop.destination)begin `uvm_fatal("CPU08_WAW_RESERVATION","Two outstanding architectural writers") return;end
        end
        if(entry_data.uop.fault)entry_data.complete=1;
        ledger[token]=entry_data;last_token=token;allocations++;
      end
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(completed_cases==0||compared_events==0||bus_checks==0||issue_checks==0||allocations==0)`uvm_error("CPU08_EMPTY","No completed checked execution")
      if(needs_uncached&&(uncached_effects<completed_cases||direct_writes<completed_cases))`uvm_error("CPU08_UNCACHED_EMPTY","Missing independently checked uncached store path")
      if(mutation_mode!=0)`uvm_error("CPU08_MUTATION_MISSED","Required checker corruption escaped detection")
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info($sformatf("CPU%02d_CHECKED",vif.stage),$sformatf("completed_cases=%0d compared_events=%0d bus_checks=%0d reset_epochs=%0d word_events=%0d fp_events=%0d allocations=%0d issue_checks=%0d dependency_checks=%0d completed_results=%0d stale_results=%0d recoveries=%0d dual_retire=%0d cycles=%0d max_occupancy=%0d result_conflicts=%0d authorized_effects=%0d uncached_effects=%0d direct_writes=%0d",completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events,allocations,issue_checks,dependency_checks,completed_results,killed_results,recoveries,dual_retire,cycles,max_occupancy,result_conflicts,authorized_effects,uncached_effects,direct_writes),UVM_LOW)
    endfunction
  endclass
  class cpu08_coverage extends uvm_subscriber#(cpu08_observation);
    `uvm_component_utils(cpu08_coverage)
    covergroup retire_cg with function sample(int category,bit compressed,bit trap,int bytes,bit sign_bit,bit fp_write,bit[4:0] flags);
      operation:coverpoint category {bins integer64={0};bins word={1};bins muldiv={2};bins memory={3};bins atomic={4};bins compressed_op={5};bins fp={6};bins csr={7};bins fence={8};bins control={9};bins trap_op={10};}
      length_kind:coverpoint compressed {bins full={0};bins half={1};}
      trap_kind:coverpoint trap {bins normal={0};bins exception={1};}
      memory_bytes:coverpoint bytes {bins no_bytes={0};bins byte_access={1};bins half_access={2};bins word_access={4};bins double_access={8};}
      result_sign:coverpoint sign_bit {bins positive={0};bins negative={1};}
      floating_write:coverpoint fp_write {bins integer_only={0};bins float_register={1};}
      floating_flags:coverpoint flags {bins exact={0};bins inexact={1};bins underflow={3};bins overflow={5};bins divide_zero={8};bins invalid={16};}
    endgroup
    covergroup scheduling_cg with function sample(int window,int dispatches,int commits,bit conflict);
      occupancy:coverpoint window {bins empty={0};bins short_window={[1:3]};bins occupied={[4:7]};bins full={8};illegal_bins overflow=default;}
      dispatch_width:coverpoint dispatches {bins idle={0};bins one={1};bins pair={2};illegal_bins too_many=default;}
      retirement_width:coverpoint commits {bins idle={0};bins one={1};bins pair={2};illegal_bins too_many=default;}
      result_contention:coverpoint conflict {bins clear={0};bins contended={1};}
    endgroup
    covergroup dependency_cg with function sample(bit fp,bit pending);
      namespace_kind:coverpoint fp {bins integer_register={0};bins floating_register={1};}
      source_state:coverpoint pending {bins committed={0};bins producer={1};}
      namespace_source:cross namespace_kind,source_state;
    endgroup
    covergroup issue_cg with function sample(int unit_id,bit blocked);
      unit_kind:coverpoint unit_id {bins alu0={0};bins alu1={1};bins multiply_divide={2};bins floating={3};bins serial_service={4};illegal_bins invalid=default;}
      request_state:coverpoint blocked {bins accepted={0};bins held={1};}
    endgroup
    function new(string name,uvm_component parent);super.new(name,parent);retire_cg=new();scheduling_cg=new();dependency_cg=new();issue_cg=new();endfunction
    function void write(cpu08_observation t);
      int category;
      retire_t e;
      if(t.kind==5)begin
        int dispatches,responses;
        dispatches=0;responses=0;
        for(int lane=0;lane<2;lane++)if(t.allocated[lane].valid)begin
          dispatches++;
          for(int j=0;j<3;j++)if(t.allocated[lane].uop.source_used[j])
            dependency_cg.sample(t.allocated[lane].uop.source_fp[j],t.allocated[lane].source_token[j]!=0);
        end
        for(int p=0;p<FU_COUNT;p++)begin
          if(t.completed[p].valid)responses++;
          if(t.issued[p].valid)issue_cg.sample(p,!t.issue_ready[p]);
        end
        scheduling_cg.sample(int'(t.debug.occupancy),dispatches,t.retire_width,responses>1);
        return;
      end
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
  class cpu08_env extends uvm_env;
    `uvm_component_utils(cpu08_env)
    uvm_sequencer#(cpu08_program_item) sequencer;
    cpu08_driver driver;cpu08_monitor monitor;cpu08_scoreboard scoreboard;cpu08_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=uvm_sequencer#(cpu08_program_item)::type_id::create("sequencer",this);
      driver=cpu08_driver::type_id::create("driver",this);monitor=cpu08_monitor::type_id::create("monitor",this);
      scoreboard=cpu08_scoreboard::type_id::create("scoreboard",this);coverage=cpu08_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      driver.start_ap.connect(scoreboard.program_in);monitor.observed_ap.connect(scoreboard.observation_in);
      monitor.observed_ap.connect(coverage.analysis_export);
    endfunction
  endclass
  class cpu08_base_test extends uvm_test;
    `uvm_component_utils(cpu08_base_test)
    cpu08_env env;
    int scenario,count,mutation_mode;
    bit reset_work;
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);uvm_config_db#(int)::set(this,"env.scoreboard","mutation_mode",mutation_mode);
      env=cpu08_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu08_sequence seq;
      phase.raise_objection(this);seq=cpu08_sequence::type_id::create("sequence");
      seq.scenario=scenario;seq.count=count;seq.reset_work=reset_work;seq.start(env.sequencer);
      if(env.scoreboard.completed_cases!=count)`uvm_fatal("CPU08_COMPLETION","Missing checked program")
      phase.drop_objection(this);
    endtask
  endclass
  `define CPU08_TEST(NAME,SCENARIO,COUNT) \
    class NAME extends cpu08_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;count=COUNT;endfunction \
    endclass
  `CPU08_TEST(cpu08_smoke_test,0,2)
  `CPU08_TEST(cpu08_integer_test,1,4)
  `CPU08_TEST(cpu08_atomic_test,2,4)
  `CPU08_TEST(cpu08_compressed_test,3,4)
  `CPU08_TEST(cpu08_fp_test,4,5)
  `CPU08_TEST(cpu08_csr_test,5,4)
  `CPU08_TEST(cpu08_memory_test,6,4)
  `CPU08_TEST(cpu08_fault_test,7,6)
  `undef CPU08_TEST
  class cpu08_reset_test extends cpu08_base_test;
    `uvm_component_utils(cpu08_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=3;reset_work=1;endfunction
  endclass
  `define CPU08_SCHEDULE_TEST(NAME,SCENARIO) \
    class NAME extends cpu08_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;count=2;endfunction \
    endclass
  `CPU08_SCHEDULE_TEST(cpu08_versions_test,8)
  `CPU08_SCHEDULE_TEST(cpu08_recovery_test,9)
  `CPU08_SCHEDULE_TEST(cpu08_pressure_test,10)
  `CPU08_SCHEDULE_TEST(cpu08_fp_versions_test,11)
  `CPU08_SCHEDULE_TEST(cpu08_serial_test,12)
  `CPU08_SCHEDULE_TEST(cpu08_precise_test,13)
  `CPU08_SCHEDULE_TEST(cpu08_straddle_test,14)
  `undef CPU08_SCHEDULE_TEST
  class cpu08_arch_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu08_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=1;endfunction
  endclass
  class cpu08_source_mutation_test extends cpu08_base_test;
    `uvm_component_utils(cpu08_source_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=2;endfunction
  endclass
endpackage
