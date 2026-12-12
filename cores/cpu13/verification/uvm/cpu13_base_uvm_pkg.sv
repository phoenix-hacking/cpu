`timescale 1ns/1ps
package cpu13_base_uvm_pkg;
  import uvm_pkg::*;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu11_program_pkg::*;
  `include "uvm_macros.svh"
  `uvm_analysis_imp_decl(_program)
  `uvm_analysis_imp_decl(_observe)

  class cpu13_base_program_item extends uvm_sequence_item;
    `uvm_object_utils(cpu13_base_program_item)
    rand int unsigned profile,variant,max_wait,ready_gap;
    bit reset_midflight,restart;
    int policy=2;
    speculation_image image_data;
    constraint bounded {profile inside {[0:29]};variant inside {[0:65535]};max_wait inside {0,3,7,31};ready_gap inside {[0:3]};}
    function new(string name="cpu13_base_program_item");super.new(name);endfunction
  endclass
  class cpu13_base_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu13_base_observation)
    int kind;
    bit[63:0] time_value;
    mem_req_t request;
    mem_rsp_t response;
    retire_t retirement;
    allocation_t allocated[4];issue_t issued[FU_COUNT];result_t completed[FU_COUNT];
    bit[FU_COUNT-1:0] issue_ready,result_ready;
    cpu13_fusion_pkg::fusion_request_t fusion_issue;
    bit fusion_issue_ready;
    result_t fusion_results[2];bit[1:0] fusion_result_ready;
    cpu13_decode_pkg::opcache_event_t opcache_events[cpu13_decode_pkg::OPCACHE_EVENTS];
    backend_debug_t debug;
    int retire_width;
    bit[63:0] retire_token;
    live_t live[32];
    result_t memory_result;
    bit memory_ready,memory_issue,recover_valid,recover_inclusive;
    bit[63:0] memory_token,recover_token,recover_pc;
    memory_event_t memory_event,memory_completion,memory_replay,memory_translation;
    memory_debug_t memory_debug;
    bit cache_offer_valid,cache_offer_ready;data_req_t cache_offer;
    bit lower_offer_valid,lower_offer_ready,lower_response_valid,lower_response_ready;
    data_req_t lower_offer;data_rsp_t lower_response;
    cpu11_verif_pkg::front_sample_t front[32];
    function new(string name="cpu13_base_observation");super.new(name);endfunction
  endclass
  class cpu13_base_sequence extends uvm_sequence#(cpu13_base_program_item);
    `uvm_object_utils(cpu13_base_sequence)
    int scenario,count,policy=2;
    bit reset_work;
    function new(string name="cpu13_base_sequence");super.new(name);scenario=0;count=2;endfunction
    task body();
      for(int n=0;n<count;n++)begin
        cpu13_base_program_item item_data=cpu13_base_program_item::type_id::create($sformatf("program_%0d",n));
        start_item(item_data);
        if(!item_data.randomize() with {profile==local::scenario;})`uvm_fatal("CPU11_RANDOMIZE","Constrained transaction failed")
        if(scenario==4||scenario==7||scenario==29)item_data.variant=32'(n);
        item_data.policy=policy;item_data.reset_midflight=reset_work;
        if(reset_work)item_data.max_wait=31;
        finish_item(item_data);
      end
    endtask
  endclass
  class cpu13_base_driver extends uvm_driver#(cpu13_base_program_item);
    `uvm_component_utils(cpu13_base_driver)
    virtual cpu13_base_uvm_if vif;
    uvm_analysis_port#(cpu13_base_program_item) start_ap;
    rv64_memory physical;
    cpu13_base_program_item current;
    mem_req_t pending;
    mem_rsp_t response;
    bit memory_busy;
    int delay_count,fusion_smoke_programs;
    function new(string name,uvm_component parent);super.new(name,parent);start_ap=new("start_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu13_base_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU11_CONFIG","Missing virtual interface")
    endfunction
    task cold_start(cpu13_base_program_item item_data);
      @(negedge vif.clk);vif.rst_n=0;vif.active=0;vif.done=0;vif.commit_ready=0;vif.prediction_enable=1;
      item_data.image_data=new(int'(item_data.profile),item_data.variant);
      if (item_data.profile == 5) item_data.image_data.pending_alias_suite();
      if(item_data.profile==0)begin
        int skip_program;
        fusion_smoke_programs++;skip_program=0;
        // This explicit checker-negative control must fail the independent
        // per-program nonvacuity gate whenever fusion is enabled.
        void'($value$plusargs("CPU13_FUSION_SKIP_PROGRAM=%d",skip_program));
        // Inherited literal() loads from a pool, so it cannot exercise LUI /
        // ADDI fusion. Keep each appended pair within one authorized eight-byte
        // fetch word so short dispatch groups can allocate its members together.
        // The same alignment padding remains in the deliberate omission tests.
        item_data.image_data.cursor=item_data.image_data.finish_pc;
        item_data.image_data.instructions--;
        if(item_data.image_data.cursor[2])item_data.image_data.emit(32'h00000013);
        if(skip_program!=fusion_smoke_programs)begin
          item_data.image_data.emit(32'h812342b7); // LUI x5, negative upper value
          item_data.image_data.emit(ri(-17,5,0,5));
          item_data.image_data.emit(32'h00001337); // LUI x6, positive upper value
          item_data.image_data.emit(ri(-1,6,0,6));
        end
        item_data.image_data.finish_pc=item_data.image_data.cursor;
        item_data.image_data.emit(32'h00100073);
      end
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
      current=item_data;vif.policy=memory_policy_t'(item_data.policy);start_ap.write(item_data);
      repeat(5)@(negedge vif.clk);
      vif.rst_n=1;vif.active=1;vif.commit_ready=1;
    endtask
    task drive_programs();
      forever begin
        cpu13_base_program_item item_data;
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
        if(!vif.done)`uvm_fatal("CPU11_TIMEOUT","Program did not reach independently checked terminal event")
        if(item_data.reset_midflight&&!reset_done)`uvm_fatal("CPU11_RESET","Reset did not overlap occupied scheduling window and unfinished execution")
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
            if(memory_busy)`uvm_fatal("CPU11_AGENT_OWNER","Duplicate physical request")
            pending=vif.mreq;memory_busy=1;delay_count=int'($urandom_range(current.max_wait,0));
            response='0;response.id=pending.id;response.error=physical.fault(pending.addr,8);
            if(pending.kind==MEM_READ)response.rdata=physical.read(pending.addr&~64'd7,8);
            else if(pending.kind!=MEM_WRITE)`uvm_fatal("CPU11_ATOMIC_ESCAPE","Atomic escaped the L2 serialization point")
          end
          if(vif.mrvalid&&vif.mrready)begin
            if(!memory_busy)`uvm_fatal("CPU11_AGENT_OWNER","Response without an outstanding request")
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
  class cpu13_base_monitor extends uvm_component;
    `uvm_component_utils(cpu13_base_monitor)
    virtual cpu13_base_uvm_if vif;
    uvm_analysis_port#(cpu13_base_observation) observed_ap;
    function new(string name,uvm_component parent);super.new(name,parent);observed_ap=new("observed_ap",this);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu13_base_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU11_CONFIG","Missing monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if(vif.rst_n&&vif.active)begin
          cpu13_base_observation o,snapshot;
          snapshot=new();snapshot.kind=5;snapshot.debug=vif.debug;
          for(int k=0;k<4;k++)snapshot.allocated[k]=vif.allocated[k];
          for(int k=0;k<32;k++)snapshot.live[k]=vif.live[k];
          for(int k=0;k<FU_COUNT;k++)begin snapshot.issued[k]=vif.issued[k];snapshot.completed[k]=vif.completed[k];end
          for(int k=0;k<32;k++)snapshot.front[k]=vif.front[k];
          snapshot.fusion_issue=vif.fusion_issue;snapshot.fusion_issue_ready=vif.fusion_issue_ready;
          for(int k=0;k<2;k++)snapshot.fusion_results[k]=vif.fusion_results[k];
          snapshot.fusion_result_ready=vif.fusion_result_ready;
          for(int k=0;k<cpu13_decode_pkg::OPCACHE_EVENTS;k++)snapshot.opcache_events[k]=vif.opcache_events[k];
          snapshot.issue_ready=vif.issue_ready;snapshot.result_ready=vif.result_ready;
          snapshot.memory_result=vif.memory_result;snapshot.memory_ready=vif.memory_ready;
          snapshot.memory_issue=vif.memory_issue;snapshot.memory_token=vif.memory_token;
          snapshot.memory_event=vif.memory_event;snapshot.memory_completion=vif.memory_completion;
          snapshot.memory_replay=vif.memory_replay;snapshot.memory_translation=vif.memory_translation;
          snapshot.memory_debug=vif.memory_debug;
          snapshot.recover_valid=vif.recover_valid;snapshot.recover_inclusive=vif.recover_inclusive;
          snapshot.recover_token=vif.recover_token;snapshot.recover_pc=vif.recover_pc;
          o=new();o.kind=0;o.time_value=vif.time_value;observed_ap.write(o);
          if(vif.cvalid&&vif.cready)begin o=new();o.kind=1;o.request=vif.creq;observed_ap.write(o);end
          if(vif.crvalid&&vif.crready)begin o=new();o.kind=2;o.response=vif.crsp;observed_ap.write(o);end
          if(vif.mvalid&&vif.mready)begin o=new();o.kind=4;o.request=vif.mreq;observed_ap.write(o);end
          // Sample the actual accepted cache and lower transport handshakes on
          // the active clock edge, independently of the post-edge offer sample.
          o=new();o.kind=8;o.cache_offer_valid=vif.cache_offer_valid;o.cache_offer_ready=vif.cache_offer_ready;o.cache_offer=vif.cache_offer;
          o.lower_offer_valid=vif.lower_offer_valid;o.lower_offer_ready=vif.lower_offer_ready;o.lower_offer=vif.lower_offer;
          o.lower_response_valid=vif.lower_response_valid;o.lower_response_ready=vif.lower_response_ready;o.lower_response=vif.lower_response;
          observed_ap.write(o);
          // Check old live ownership, accepted execution and LSQ events first.
          // Retirement is registered by service; rename observes that commit.
          observed_ap.write(snapshot);
          #1;snapshot.retire_width=0;
          // A newly registered request was selected while the pre-edge
          // architectural owners were still live. Capture that provenance
          // before retiring a store on the same edge.
          o=new();o.kind=7;o.cache_offer_valid=vif.cache_offer_valid;o.cache_offer=vif.cache_offer;
          observed_ap.write(o);
          for(int lane=0;lane<vif.width;lane++)if(vif.retired[lane].valid)begin
            o=new();o.kind=3;o.retirement=vif.retired[lane];o.retire_token=vif.retire_token[lane];
            observed_ap.write(o);snapshot.retire_width++;
          end
          snapshot.kind=6;observed_ap.write(snapshot);
        end
      end
    endtask
  endclass
  class cpu13_base_scoreboard extends uvm_component;
    `uvm_component_utils(cpu13_base_scoreboard)
    uvm_analysis_imp_program#(cpu13_base_program_item,cpu13_base_scoreboard) program_in;
    uvm_analysis_imp_observe#(cpu13_base_observation,cpu13_base_scoreboard) observation_in;
    virtual cpu13_base_uvm_if vif;
    rv64_model model;
    rv64_memory visible;
    retire_t expected_effect;
    fp_vectors golden;
    speculation_image image_data;
    mem_req_t held_core;
    bit core_busy,expected_sc,mutated;
    bit[63:0] expected_word,atomic_word;
    bit atomic_pending,atomic_sc;
    int mutation_mode,completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events;
    int allocations,issue_checks,operand_checks,cache_offers,cache_accepts,lower_accepts,lower_returns,held_replays,dependency_checks,completed_results,killed_results,recoveries,dual_retire,quad_retire,cycles;
    int max_occupancy,result_conflicts,authorized_effects,uncached_effects,direct_writes;
    int memory_launches,memory_completions,byte_checks,translations,replays,forwarded,partial_forwards,unknown_bypasses;
    int live_checks,store_checks,replayed_instructions,ftq_allocations,ftq_releases,ftq_dispatches,ftq_retires,stale_front_events;
    int fusion_pairs_epoch,fusion_members_epoch[2];
    bit check_fusion_smoke;
    bit needs_uncached;
    bit cache_accepted[bit[63:0]];
    data_req_t lower_owned[bit[63:0]];
    bit serial_effect_seen[bit[63:0]];
    typedef struct packed {
      bit live,launched,complete,retired,pa_known,address_ready,data_ready,load_started,offered,needs_replay;
      uop_t uop;
      bit[2:0][63:0] source_token,initial_value;
      result_t result;
      bit fused;bit[63:0] fused_expected;
      bit[63:0] va,pa,store_data;
      bit[7:0] mask;
      bit[7:0][63:0] providers;
      data_req_t offer_payload;
    } ledger_t;
    ledger_t ledger[bit[63:0]];
    bit[63:0] last_token;
    typedef struct packed {bit active,killed;bit[63:0] epoch,pc;int outstanding,queued;} ftq_t;
    ftq_t ftq[bit[63:0]];
    bit[63:0] token_ftq[bit[63:0]];
    bit token_front_live[bit[63:0]],token_front_committed[bit[63:0]];
    function new(string name,uvm_component parent);
      super.new(name,parent);program_in=new("program_in",this);observation_in=new("observation_in",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);golden=new();
      if(!uvm_config_db#(virtual cpu13_base_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU11_CONFIG","Missing scoreboard interface")
      void'(uvm_config_db#(int)::get(this,"","mutation_mode",mutation_mode));
    endfunction
    function void write_program(cpu13_base_program_item p);
      image_data=p.image_data;model=new(image_data.memory,golden);model.reset(64'h80000000,0);
      visible=new();foreach(image_data.memory.bytes[a])visible.bytes[a]=image_data.memory.bytes[a];
      expected_effect='0;core_busy=0;atomic_pending=0;ledger.delete();serial_effect_seen.delete();last_token=0;
      cache_accepted.delete();lower_owned.delete();
      ftq.delete();token_ftq.delete();token_front_live.delete();token_front_committed.delete();
      check_fusion_smoke=p.profile==0&&mutation_mode==0;
      fusion_pairs_epoch=0;for(int member=0;member<2;member++)fusion_members_epoch[member]=0;
      if(p.profile==12||p.profile==20)needs_uncached=1;
      if(p.restart)reset_epochs++;
    endfunction
    function bit[31:0] instruction(input bit[63:0] token);
      bit legal;
      if(ledger[token].uop.length==2)return expand64(ledger[token].uop.raw[15:0],legal);
      return ledger[token].uop.raw;
    endfunction
    function bit memory_operation(input bit[63:0] token);
      bit[31:0] insn;insn=instruction(token);
      return insn[6:0]==7'h03||insn[6:0]==7'h23||insn[6:0]==7'h07||insn[6:0]==7'h27;
    endfunction
    function bit store_operation(input bit[63:0] token);
      bit[31:0] insn;insn=instruction(token);return insn[6:0]==7'h23||insn[6:0]==7'h27;
    endfunction
    function bit[63:0] source_value(input bit[63:0] token,input int s,output bit ready);
      bit[63:0] producer;
      producer=ledger[token].source_token[s];ready=1;
      if(producer==0)return ledger[token].initial_value[s];
      if(!ledger.exists(producer))begin ready=0;return 0;end
      ready=ledger[producer].complete;
      return ledger[producer].result.value;
    endfunction
    function bit[63:0] oldest_live();
      bit[63:0] first;first=0;
      foreach(ledger[t])if(ledger[t].live&&(first==0||t<first))first=t;
      return first;
    endfunction
    function void write_observe(cpu13_base_observation o);
      retire_t got;string error_text,fatal_id;
      if(model==null)begin `uvm_fatal("CPU11_NO_MODEL","Observation before program configuration") return;end
      case(o.kind)
        0:model.tick(o.time_value);
        1:begin
          if(core_busy)begin `uvm_fatal("CPU11_BUS_OWNER","Two accepted core transactions") return;end
          core_busy=1;held_core=o.request;expected_word=visible.read(held_core.addr&~64'd7,8);
          expected_effect='0;if(held_core.kind!=MEM_READ)authorize_effect(held_core);
          expected_sc=model.reservation_valid&&model.reservation_byte_address==held_core.addr&&model.reservation_bytes==(1<<int'(held_core.size));
        end
        2:begin
          if(!core_busy||o.response.id!=held_core.id)begin `uvm_fatal("CPU11_BUS_OWNER","Response identity mismatch") return;end
          if(o.response.error)begin `uvm_fatal("CPU11_BUS_ERROR","Unexpected memory error") return;end
          if((held_core.kind==MEM_READ||held_core.kind==MEM_LR||held_core.kind==MEM_AMO)&&o.response.rdata!=expected_word)begin
            `uvm_fatal("CPU11_BUS_VALUE",$sformatf("Independent memory differs addr=%h got=%h expected=%h",held_core.addr,o.response.rdata,expected_word)) return;
          end
          if(held_core.kind==MEM_SC&&o.response.sc_success!=expected_sc)begin `uvm_fatal("CPU11_RESERVATION","False SC outcome") return;end
          if(held_core.kind inside {MEM_LR,MEM_SC,MEM_AMO})begin
            atomic_pending=1;atomic_word=expected_word;atomic_sc=expected_sc;
          end
          if(expected_effect.mem_write)visible.masked_write(expected_effect.mem_addr,expected_effect.mem_wdata,expected_effect.mem_mask);
          core_busy=0;bus_checks++;
        end
        3:begin
          got=o.retirement;fatal_id=$sformatf("CPU%02d_DIFF",vif.stage);
          retire_owner(got,o.retire_token);
          if(got.insn[6:0]==7'h1b||got.insn[6:0]==7'h3b)word_events++;
          if(got.fp_write)fp_events++;
          if(mutation_mode==1&&!mutated&&got.rd_write)begin got.rd_data^=1;mutated=1;fatal_id=$sformatf("CPU%02d_ARCH_VALUE",vif.stage);end
          // Speculative loads and PTW reads never overwrite an atomic oracle.
          model.bus_result_valid=atomic_pending&&(instruction(o.retire_token)&32'h7f)==32'h2f;
          if(model.bus_result_valid)begin model.bus_result=atomic_word;model.bus_sc_success=atomic_sc;atomic_pending=0;end
          error_text=model.check(got);
          if(error_text!="")begin `uvm_fatal(fatal_id,error_text) return;end
          compared_events++;
          if(got.trap)begin
            if(got.pc!=image_data.finish_pc||got.cause!=image_data.finish_cause)begin `uvm_fatal("CPU11_EARLY_TRAP","Unexpected terminal event") return;end
            if(check_fusion_smoke)begin
              if(vif.fusion_enable&&(fusion_pairs_epoch==0||fusion_members_epoch[0]==0||fusion_members_epoch[1]==0))begin
                `uvm_fatal("CPU13_FUSION_EMPTY",$sformatf("Smoke program=%0d lacks checked fusion activity: pairs=%0d first=%0d second=%0d allocated=%0d issued=%0d completed=%0d",completed_cases+1,fusion_pairs_epoch,fusion_members_epoch[0],fusion_members_epoch[1],vif.fusion_debug.allocated_pairs,vif.fusion_debug.issued_pairs,vif.fusion_debug.completed_members)) return;
              end
              if(!vif.fusion_enable&&(fusion_pairs_epoch!=0||fusion_members_epoch[0]!=0||fusion_members_epoch[1]!=0))begin
                `uvm_fatal("CPU13_FUSION_DISABLED","Disabled fusion produced an accepted pair or member completion") return;
              end
              `uvm_info("CPU13_FUSION_EXERCISED",$sformatf("program=%0d fusion=%0d pairs=%0d first=%0d second=%0d",completed_cases+1,vif.fusion_enable,fusion_pairs_epoch,fusion_members_epoch[0],fusion_members_epoch[1]),UVM_LOW)
            end
            completed_cases++;vif.done=1;
          end
        end
        4:if(o.request.kind==MEM_WRITE)begin
          bit direct_store;
          direct_store=core_busy&&held_core.kind==MEM_WRITE&&expected_effect.mem_write&&o.request.addr==expected_effect.mem_addr&&o.request.wstrb==expected_effect.mem_mask;
          if(direct_store)direct_writes++;
          for(int k=0;k<8;k++)if(o.request.wstrb[k])begin
            bit[7:0] expected_byte;
            expected_byte=direct_store?expected_effect.mem_wdata[k*8+:8]:visible.get8((o.request.addr&~64'd7)+64'(k));
            if(o.request.wdata[k*8+:8]!=expected_byte)begin `uvm_fatal("CPU11_WRITEBACK","Physical write is not an independently authorized byte") return;end
          end
        end
        5:check_execution(o);
        6:begin check_recovery(o);check_allocation(o);check_frontend(o);end
        7:check_cache_offer(o);
        8:check_transport(o);
        default:begin `uvm_fatal("CPU11_MONITOR","Unknown observation kind") return;end
      endcase
    endfunction
    function void authorize_effect(input mem_req_t request);
      rv64_model preview;bit[31:0] insn;bit legal;
      bit[63:0] expected_operand,owner;bit[7:0] expected_mask;mem_kind_t expected_kind;
      owner=oldest_live();
      if(owner==0)begin `uvm_fatal("CPU11_SERVICE_OWNER","No live side-effect owner") return;end
      if(!ledger[owner].launched||ledger[owner].uop.pc!=model.pc)begin
        `uvm_fatal("CPU11_SERVICE_OWNER","Side-effect service is not the launched oldest instruction") return;
      end
      if(serial_effect_seen.exists(owner))begin `uvm_fatal("CPU11_SERVICE_DUPLICATE","An unretired instruction was serviced twice") return;end
      serial_effect_seen[owner]=1;
      preview=new model;preview.memory=new();preview.bus_result_valid=0;
      foreach(visible.bytes[a])preview.memory.bytes[a]=visible.bytes[a];
      expected_effect=preview.step('0);
      if(expected_effect.trap||!expected_effect.mem_valid||expected_effect.mem_addr!=request.addr)begin
        `uvm_fatal("CPU11_SERVICE_EFFECT","Side effect is not the next independent architectural instruction") return;
      end
      insn=expected_effect.insn;if(expected_effect.length==2)insn=expand64(insn[15:0],legal);
      expected_kind=MEM_WRITE;expected_operand=expected_effect.mem_wdata;expected_mask=expected_effect.mem_mask;
      if(insn[6:0]==7'h2f)begin
        expected_kind=insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO);
        expected_operand=model.x[insn[24:20]]<<(int'(request.addr[2:0])*8);
        expected_mask=8'(((1<<(1<<int'(insn[13:12])))-1)<<int'(request.addr[2:0]));
        if(request.amo!=insn[31:27]||request.size!={1'b0,insn[13:12]})begin `uvm_fatal("CPU11_SERVICE_EFFECT","Atomic kind or width differs") return;end
      end
      if(expected_kind==MEM_LR)expected_mask=0;
      if(request.size!={1'b0,insn[13:12]}||request.kind!=expected_kind||request.wstrb!=expected_mask||
         (request.kind!=MEM_LR&&((request.wdata^expected_operand)&model.mask64(expected_mask))!=0))begin
        `uvm_fatal("CPU11_SERVICE_EFFECT","Command, mask or data differs from independent instruction") return;
      end
      authorized_effects++;if(request.addr[63:31]!=33'd1)uncached_effects++;
    endfunction
    function void retire_owner(input retire_t e,input bit[63:0] observed_token);
      bit[63:0] token;token=oldest_live();
      if(token==0||token!=observed_token)begin `uvm_fatal("CPU11_RETIRE_OWNER","Retirement token is not the oldest allocated owner") return;end
      if(ledger[token].uop.pc!=e.pc||ledger[token].uop.raw!=e.insn||!ledger[token].complete)begin
        `uvm_fatal("CPU11_RETIRE_OWNER","Retirement is not the completed oldest instruction") return;
      end
      if(ledger[token].needs_replay)begin `uvm_fatal($sformatf("CPU%02d_REPLAY_CUTOFF",vif.stage),"A load requiring replay reached architectural retirement") return;end
      ledger[token].live=0;ledger[token].retired=1;
      if(e.trap||ledger[token].result.serial_flush)foreach(ledger[t])ledger[t].live=0;
    endfunction
    // Independent fusion ownership: decode original bytes with the ISA model,
    // and explicitly authorize only the second member's internal dependency.
    function void check_fusion(input cpu13_fusion_pkg::fusion_request_t request);
      bit[63:0] a,b,upper;bit[31:0] i,j;
      a=request.first_token;b=request.second_token;
      if(!ledger.exists(a)||!ledger.exists(b)||!ledger[a].live||!ledger[b].live||
         ledger[a].launched||ledger[b].launched||b!=a+1||
         ledger[a].uop!=request.first_uop||ledger[b].uop!=request.second_uop)begin
        `uvm_fatal("CPU13_FUSION_OWNER","Pair lacks two exact, live, unlaunched owners") return;
      end
      i=instruction(a);j=instruction(b);
      if(i[6:0]!=7'h37||j[6:0]!=7'h13||j[14:12]!=0||i[11:7]==0||
         j[11:7]!=i[11:7]||j[19:15]!=i[11:7]||ledger[b].source_token[0]!=a||
         ledger[b].uop.pc!=ledger[a].uop.pc+64'(ledger[a].uop.length)||
         ledger[a].uop.fault||ledger[b].uop.fault||ledger[a].uop.privilege!=ledger[b].uop.privilege)begin
        `uvm_fatal("CPU13_FUSION_ELIGIBILITY","Raw instruction semantics do not authorize this internal forwarding edge") return;
      end
      upper={{32{i[31]}},i[31:12],12'b0};
      ledger[a].fused=1;ledger[b].fused=1;
      ledger[a].fused_expected=upper;ledger[b].fused_expected=upper+{{52{j[31]}},j[31:20]};
      ledger[a].launched=1;ledger[b].launched=1;issue_checks+=2;dependency_checks++;operand_checks++;
      fusion_pairs_epoch++;
    endfunction
    function void accept_result(input result_t result_data);
      bit[63:0] token;token=result_data.token;
      if(!ledger.exists(token))begin `uvm_fatal("CPU11_RESULT_OWNER","Result has no lifetime in this reset epoch") return;end
      if(!ledger[token].live)killed_results++;
      else begin
        if(!ledger[token].launched||ledger[token].complete)begin `uvm_fatal("CPU11_RESULT_OWNER","Unlaunched or duplicate completion") return;end
        if(ledger[token].fused&&(result_data.value!=ledger[token].fused_expected||result_data.fault||
           result_data.next_pc!=ledger[token].uop.pc+64'(ledger[token].uop.length)))begin
          `uvm_fatal("CPU13_FUSION_RESULT","Original-boundary result differs from independent immediate evaluation") return;
        end
        ledger[token].complete=1;ledger[token].result=result_data;completed_results++;
      end
    endfunction
    function void check_live(cpu13_base_observation o);
      bit[63:0] token,expected,value;bit ready;bit[31:0] insn;bit[63:0] immediate;
      for(int i=0;i<vif.entries;i++)if(o.live[i].valid)begin
        token=o.live[i].token;
        if(!ledger.exists(token)||!ledger[token].live||ledger[token].uop!=o.live[i].uop)begin `uvm_fatal("CPU11_LIVE_OWNER","Live physical slot lost its exact dynamic owner") return;end
        for(int s=0;s<3;s++)if(o.live[i].uop.source_used[s])begin
          expected=source_value(token,s,ready);
          if(o.live[i].source_token[s]!=ledger[token].source_token[s])begin `uvm_fatal("CPU11_LIVE_VERSION","Live source version changed") return;end
          if(o.live[i].source_ready[s]&&(!ready||o.live[i].operand[s]!=expected))begin
            `uvm_fatal("CPU11_LIVE_VALUE","Ready live operand differs from independent version history") return;
          end
          live_checks++;
        end
        if(memory_operation(token))begin
          insn=instruction(token);
          value=source_value(token,0,ready);
          if(ready)begin
            immediate=store_operation(token)?{{52{insn[31]}},insn[31:25],insn[11:7]}:{{52{insn[31]}},insn[31:20]};
            ledger[token].va=value+immediate;ledger[token].address_ready=1;
            ledger[token].mask=8'(((1<<(1<<int'(insn[13:12])))-1)<<int'(ledger[token].va[2:0]));
          end
          if(store_operation(token))begin
            value=source_value(token,1,ready);
            if(ready)begin ledger[token].store_data=value;ledger[token].data_ready=1;end
          end
        end
      end
    endfunction
    function automatic bit[7:0][63:0] select_providers(input bit[63:0] token);
      bit[7:0][63:0] selected;bit[63:0] byte_address;bit[31:0] i;
      selected='0;
      for(int b=0;b<8;b++)begin
        byte_address=(ledger[token].pa&~64'd7)+64'(b);
        foreach(ledger[st])if(ledger[st].live&&st<token&&memory_operation(st)&&store_operation(st)&&ledger[st].pa_known)begin
          i=instruction(st);
          if(byte_address>=ledger[st].pa&&byte_address<ledger[st].pa+(64'd1<<i[13:12])&&st>selected[b])selected[b]=st;
        end
      end
      return selected;
    endfunction
    function void check_transport(cpu13_base_observation o);
      bit[63:0] token;
      if(o.cache_offer_valid&&o.cache_offer_ready)begin
        token=o.cache_offer.token;
        if(!ledger.exists(token)||!ledger[token].offered||cache_accepted.exists(token))begin
          `uvm_fatal("CPU11_CACHE_ACCEPT_OWNER","Accepted cache request lacks a unique observed dynamic offer") return;
        end
        if(ledger[token].offer_payload!=o.cache_offer)begin
          `uvm_fatal("CPU11_CACHE_ACCEPT_FIELDS","Accepted payload differs from its observed held offer") return;
        end
        cache_accepted[token]=1;cache_accepts++;
      end
      if(o.lower_response_valid&&o.lower_response_ready)begin
        token=o.lower_response.token;
        if(!lower_owned.exists(token))begin
          `uvm_fatal("CPU11_LOWER_RESPONSE_OWNER","Response has no accepted physical owner") return;
        end
        lower_owned.delete(token);lower_returns++;
      end
      if(o.lower_offer_valid&&o.lower_offer_ready)begin
        token=o.lower_offer.token;
        if(lower_owned.exists(token))begin
          `uvm_fatal("CPU11_LOWER_ACCEPT_OWNER","Physical token accepted twice before response") return;
        end
        lower_owned[token]=o.lower_offer;lower_accepts++;
      end
    endfunction
    function void check_cache_offer(cpu13_base_observation o);
      bit[63:0] token;bit[31:0] i;
      if(!o.cache_offer_valid)return;token=o.cache_offer.token;
      if(!ledger.exists(token))begin `uvm_fatal("CPU11_OFFER_OWNER","Cache request has no dynamic owner") return;end
      if(ledger[token].offered)begin
        if(ledger[token].offer_payload!=o.cache_offer)begin `uvm_fatal("CPU11_OFFER_HOLD","Held or draining request changed its original payload") return;end
        return;
      end
      if(!ledger[token].live||!memory_operation(token)||!ledger[token].pa_known||ledger[token].load_started)begin
        `uvm_fatal("CPU11_OFFER_OWNER","New cache request is not a translated live memory instruction") return;
      end
      i=instruction(token);
      if(o.cache_offer.request.addr!=ledger[token].pa||o.cache_offer.request.size!={1'b0,i[13:12]}||
        o.cache_offer.request.kind!=(store_operation(token)?MEM_WRITE:MEM_READ))begin
        `uvm_fatal("CPU11_OFFER_IDENTITY","Cache request differs from independent address, direction or width") return;
      end
      ledger[token].offered=1;ledger[token].offer_payload=o.cache_offer;
      if(!store_operation(token))ledger[token].providers=select_providers(token);
      cache_offers++;
    endfunction
    function void check_memory(cpu13_base_observation o);
      memory_event_t e;bit[63:0] token,pa,cause,source,youngest;bit faulted;rv64_model translator;bit[7:0][63:0] expected_providers;
      e=o.memory_translation;
      if(e.valid)begin
        token=e.token;
        if(!ledger.exists(token)||!ledger[token].live||!ledger[token].address_ready)begin `uvm_fatal("CPU11_TRANSLATION_OWNER","Translation has no ready live address owner") return;end
        translator=new model;translator.memory=visible;
        pa=translator.translate(ledger[token].va,1<<int'((instruction(token)>>12)&3),store_operation(token),0,faulted,cause);
        if(e.fault!=faulted||(faulted&&(e.cause!=cause||e.tval!=ledger[token].va)))begin
          `uvm_fatal("CPU11_TRANSLATION_PERMISSION","Translation permission/fault differs from independent page walk") return;
        end
        if(!faulted)begin
          if(pa!=e.pa)begin `uvm_fatal("CPU11_TRANSLATION_VALUE","Physical address differs from independent page walk") return;end
          ledger[token].pa=pa;ledger[token].pa_known=1;
          if(store_operation(token))foreach(ledger[l])if(ledger[l].live&&l>token&&!store_operation(l)&&
            (ledger[l].load_started||ledger[l].offered)&&ledger[l].pa[63:3]==pa[63:3])begin
            for(int b=0;b<8;b++)if(ledger[token].mask[b]&&token>ledger[l].providers[b])ledger[l].needs_replay=1;
          end
        end
        translations++;
      end
      e=o.memory_event;
      if(e.valid)begin
        token=e.token;
        if(!ledger.exists(token)||!ledger[token].pa_known||ledger[token].pa!=e.pa||ledger[token].mask!=e.mask)begin
          `uvm_fatal("CPU11_MEMORY_OWNER","Memory launch address/mask has no translated lifetime owner") return;
        end
        if(store_operation(token)!=e.store)begin `uvm_fatal("CPU11_MEMORY_KIND","Memory event changed load/store kind") return;end
        if(e.store)begin
          if(!ledger[token].live||token!=oldest_live()||!e.head||!ledger[token].data_ready||
            ((e.value^(ledger[token].store_data<<(int'(e.pa[2:0])*8)))&model.mask64(e.mask))!=0)begin
            `uvm_fatal("CPU11_STORE_AUTH","Store is not the head's independently computed byte effect") return;
          end
          store_checks++;
        end else begin
          if(ledger[token].load_started)begin `uvm_fatal("CPU11_LOAD_DUPLICATE","Load owner was launched twice") return;end
          ledger[token].load_started=1;
          if(mutation_mode==3&&!mutated&&e.forwarded)begin
            for(int b=0;b<8;b++)if(e.forward_mask[b]&&!mutated)begin e.byte_source[b]=token;mutated=1;end
          end
          expected_providers=ledger[token].offered?ledger[token].providers:select_providers(token);
          if(e.byte_source!=expected_providers)begin
            `uvm_fatal($sformatf("CPU%02d_BYTE_AGE",vif.stage),"Forwarding differs from independent youngest older byte providers at offer/execute") return;
          end
          for(int b=0;b<8;b++)begin
            source=e.byte_source[b];
            if(e.forward_mask[b]!=(source!=0))begin `uvm_fatal("CPU11_BYTE_READY","Known youngest provider was silently omitted") return;end
            if(e.forward_mask[b])begin
              if(source==0||source>=token||!ledger.exists(source)||!store_operation(source)||
                !ledger[source].pa_known||!ledger[source].data_ready||ledger[source].pa[63:3]!=e.pa[63:3]||!ledger[source].mask[b])begin
                `uvm_fatal($sformatf("CPU%02d_BYTE_AGE",vif.stage),"Forwarded byte has no exact older store owner") return;
              end
            end else if(source!=0)begin `uvm_fatal("CPU11_BYTE_READY","Load passed a matching store with unavailable data") return;end
            youngest=0;
            foreach(ledger[s])if(s<token&&ledger[s].live&&store_operation(s)&&ledger[s].pa_known&&ledger[s].pa[63:3]==e.pa[63:3]&&ledger[s].mask[b]&&s>youngest)youngest=s;
            // A held request may cross the older address-resolution edge.
            // Such a provisional value is legal only if its owner is replayed.
            if(youngest>source)ledger[token].needs_replay=1;
            ledger[token].providers[b]=source;byte_checks++;
          end
          if(e.forwarded)forwarded++;if(e.partial)partial_forwards++;if(e.unknown_older)unknown_bypasses++;
          if(e.pa[63:31]!=33'd1&&token!=oldest_live())begin `uvm_fatal("CPU11_MMIO_ORDER","Speculative load accessed device space") return;end
        end
        memory_launches++;
      end
      e=o.memory_completion;
      if(e.valid)begin
        token=e.token;
        if(!ledger.exists(token))begin `uvm_fatal("CPU11_MEMORY_COMPLETION","Memory completion lost its token") return;end
        if(ledger[token].live&&!e.store)for(int b=0;b<8;b++)if(e.forward_mask[b])begin
          source=e.byte_source[b];
          if(!ledger.exists(source)||e.value[b*8+:8]!=8'(ledger[source].store_data>>(8*(b-int'(ledger[source].pa[2:0])))))begin
            `uvm_fatal("CPU11_FORWARD_VALUE","Completion byte differs from independent older store data") return;
          end
          byte_checks++;
        end
        memory_completions++;
      end
      e=o.memory_replay;
      if(e.valid)begin
        token=e.token;
        if(!ledger.exists(token)||!ledger[token].live||(!ledger[token].load_started&&!ledger[token].offered)||store_operation(token)||e.pc!=ledger[token].uop.pc)begin
          `uvm_fatal("CPU11_REPLAY_OWNER","Replay does not name an executed or held live load") return;
        end
        if(e.related_token!=0)begin
          source=e.related_token;
          if(source>=token||!ledger.exists(source)||!store_operation(source)||!ledger[source].pa_known||ledger[source].pa[63:3]!=ledger[token].pa[63:3])begin
            `uvm_fatal("CPU11_REPLAY_DEPENDENCE","Replay lacks an older physically overlapping store") return;
          end
        end
        if(!ledger[token].needs_replay)begin `uvm_fatal("CPU11_REPLAY_DEPENDENCE","Independent late-store search does not require this replay") return;end
        foreach(ledger[l])if(ledger[l].live&&ledger[l].needs_replay&&l<token)begin
          `uvm_fatal("CPU11_REPLAY_AGE","Replay did not select the oldest contaminated reader") return;
        end
        if(!ledger[token].load_started)held_replays++;
        replays++;
      end
    endfunction
    function void check_execution(cpu13_base_observation o);
      bit[63:0] token,expected;bit ready;issue_t request;int responses,pending_results;
      check_live(o);cycles++;
      if(int'(o.debug.occupancy)>max_occupancy)max_occupancy=int'(o.debug.occupancy);
      pending_results=int'(o.memory_result.valid);
      for(int p=0;p<FU_COUNT;p++)if(o.completed[p].valid)pending_results++;
      for(int p=0;p<2;p++)if(o.fusion_results[p].valid)pending_results++;
      if(pending_results>1)result_conflicts++;
      responses=0;
      for(int p=0;p<FU_COUNT;p++)if(o.completed[p].valid&&o.result_ready[p])begin accept_result(o.completed[p]);responses++;end
      if(o.memory_result.valid&&o.memory_ready)begin accept_result(o.memory_result);responses++;end
      for(int p=0;p<2;p++)if(o.fusion_results[p].valid&&o.fusion_result_ready[p])begin
        accept_result(o.fusion_results[p]);responses++;
        token=o.fusion_results[p].token;
        if(ledger.exists(token)&&ledger[token].live&&ledger[token].fused&&ledger[token].complete)
          fusion_members_epoch[p]++;
      end
      if(responses>1)begin `uvm_fatal("CPU11_RESULT_WIDTH","More than one result accepted on shared bus") return;end
      for(int p=0;p<FU_COUNT;p++)if(o.issued[p].valid&&o.issue_ready[p])begin
        request=o.issued[p];token=request.token;
        if(!ledger.exists(token)||!ledger[token].live||ledger[token].launched||ledger[token].uop!=request.uop)begin `uvm_fatal("CPU11_ISSUE_OWNER","Killed, duplicate or reassigned issue") return;end
        if(p==FU_SERIAL&&token!=oldest_live())begin `uvm_fatal("CPU11_SERIAL_ORDER","Irreversible service passed an older instruction") return;end
        for(int s=0;s<3;s++)if(request.uop.source_used[s])begin
          expected=source_value(token,s,ready);
          if(request.source_token[s]!=ledger[token].source_token[s]||!ready)begin `uvm_fatal("CPU11_SOURCE_READY","Consumer issued before exact producer completion") return;end
          if(ledger[token].source_token[s]!=0)dependency_checks++;
          if(mutation_mode==2&&!mutated&&ledger[token].source_token[s]!=0)begin request.operand[s]^=1;mutated=1;end
          if(request.operand[s]!=expected)begin `uvm_fatal($sformatf("CPU%02d_SOURCE_VALUE",vif.stage),"Operand differs from independent dynamic version") return;end
          operand_checks++;
        end
        issue_checks++;ledger[token].launched=1;
      end
      if(o.fusion_issue.valid&&o.fusion_issue_ready)check_fusion(o.fusion_issue);
      if(o.memory_issue)begin
        token=o.memory_token;
        if(!ledger.exists(token))begin `uvm_fatal("CPU11_MEMORY_ISSUE","Memory issue without lifetime") return;end
        if(ledger[token].live)begin
          if(!memory_operation(token)||ledger[token].launched)begin `uvm_fatal("CPU11_MEMORY_ISSUE","Duplicate memory launch or wrong instruction") return;end
          ledger[token].launched=1;issue_checks++;
        end
      end
      check_memory(o);
    endfunction
    function void check_recovery(cpu13_base_observation o);
      bit inclusive;bit[63:0] cutoff;
      if(o.retire_width==2)dual_retire++;if(o.retire_width==4)quad_retire++;
      if(!o.recover_valid)return;
      cutoff=o.recover_token;inclusive=o.recover_inclusive;
      if(mutation_mode==4&&!mutated&&o.memory_replay.valid&&cutoff==o.memory_replay.token)begin inclusive=0;mutated=1;end
      if(o.memory_replay.valid&&cutoff==o.memory_replay.token&&!inclusive)begin
        `uvm_fatal($sformatf("CPU%02d_REPLAY_CUTOFF",vif.stage),"Memory violation must kill the offending load inclusively") return;
      end
      foreach(ledger[t])if(ledger[t].live&&(cutoff==0||t>cutoff||(inclusive&&t==cutoff)))begin ledger[t].live=0;replayed_instructions++;end
      recoveries++;
    endfunction
    function void check_allocation(cpu13_base_observation o);
      bit[63:0] token,latest;ledger_t e;
      for(int lane=1;lane<vif.width;lane++)if(o.allocated[lane].valid&&!o.allocated[lane-1].valid)begin `uvm_fatal("CPU11_DISPATCH_PREFIX","Accepted non-prefix dispatch lane") return;end
      for(int lane=0;lane<vif.width;lane++)if(o.allocated[lane].valid)begin
        token=o.allocated[lane].token;e='0;e.live=1;e.uop=o.allocated[lane].uop;
        if(token!=last_token+1||ledger.exists(token))begin `uvm_fatal("CPU11_ALLOC_OWNER","Lifetime reused or skipped") return;end
        for(int s=0;s<3;s++)begin
          latest=0;
          if(e.uop.source_used[s])begin
            foreach(ledger[t])if(ledger[t].live&&ledger[t].uop.destination_valid&&ledger[t].uop.destination_fp==e.uop.source_fp[s]&&ledger[t].uop.destination==e.uop.source_reg[s]&&t>latest)latest=t;
            e.initial_value[s]=e.uop.source_fp[s]?model.f[e.uop.source_reg[s]]:model.x[e.uop.source_reg[s]];
          end
          if(o.allocated[lane].source_token[s]!=latest)begin `uvm_fatal("CPU11_RENAME_MAP",$sformatf("token=%0d source=%0d got=%0d expected=%0d",token,s,o.allocated[lane].source_token[s],latest)) return;end
          e.source_token[s]=latest;
        end
        if(e.uop.fault)e.complete=1;
        ledger[token]=e;last_token=token;allocations++;
      end
    endfunction
    function void check_frontend(cpu13_base_observation o);
      cpu11_verif_pkg::front_sample_t e;bit[63:0] id;
      for(int n=0;n<32;n++)if(o.front[n].valid)begin
        e=o.front[n];id=e.id;
        if(mutation_mode==5&&!mutated&&e.kind==2)begin e.kind=1;mutated=1;end
        case(e.kind)
          1:begin
            if(ftq.exists(id)&&ftq[id].active)begin `uvm_fatal("CPU13_FTQ_REUSE","Fetch metadata reused before release") return;end
            ftq[id]='0;ftq[id].active=1;ftq[id].epoch=e.epoch;ftq[id].pc=e.pc;ftq_allocations++;
          end
          2:begin
            if(!ftq.exists(id)||!ftq[id].active||ftq[id].epoch!=e.epoch||token_front_live.exists(e.token))begin `uvm_fatal("CPU13_FTQ_DISPATCH","Dispatch has no unique fetch metadata owner") return;end
            if(ftq[id].queued<=0)begin `uvm_fatal("CPU13_FTQ_DISPATCH","Dispatch has no queued decode owner") return;end
            token_ftq[e.token]=id;token_front_live[e.token]=1;token_front_committed[e.token]=0;ftq[id].queued--;ftq[id].outstanding++;ftq_dispatches++;
          end
          3:begin
            if(!token_front_live.exists(e.token)||!token_front_live[e.token]||!token_front_committed[e.token]||token_ftq[e.token]!=id)begin `uvm_fatal("CPU13_FTQ_RETIRE","Retirement lost its fetch metadata owner") return;end
            token_front_live[e.token]=0;if(id!=0)ftq[id].outstanding--;ftq_retires++;
          end
          7:stale_front_events++;
          8,11:begin
            if(!ftq.exists(id)||!ftq[id].active||ftq[id].epoch!=e.epoch)begin `uvm_fatal("CPU13_FTQ_UPDATE","Late update targeted obsolete metadata") return;end
          end
          10,15:begin
            foreach(token_front_live[t])if(!e.late&&token_front_live[t]&&!token_front_committed[t]&&
              (e.fault||t>e.token||(e.taken&&t==e.token)))begin
              if(token_ftq[t]!=0)ftq[token_ftq[t]].outstanding--;token_front_live[t]=0;
            end
            foreach(ftq[f])ftq[f].queued=0;
          end
          14:begin
            if(id!=0||e.token==0||token_front_live.exists(e.token))begin `uvm_fatal("CPU12_IRQ_OWNER","Interrupt injection has no unique non-FTQ token") return;end
            token_ftq[e.token]=0;token_front_live[e.token]=1;token_front_committed[e.token]=0;ftq_dispatches++;
          end
          16:begin
            if(!ftq.exists(id)||!ftq[id].active||ftq[id].epoch!=e.epoch)begin `uvm_fatal("CPU13_FTQ_DECODE","Decode has no live generation owner") return;end
            ftq[id].queued++;
          end
          17:begin
            if(!token_front_live.exists(e.token)||!token_front_live[e.token]||token_ftq[e.token]!=id||token_front_committed[e.token])begin `uvm_fatal("CPU13_FTQ_COMMIT","Commit has no unique pending owner") return;end
            token_front_committed[e.token]=1;
          end
          12:begin
            if(!ftq.exists(id)||!ftq[id].active||ftq[id].epoch!=e.epoch||(ftq[id].outstanding!=0||ftq[id].queued!=0))begin `uvm_fatal("CPU13_FTQ_REUSE","Fetch metadata released while a consumer still owns it") return;end
            ftq[id].active=0;ftq_releases++;
          end
          default:;
        endcase
      end
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(completed_cases==0||compared_events==0||bus_checks==0||issue_checks==0||allocations==0)`uvm_error("CPU11_EMPTY","No completed checked execution")
      if(needs_uncached&&(uncached_effects<completed_cases||direct_writes<completed_cases))`uvm_error("CPU11_UNCACHED_EMPTY","Missing independently checked uncached store path")
      if(mutation_mode!=0)`uvm_error("CPU11_MUTATION_MISSED","Required checker corruption escaped detection")
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info($sformatf("CPU%02d_CHECKED",vif.stage),$sformatf("completed_cases=%0d compared_events=%0d bus_checks=%0d reset_epochs=%0d word_events=%0d fp_events=%0d allocations=%0d issue_checks=%0d operand_checks=%0d cache_offers=%0d cache_accepts=%0d lower_accepts=%0d lower_returns=%0d held_replays=%0d dependency_checks=%0d completed_results=%0d stale_results=%0d recoveries=%0d dual_retire=%0d quad_retire=%0d cycles=%0d max_occupancy=%0d result_conflicts=%0d authorized_effects=%0d uncached_effects=%0d direct_writes=%0d memory_launches=%0d memory_completions=%0d byte_checks=%0d translations=%0d replays=%0d forwarded=%0d partial_forwards=%0d unknown_bypasses=%0d live_checks=%0d store_checks=%0d replayed_instructions=%0d ftq_allocations=%0d ftq_releases=%0d ftq_dispatches=%0d ftq_retires=%0d stale_front_events=%0d",completed_cases,compared_events,bus_checks,reset_epochs,word_events,fp_events,allocations,issue_checks,operand_checks,cache_offers,cache_accepts,lower_accepts,lower_returns,held_replays,dependency_checks,completed_results,killed_results,recoveries,dual_retire,quad_retire,cycles,max_occupancy,result_conflicts,authorized_effects,uncached_effects,direct_writes,memory_launches,memory_completions,byte_checks,translations,replays,forwarded,partial_forwards,unknown_bypasses,live_checks,store_checks,replayed_instructions,ftq_allocations,ftq_releases,ftq_dispatches,ftq_retires,stale_front_events),UVM_LOW)
    endfunction
  endclass
  class cpu13_base_coverage extends uvm_subscriber#(cpu13_base_observation);
    `uvm_component_utils(cpu13_base_coverage)
    covergroup retire_cg with function sample(int category,bit compressed,bit trap,int bytes,bit sign_bit,bit fp_write,bit[4:0] flags);
      operation:coverpoint category {bins integer64={0};bins word={1};bins muldiv={2};bins memory={3};bins atomic={4};bins compressed_op={5};bins fp={6};bins csr={7};bins fence={8};bins control={9};bins trap_op={10};}
      length_kind:coverpoint compressed {bins full={0};bins half={1};}
      trap_kind:coverpoint trap {bins normal={0};bins exception={1};}
      memory_bytes:coverpoint bytes {bins no_bytes={0};bins byte_access={1};bins half_access={2};bins word_access={4};bins double_access={8};}
      result_sign:coverpoint sign_bit {bins positive={0};bins negative={1};}
      floating_write:coverpoint fp_write {bins integer_only={0};bins float_register={1};}
      floating_flags:coverpoint flags {bins exact={0};bins inexact={1};bins underflow={3};bins overflow={5};bins divide_zero={8};bins invalid={16};}
    endgroup
    virtual cpu13_base_uvm_if vif;
    // Occupancy and utilization are normalized against the declared geometry;
    // CPU12 adds the explicit 0..4 lane measurements below.
    covergroup scheduling_cg with function sample(int window,int dispatches,int commits,bit conflict);
      occupancy:coverpoint window {bins empty={0};bins short_window={1};bins occupied={2};bins full={3};illegal_bins overflow=default;}
      dispatch_utilization:coverpoint dispatches {bins idle={0};bins partial={1};bins full={2};illegal_bins invalid=default;}
      retirement_utilization:coverpoint commits {bins idle={0};bins partial={1};bins full={2};illegal_bins invalid=default;}
      result_contention:coverpoint conflict {bins clear={0};bins contended={1};}
    endgroup
    covergroup memory_cg with function sample(int policy_value,bit store,int bytes,int forwarding_kind,bit unknown);
      policy_kind:coverpoint policy_value {bins conservative={0};bins blind={1};bins store_set={2};illegal_bins invalid=default;}
      direction:coverpoint store {bins load={0};bins write={1};}
      access_bytes:coverpoint bytes {bins byte_access={1};bins half_access={2};bins word_access={4};bins double_access={8};illegal_bins invalid=default;}
      forwarding:coverpoint forwarding_kind iff(!store) {bins none={0};bins partial={1};bins full={2};}
      older_address:coverpoint unknown iff(!store) {bins all_known={0};bins unknown_store={1};}
      policy_direction_width:cross policy_kind,direction,access_bytes;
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
    function new(string name,uvm_component parent);super.new(name,parent);retire_cg=new();scheduling_cg=new();dependency_cg=new();issue_cg=new();memory_cg=new();endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu13_base_uvm_if)::get(this,"","vif",vif))`uvm_fatal("CPU11_CONFIG","Missing coverage interface")
    endfunction
    function void write(cpu13_base_observation t);
      int category;
      retire_t e;
      if(t.kind==5&&t.memory_event.valid)begin
        memory_cg.sample(int'(vif.policy),t.memory_event.store,$countones(t.memory_event.mask),
          (t.memory_event.forward_mask&t.memory_event.mask)==0?0:
          ((t.memory_event.forward_mask&t.memory_event.mask)==t.memory_event.mask?2:1),t.memory_event.unknown_older);
      end
      if(t.kind==6)begin
        int dispatches,responses;
        dispatches=0;responses=0;
        for(int lane=0;lane<4;lane++)if(t.allocated[lane].valid)begin
          dispatches++;
          for(int j=0;j<3;j++)if(t.allocated[lane].uop.source_used[j])
            dependency_cg.sample(t.allocated[lane].uop.source_fp[j],t.allocated[lane].source_token[j]!=0);
        end
        for(int p=0;p<FU_COUNT;p++)begin
          if(t.completed[p].valid)responses++;
          if(t.issued[p].valid)issue_cg.sample(p,!t.issue_ready[p]);
        end
        scheduling_cg.sample(t.debug.occupancy==vif.entries?3:(t.debug.occupancy>=4?2:(t.debug.occupancy>0?1:0)),dispatches==vif.width?2:(dispatches>0?1:0),t.retire_width==vif.width?2:(t.retire_width>0?1:0),responses>1);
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
  class cpu13_base_env extends uvm_env;
    `uvm_component_utils(cpu13_base_env)
    uvm_sequencer#(cpu13_base_program_item) sequencer;
    cpu13_base_driver driver;cpu13_base_monitor monitor;cpu13_base_scoreboard scoreboard;cpu13_base_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=uvm_sequencer#(cpu13_base_program_item)::type_id::create("sequencer",this);
      driver=cpu13_base_driver::type_id::create("driver",this);monitor=cpu13_base_monitor::type_id::create("monitor",this);
      scoreboard=cpu13_base_scoreboard::type_id::create("scoreboard",this);coverage=cpu13_base_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      driver.start_ap.connect(scoreboard.program_in);monitor.observed_ap.connect(scoreboard.observation_in);
      monitor.observed_ap.connect(coverage.analysis_export);
    endfunction
  endclass
  class cpu13_base_base_test extends uvm_test;
    `uvm_component_utils(cpu13_base_base_test)
    cpu13_base_env env;
    int scenario,count,mutation_mode,policy=2;
    bit reset_work;
    function new(string name,uvm_component parent);super.new(name,parent);scenario=0;count=2;endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);uvm_config_db#(int)::set(this,"env.scoreboard","mutation_mode",mutation_mode);
      env=cpu13_base_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu13_base_sequence seq;
      phase.raise_objection(this);seq=cpu13_base_sequence::type_id::create("sequence");
      seq.scenario=scenario;seq.count=count;seq.policy=policy;seq.reset_work=reset_work;seq.start(env.sequencer);
      if(env.scoreboard.completed_cases!=count)`uvm_fatal("CPU11_COMPLETION","Missing checked program")
      phase.drop_objection(this);
    endtask
  endclass
  `define CPU11_TEST(NAME,SCENARIO,COUNT) \
    class NAME extends cpu13_base_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;count=COUNT;endfunction \
    endclass
  `CPU11_TEST(cpu13_base_smoke_test,0,2)
  `CPU11_TEST(cpu13_base_integer_test,1,4)
  `CPU11_TEST(cpu13_base_atomic_test,2,4)
  `CPU11_TEST(cpu13_base_compressed_test,3,4)
  `CPU11_TEST(cpu13_base_fp_test,4,5)
  `CPU11_TEST(cpu13_base_csr_test,5,4)
  `CPU11_TEST(cpu13_base_memory_test,6,4)
  `CPU11_TEST(cpu13_base_fault_test,7,6)
  `undef CPU11_TEST
  class cpu13_base_reset_test extends cpu13_base_base_test;
    `uvm_component_utils(cpu13_base_reset_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=3;reset_work=1;endfunction
  endclass
  `define CPU11_SCHEDULE_TEST(NAME,SCENARIO) \
    class NAME extends cpu13_base_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;count=2;endfunction \
    endclass
  `CPU11_SCHEDULE_TEST(cpu13_base_versions_test,8)
  `CPU11_SCHEDULE_TEST(cpu13_base_recovery_test,9)
  `CPU11_SCHEDULE_TEST(cpu13_base_pressure_test,10)
  `CPU11_SCHEDULE_TEST(cpu13_base_fp_versions_test,11)
  `CPU11_SCHEDULE_TEST(cpu13_base_serial_test,12)
  `CPU11_SCHEDULE_TEST(cpu13_base_precise_test,13)
  `CPU11_SCHEDULE_TEST(cpu13_base_straddle_test,14)
  `undef CPU11_SCHEDULE_TEST
  class cpu13_base_arch_mutation_test extends cpu13_base_base_test;
    `uvm_component_utils(cpu13_base_arch_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=1;endfunction
  endclass
  class cpu13_base_source_mutation_test extends cpu13_base_base_test;
    `uvm_component_utils(cpu13_base_source_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=8;count=1;mutation_mode=2;endfunction
  endclass
  `define CPU11_MEMORY_TEST(NAME,SCENARIO,POLICY,COUNT) \
    class NAME extends cpu13_base_base_test; \
      `uvm_component_utils(NAME) \
      function new(string name,uvm_component parent);super.new(name,parent);scenario=SCENARIO;policy=POLICY;count=COUNT;endfunction \
    endclass
  `CPU11_MEMORY_TEST(cpu13_base_independent_p0_test,15,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_independent_p1_test,15,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_independent_p2_test,15,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_violation_p0_test,16,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_violation_p1_test,16,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_violation_p2_test,16,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_byte_forward_p0_test,17,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_byte_forward_p1_test,17,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_byte_forward_p2_test,17,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_split_ready_p0_test,18,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_split_ready_p1_test,18,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_split_ready_p2_test,18,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_store_sets_p0_test,19,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_store_sets_p1_test,19,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_store_sets_p2_test,19,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_ordering_p0_test,20,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_ordering_p1_test,20,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_ordering_p2_test,20,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_mshr_p0_test,21,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_mshr_p1_test,21,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_mshr_p2_test,21,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_recovery_p0_test,22,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_recovery_p1_test,22,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_recovery_p2_test,22,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_fault_p0_test,23,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_fault_p1_test,23,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_memory_fault_p2_test,23,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_aliases_p0_test,24,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_aliases_p1_test,24,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_aliases_p2_test,24,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_versions_p0_test,25,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_versions_p1_test,25,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_versions_p2_test,25,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_branch_positions_p0_test,26,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_branch_positions_p1_test,26,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_branch_positions_p2_test,26,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_straddle_p0_test,27,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_straddle_p1_test,27,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_straddle_p2_test,27,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_lookahead_p0_test,28,0,2)
  `CPU11_MEMORY_TEST(cpu13_base_lookahead_p1_test,28,1,2)
  `CPU11_MEMORY_TEST(cpu13_base_lookahead_p2_test,28,2,2)
  `CPU11_MEMORY_TEST(cpu13_base_wide_fault_p0_test,29,0,4)
  `CPU11_MEMORY_TEST(cpu13_base_wide_fault_p1_test,29,1,4)
  `CPU11_MEMORY_TEST(cpu13_base_wide_fault_p2_test,29,2,4)
  `undef CPU11_MEMORY_TEST
  class cpu13_base_byte_age_mutation_test extends cpu13_base_base_test;
    `uvm_component_utils(cpu13_base_byte_age_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=17;count=1;policy=1;mutation_mode=3;endfunction
  endclass
  class cpu13_base_replay_mutation_test extends cpu13_base_base_test;
    `uvm_component_utils(cpu13_base_replay_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);scenario=16;count=1;policy=1;mutation_mode=4;endfunction
  endclass
endpackage
