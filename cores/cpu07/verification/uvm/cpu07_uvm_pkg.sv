`timescale 1ns/1ps
package cpu07_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  import cpu07_pkg::*;
  import cpu07_integer_ref_pkg::*;
  typedef enum int {RUN_BEGIN, RETIRE, COHERENCE, PREDICTOR, RUN_END} sample_kind_t;

  class cpu07_program extends uvm_sequence_item;
    `uvm_object_utils(cpu07_program)
    rand int unsigned scenario, seed, max_delay;
    rand bit dual, predict, gshare, smp;
    bit reset_inflight;
    constraint legal { scenario inside {[0:15]}; seed inside {[1:32'h7fffffff]}; max_delay inside {[0:15]}; }
    function new(string name="cpu07_program"); super.new(name); endfunction
  endclass

  class cpu07_sample extends uvm_sequence_item;
    `uvm_object_utils(cpu07_sample)
    sample_kind_t kind;
    int hart, lane, scenario;
    bit dual, predict, gshare, smp, aborted;
    byte unsigned image[];
    retire_t trace;
    coherence_event_t coherence;
    logic [1:0] candidates;
    logic [1:0][63:0] pcs;
    logic [1:0][31:0] instructions;
    logic [1:0][2:0] lengths;
    bit pair_allowed;
    pair_reason_t pair_reason;
    prediction_t prediction;
    predictor_debug_t after_state;
    bit accept, cancel, invalidate, resolve, taken, trap, recovery;
    logic [31:0] resolved_instruction;
    logic [63:0] resolved_next, resolved_target;
    function new(string name="cpu07_sample"); super.new(name); endfunction
  endclass

  class cpu07_sequence extends uvm_sequence #(cpu07_program);
    `uvm_object_utils(cpu07_sequence)
    string mode="smoke";
    function new(string name="cpu07_sequence"); super.new(name); endfunction
    task body();
      cpu07_program item;
      int count;
      case (mode)
        "pairing": count=6;
        "prediction": count=8;
        "memory", "fault": count=3;
        "reset": count=4;
        default: count=2;
      endcase
      for (int k=0;k<count;k++) begin
        item=cpu07_program::type_id::create($sformatf("program_%0d",k));
        start_item(item);
        if (!item.randomize()) `uvm_fatal("CPU07_RANDOMIZE","program constraints unsatisfiable")
        item.dual=1; item.predict=1; item.gshare=1'(k); item.smp=1'(k);
        case (mode)
          "pairing": begin item.scenario=k; item.smp=1; end
          "prediction": begin
            case (k/2) 0:item.scenario=7; 1:item.scenario=8; 2:item.scenario=9; default:item.scenario=15; endcase
            item.smp=1;
          end
          "memory": begin
            case(k) 0:item.scenario=6; 1:item.scenario=13; default:item.scenario=14; endcase
            item.smp=1;
          end
          "fault": begin item.scenario=10+k; item.smp=1; end
          "reset": begin item.scenario=k<2?0:7; item.reset_inflight=(k%2==0); item.smp=1; end
          default: begin item.scenario=k==0?0:4; item.dual=1'(k); item.predict=1'(k); end
        endcase
        finish_item(item);
      end
    endtask
  endclass

  class cpu07_driver extends uvm_driver #(cpu07_program);
    `uvm_component_utils(cpu07_driver)
    virtual cpu07_uvm_if vif;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu07_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("CPU07_VIF","missing interface")
    endfunction
    task run_phase(uvm_phase phase);
      cpu07_program item;
      forever begin
        seq_item_port.get_next_item(item);
        while(!vif.ready) @(negedge vif.clk);
        @(negedge vif.clk);
        vif.scenario=item.scenario; vif.seed=item.seed; vif.max_delay=item.max_delay;
        vif.dual=item.dual; vif.predict=item.predict; vif.gshare=item.gshare; vif.smp=item.smp;
        vif.start=0; vif.abort_request=0; vif.request=1;
        while(!vif.prepared) @(negedge vif.clk);
        // The passive monitor publishes the initialized image while reset is held.
        repeat(2) @(negedge vif.clk);
        vif.start=1;
        for(int watchdog=0;watchdog<300000;watchdog++) begin
          @(negedge vif.clk);
          if(item.reset_inflight && vif.retired_count>=8 && vif.physical_pending) vif.abort_request=1;
          if(vif.finished) break;
          if(watchdog==299999) `uvm_fatal("CPU07_DRIVER_TIMEOUT","program did not finish")
        end
        if(item.reset_inflight && !vif.aborted) `uvm_fatal("CPU07_RESET_MISSED","required reset did not interrupt accepted memory")
        repeat(2) @(negedge vif.clk);
        vif.request=0; vif.start=0; vif.abort_request=0;
        while(!vif.ready) @(negedge vif.clk);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class cpu07_monitor extends uvm_component;
    `uvm_component_utils(cpu07_monitor)
    virtual cpu07_uvm_if vif;
    uvm_analysis_port #(cpu07_sample) observed;
    bit injected;
    function new(string name,uvm_component parent); super.new(name,parent); observed=new("observed",this); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu07_uvm_if)::get(this,"","vif",vif)) `uvm_fatal("CPU07_VIF","missing interface")
    endfunction
    virtual function void corrupt(cpu07_sample sample); endfunction
    function void publish(cpu07_sample sample); corrupt(sample); observed.write(sample); endfunction
    task run_phase(uvm_phase phase);
      cpu07_sample sample, before_edge[2];
      bit previous_prepared=0,previous_finished=0,enabled;
      forever begin
        @(posedge vif.clk);
        enabled=vif.rst_n;
        if(enabled) for(int h=0;h<2;h++) begin
          before_edge[h]=new;
          before_edge[h].kind=PREDICTOR; before_edge[h].hart=h;
          before_edge[h].candidates=vif.candidate_valid[h];
          before_edge[h].pcs=vif.candidate_pc[h]; before_edge[h].instructions=vif.candidate_insn[h];
          before_edge[h].lengths=vif.candidate_len[h]; before_edge[h].pair_allowed=vif.pair_allowed[h];
          before_edge[h].pair_reason=vif.pair_reason[h]; before_edge[h].prediction=vif.prediction[h];
          before_edge[h].accept=vif.lookup_accept[h]; before_edge[h].cancel=vif.cancel[h];
          before_edge[h].invalidate=vif.invalidate[h]; before_edge[h].resolve=vif.resolve_valid[h];
          before_edge[h].taken=vif.resolve_taken[h]; before_edge[h].trap=vif.resolve_trap[h];
          before_edge[h].resolved_instruction=vif.resolve_insn[h];
          before_edge[h].resolved_next=vif.resolve_next[h]; before_edge[h].resolved_target=vif.resolve_target[h];
          before_edge[h].recovery=vif.recovery[h];
        end
        #2;
        if(vif.prepared&&!previous_prepared) begin
          sample=new; sample.kind=RUN_BEGIN; sample.scenario=int'(vif.scenario);
          sample.dual=vif.dual; sample.predict=vif.predict; sample.gshare=vif.gshare; sample.smp=vif.smp;
          sample.image=new[65536]; foreach(sample.image[k]) sample.image[k]=vif.image[k];
          publish(sample);
        end
        if(enabled&&vif.rst_n) begin
          for(int h=0;h<2;h++) begin before_edge[h].after_state=vif.predictor_debug[h]; publish(before_edge[h]); end
          if(vif.coherence.valid) begin sample=new; sample.kind=COHERENCE; sample.coherence=vif.coherence; publish(sample); end
          for(int h=0;h<2;h++) begin
            if(vif.retire0[h].valid) begin sample=new; sample.kind=RETIRE; sample.hart=h; sample.lane=0; sample.trace=vif.retire0[h]; publish(sample); end
            if(vif.retire1[h].valid) begin sample=new; sample.kind=RETIRE; sample.hart=h; sample.lane=1; sample.trace=vif.retire1[h]; publish(sample); end
          end
        end
        if(vif.finished&&!previous_finished) begin sample=new; sample.kind=RUN_END; sample.aborted=vif.aborted; publish(sample); end
        previous_prepared=vif.prepared; previous_finished=vif.finished;
      end
    endtask
  endclass

  class cpu07_lane_corrupt_monitor extends cpu07_monitor;
    `uvm_component_utils(cpu07_lane_corrupt_monitor)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void corrupt(cpu07_sample sample);
      if(!injected && sample.kind==RETIRE && sample.lane==1) begin sample.trace.order++; injected=1; end
    endfunction
  endclass
  class cpu07_history_corrupt_monitor extends cpu07_monitor;
    `uvm_component_utils(cpu07_history_corrupt_monitor)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void corrupt(cpu07_sample sample);
      if(!injected && sample.kind==PREDICTOR && sample.accept) begin sample.after_state.pending_index^=1; injected=1; end
    endfunction
  endclass

  class cpu07_arch_model extends integer_stream_model;
    virtual function void fail(input string message);
      uvm_report_fatal("CPU07_DIFF",message,UVM_NONE);
    endfunction
  endclass

  class cpu07_scoreboard extends uvm_subscriber #(cpu07_sample);
    `uvm_component_utils(cpu07_scoreboard)
    cpu07_arch_model model[2];
    bit active, wide, predicting, gshare, shared_harts, sleeping[2], pred_pending[2];
    int scenario, history[2], committed_history[2], saved_history[2], saved_index[2], counters[2][16];
    logic [31:0] pending_token[2];
    logic [63:0] saved_next[2], saved_fallthrough[2];
    logic [63:0] ras[2][$], committed_ras[2][$], saved_ras[2][$];
    byte unsigned memory[longint unsigned];
    mem_req_t pending0[$],pending1[$];
    logic [63:0] next_coherence;
    int unsigned programs,completed,reset_epochs,events,pairs,straddles,predictions,predictor_checks,coherence_checks;
    function new(string name,uvm_component parent); super.new(name,parent); foreach(model[h])model[h]=new; endfunction
    function automatic logic [63:0] word_at(logic[63:0] address);
      logic[63:0] value,base;
      value=0;base=address&~64'd7;
      for(int k=0;k<8;k++)if(memory.exists(base+64'(k)))value[k*8+:8]=memory[base+64'(k)];
      return value;
    endfunction
    function automatic ras_action_t independent_hint(logic[31:0] instruction);
      bit d,s;
      d=instruction[11:7] inside {5'd1,5'd5};s=instruction[19:15] inside {5'd1,5'd5};
      if(instruction[6:0]==7'h6f)return d?RAS_PUSH:RAS_NONE;
      if(instruction[6:0]!=7'h67||instruction[14:12]!=0)return RAS_NONE;
      if(d&&s)return instruction[11:7]==instruction[19:15]?RAS_PUSH:RAS_POP_PUSH;
      if(d)return RAS_PUSH;
      return s?RAS_POP:RAS_NONE;
    endfunction
    function automatic void stack_update(ref logic[63:0] q[$],input ras_action_t action,input logic[63:0] return_pc);
      logic[63:0] unused_removed;
      if(action[0]&&q.size()!=0)unused_removed=q.pop_back();
      if(action[1])begin if(q.size()==8)unused_removed=q.pop_front();q.push_back(return_pc);end
    endfunction
    function automatic bit simple(logic[31:0] insn);
      case(insn[6:0])
        7'h37,7'h17:return 1;
        7'h13:case(insn[14:12])1:return insn[31:26]==0;5:return insn[31:26] inside {6'h0,6'h10};default:return 1;endcase
        7'h1b:case(insn[14:12])0:return 1;1:return insn[31:25]==0;5:return insn[31:25] inside {7'h0,7'h20};default:return 0;endcase
        7'h33:return insn[31:25]==0||(insn[31:25]==32&&(insn[14:12] inside {3'd0,3'd5}));
        7'h3b:return (insn[31:25]==0&&(insn[14:12] inside {3'd0,3'd1,3'd5}))||(insn[31:25]==32&&(insn[14:12] inside {3'd0,3'd5}));
        default:return 0;
      endcase
    endfunction
    function automatic void check_prediction(cpu07_sample sample);
      int h,expected_index;
      bit expected_pair,use1,use2,conditional;
      logic[4:0] destination;
      logic[31:0] first,second;
      logic[15:0][1:0] packed_counters;
      ras_action_t action;
      h=sample.hart;first=sample.instructions[0];second=sample.instructions[1];destination=first[11:7];
      use1=second[6:0] inside {7'h13,7'h1b,7'h33,7'h3b};use2=second[6:0] inside {7'h33,7'h3b};
      expected_pair=wide&&sample.candidates==3&&simple(first)&&simple(second);
      if(destination!=0&&((use1&&second[19:15]==destination)||(use2&&second[24:20]==destination)||second[11:7]==destination))expected_pair=0;
      if(sample.pair_allowed!=expected_pair)`uvm_fatal("CPU07_PAIRING","accepted pair disagrees with independent dependency/resource policy")
      if(sample.cancel||sample.invalidate)begin
        history[h]=committed_history[h];ras[h]=committed_ras[h];pred_pending[h]=0;
      end else if(sample.resolve&&pred_pending[h])begin
        conditional=!sample.trap&&sample.resolved_instruction[6:0]==7'h63;
        if(sample.recovery!=(saved_next[h]!=sample.resolved_next))`uvm_fatal("CPU07_PREDICTOR_CONTEXT","wrong redirect decision")
        history[h]=saved_history[h];
        if(conditional)begin
          history[h]=(history[h]*2+int'(sample.taken))%16;
          counters[h][saved_index[h]]+=sample.taken?1:-1;
          if(counters[h][saved_index[h]]>3)counters[h][saved_index[h]]=3;
          if(counters[h][saved_index[h]]<0)counters[h][saved_index[h]]=0;
        end
        committed_history[h]=history[h];ras[h]=saved_ras[h];
        action=sample.trap?RAS_NONE:independent_hint(sample.resolved_instruction);
        stack_update(ras[h],action,saved_fallthrough[h]);committed_ras[h]=ras[h];pred_pending[h]=0;
      end else if(sample.accept)begin
        if(pred_pending[h])`uvm_fatal("CPU07_PREDICTOR_CONTEXT","overwritten live prediction")
        expected_index=int'(sample.pcs[0][4:1])^(gshare?history[h]:0);
        if(sample.prediction.index!=4'(expected_index)||sample.prediction.history!=4'(history[h]))
          `uvm_fatal("CPU07_PREDICTOR_CONTEXT","lookup did not use saved history")
        saved_index[h]=expected_index;saved_history[h]=history[h];saved_ras[h]=ras[h];
        saved_fallthrough[h]=sample.pair_allowed?sample.pcs[1]+64'(sample.lengths[1]):sample.pcs[0]+64'(sample.lengths[0]);
        saved_next[h]=sample.prediction.next_pc;pending_token[h]=sample.prediction.token;pred_pending[h]=1;
        if(sample.prediction.hit&&sample.prediction.taken&&sample.prediction.ras_action[0]&&ras[h].size()!=0)
          if(sample.prediction.next_pc!=ras[h][ras[h].size()-1])`uvm_fatal("CPU07_PREDICTOR_CONTEXT","return prediction lost RAS contents")
        if(sample.prediction.kind==CF_BRANCH)history[h]=(history[h]*2+int'(sample.prediction.taken))%16;
        if(sample.prediction.taken)stack_update(ras[h],sample.prediction.ras_action,saved_fallthrough[h]);
        predictions++;
      end
      for(int k=0;k<16;k++)packed_counters[k]=2'(counters[h][k]);
      if(sample.after_state.pending!=pred_pending[h]||sample.after_state.history!=4'(history[h])||
          sample.after_state.ras_count!=4'(ras[h].size())||sample.after_state.counters!=packed_counters)
        `uvm_fatal("CPU07_PREDICTOR_CONTEXT","predictor state or saved-index training mismatch")
      if(pred_pending[h]&&(sample.after_state.pending_index!=4'(saved_index[h])||sample.after_state.pending_token!=pending_token[h]))
        `uvm_fatal("CPU07_PREDICTOR_CONTEXT","live context identity/index changed")
      if(sample.invalidate&&sample.after_state.btb_valid!=0)
        `uvm_fatal("CPU07_PREDICTOR_CONTEXT","serial context transition retained virtual BTB tags")
      predictor_checks++;
    endfunction

    function void write(cpu07_sample sample);
      logic[63:0] old_word,new_word,base;
      mem_req_t request;
      int h;
      case(sample.kind)
        RUN_BEGIN:begin
          if(active)`uvm_fatal("CPU07_RUN_OWNER","overlapping programs")
          active=1;wide=sample.dual;predicting=sample.predict;gshare=sample.gshare;shared_harts=sample.smp;scenario=sample.scenario;
          memory.delete();pending0.delete();pending1.delete();next_coherence=0;programs++;
          foreach(model[k])begin
            model[k].reset(64'h80000000+64'(k*8192),64'(k));sleeping[k]=0;pred_pending[k]=0;
            history[k]=0;committed_history[k]=0;saved_history[k]=0;saved_index[k]=0;pending_token[k]=0;
            ras[k].delete();saved_ras[k].delete();committed_ras[k].delete();
            for(int j=0;j<16;j++)counters[k][j]=1;
          end
          foreach(sample.image[k])if(sample.image[k]!=0)begin
            memory[64'h80000000+64'(k)]=sample.image[k];
            model[0].memory[64'h80000000+64'(k)]=sample.image[k];model[1].memory[64'h80000000+64'(k)]=sample.image[k];
          end
        end
        PREDICTOR:if(active)check_prediction(sample);
        COHERENCE:begin
          if(!active)`uvm_fatal("CPU07_RUN_OWNER","coherence event outside program")
          if(sample.coherence.serial!=next_coherence||sample.coherence.master>=2||
              sample.coherence.response.id!=sample.coherence.request.id)`uvm_fatal("CPU07_COHERENCE","transaction identity mismatch")
          next_coherence++;coherence_checks++;
          if(!sample.coherence.response.error)begin
            request=sample.coherence.request;old_word=word_at(request.addr);new_word=old_word;
            if(sample.coherence.old_word!=old_word||sample.coherence.response.rdata!=old_word)
              `uvm_fatal("CPU07_COHERENCE","stale coherent data")
            if(request.kind==MEM_WRITE)begin
              base=request.addr&~64'd7;
              for(int k=0;k<8;k++)if(request.wstrb[k])begin
                new_word[k*8+:8]=request.wdata[k*8+:8];memory[base+64'(k)]=request.wdata[k*8+:8];
                model[0].memory[base+64'(k)]=request.wdata[k*8+:8];model[1].memory[base+64'(k)]=request.wdata[k*8+:8];
              end
              if(sample.coherence.master==0)pending0.push_back(request);else pending1.push_back(request);
            end
            if(sample.coherence.new_word!=new_word)`uvm_fatal("CPU07_COHERENCE","incorrect coherent update")
          end
        end
        RETIRE:begin
          h=sample.hart;
          if(!active||sleeping[h])`uvm_fatal("CPU07_RUN_OWNER","retirement outside active stream")
          model[h].step(sample.trace);events++;
          if(sample.trace.length==4&&sample.trace.pc[2:0]==6)straddles++;
          if(sample.lane==1)begin if(!wide||sample.trace.trap)`uvm_fatal("CPU07_PREFIX","invalid younger retirement") pairs++;end
          if(sample.trace.mem_valid&&sample.trace.mem_write)begin
            if(h==0)begin if(pending0.size()==0)`uvm_fatal("CPU07_STORE_OWNER","missing serialized store") request=pending0.pop_front();end
            else begin if(pending1.size()==0)`uvm_fatal("CPU07_STORE_OWNER","missing serialized store") request=pending1.pop_front();end
            if(request.addr!=sample.trace.mem_addr||request.wstrb!=sample.trace.mem_mask||
              ((request.wdata^sample.trace.mem_wdata)&model[h].byte_mask(sample.trace.mem_mask))!=0)
              `uvm_fatal("CPU07_STORE_OWNER","store retirement disagrees with memory effect")
          end
          if(sample.trace.insn==32'h10500073&&!sample.trace.trap)sleeping[h]=1;
        end
        RUN_END:begin
          if(!active)`uvm_fatal("CPU07_RUN_OWNER","duplicate completion")
          if(sample.aborted)reset_epochs++;
          else begin
            if(!sleeping[0]||!sleeping[1]||pending0.size()!=0||pending1.size()!=0)
              `uvm_fatal("CPU07_STORE_OWNER","unfinished stream or unretired store effect")
            if(scenario==4&&(model[0].straddles!=48||model[1].straddles!=(shared_harts?48:0)))
              `uvm_fatal("CPU07_STRADDLE_MISSED","mixed-length scenario did not retire each fetch-word crossing")
            completed++;
          end
          active=0;
        end
      endcase
    endfunction
    function void check_phase(uvm_phase phase);
      super.check_phase(phase);
      if(active||completed==0||events==0||predictions==0||predictor_checks==0||coherence_checks==0)
        `uvm_fatal("CPU07_EMPTY_CAMPAIGN","required checks did not execute")
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info("CPU07_CHECKED",$sformatf("programs=%0d completed=%0d reset_epochs=%0d events=%0d pairs=%0d straddles=%0d predictions=%0d predictor_checks=%0d coherence_checks=%0d",
        programs,completed,reset_epochs,events,pairs,straddles,predictions,predictor_checks,coherence_checks),UVM_LOW)
    endfunction
  endclass

  class cpu07_coverage extends uvm_subscriber #(cpu07_sample);
    `uvm_component_utils(cpu07_coverage)
    covergroup run_cg with function sample(int scenario,bit wide,int mode,bit smp);
      option.per_instance=1;
      workload:coverpoint scenario {bins scenario[]={[0:15]};}
      width:coverpoint wide;
      prediction:coverpoint mode {bins disabled={0};bins bimodal={1};bins gshare={2};}
      harts:coverpoint smp;
    endgroup
    covergroup retire_cg with function sample(int lane,int length,int category,bit trap,bit straddled);
      option.per_instance=1;
      lane:coverpoint lane {bins older={0};bins younger={1};}
      length:coverpoint length {bins compressed={2};bins full={4};}
      operation:coverpoint category {bins class_id[]={[0:11]};}
      fault:coverpoint trap;
      fetch_word_boundary:coverpoint straddled;
    endgroup
    covergroup predictor_cg with function sample(int index,int history,bit hit,bit taken,int depth);
      option.per_instance=1;
      saved_index:coverpoint index {bins index[]={[0:15]};}
      history:coverpoint history {bins history[]={[0:15]};}
      hit:coverpoint hit;
      direction:coverpoint taken;
      ras_depth:coverpoint depth {bins depth[]={[0:8]};}
    endgroup
    covergroup pairing_cg with function sample(int reason);
      option.per_instance=1;
      // The integrated core ties both fault inputs low and resources ready
      // high. Those unit-only outcomes must never appear on this interface.
      reason:coverpoint reason {
        bins reason[]={0,1,4,5,6};
        illegal_bins tied_off[]={2,3,7};
        illegal_bins invalid[]={[8:15]};
      }
    endgroup
    covergroup reset_cg with function sample(bit aborted);
      option.per_instance=1;
      interrupted:coverpoint aborted;
    endgroup
    function new(string name,uvm_component parent);
      super.new(name,parent);run_cg=new;retire_cg=new;predictor_cg=new;pairing_cg=new;reset_cg=new;
    endfunction
    function void write(cpu07_sample sample);
      int category;
      if(sample.kind==RUN_BEGIN)run_cg.sample(sample.scenario,sample.dual,sample.predict?(sample.gshare?2:1):0,sample.smp);
      if(sample.kind==RUN_END)reset_cg.sample(sample.aborted);
      if(sample.kind==PREDICTOR)begin
        if(sample.candidates[0])begin
          if(!(int'(sample.pair_reason) inside {0,1,4,5,6}))
            `uvm_fatal("CPU07_PAIR_REASON","Unit-only or invalid reason escaped tied-off integration inputs")
          pairing_cg.sample(int'(sample.pair_reason));
        end
        if(sample.accept)predictor_cg.sample(int'(sample.prediction.index),int'(sample.prediction.history),sample.prediction.hit,sample.prediction.taken,int'(sample.after_state.ras_count));
      end
      if(sample.kind==RETIRE)begin
        category=0;
        if(sample.trace.trap)category=11;
        else if(sample.trace.length==2)category=2;
        else case(sample.trace.insn[6:0])
          7'h1b,7'h3b:category=(sample.trace.insn[6:0]==7'h3b&&sample.trace.insn[31:25]==1)?3:1;
          7'h33:category=sample.trace.insn[31:25]==1?3:0;
          7'h03:category=4;7'h23:category=5;7'h63:category=6;7'h6f,7'h67:category=7;
          7'h73:category=sample.trace.insn==32'h10500073 ? 10 : 8;
          7'h0f:category=9;
          default:category=0;
        endcase
        retire_cg.sample(sample.lane,int'(sample.trace.length),category,sample.trace.trap,
          sample.trace.length==4&&sample.trace.pc[2:0]==6);
      end
    endfunction
  endclass

  class cpu07_env extends uvm_env;
    `uvm_component_utils(cpu07_env)
    uvm_sequencer #(cpu07_program) sequencer;
    cpu07_driver driver;
    cpu07_monitor monitor;
    cpu07_scoreboard scoreboard;
    cpu07_coverage coverage;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=new("sequencer",this);driver=cpu07_driver::type_id::create("driver",this);
      monitor=cpu07_monitor::type_id::create("monitor",this);scoreboard=cpu07_scoreboard::type_id::create("scoreboard",this);
      coverage=cpu07_coverage::type_id::create("coverage",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.observed.connect(scoreboard.analysis_export);monitor.observed.connect(coverage.analysis_export);
    endfunction
  endclass

  class cpu07_base_test extends uvm_test;
    `uvm_component_utils(cpu07_base_test)
    cpu07_env env;
    string mode="smoke";
    bit negative;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);super.build_phase(phase);env=cpu07_env::type_id::create("env",this);endfunction
    task run_phase(uvm_phase phase);
      cpu07_sequence sequence0;
      phase.raise_objection(this);sequence0=cpu07_sequence::type_id::create("sequence0");sequence0.mode=mode;
      sequence0.start(env.sequencer);
      #100;
      if(negative)`uvm_fatal("CPU07_MUTATION_MISSED","negative checker experiment was not rejected")
      phase.drop_objection(this);
    endtask
  endclass
  `define CPU07_TEST(NAME,MODE) \
  class NAME extends cpu07_base_test; \
    `uvm_component_utils(NAME) \
    function new(string name,uvm_component parent);super.new(name,parent);mode=MODE;endfunction \
  endclass
  `CPU07_TEST(cpu07_smoke_test,"smoke")
  `CPU07_TEST(cpu07_pairing_test,"pairing")
  `CPU07_TEST(cpu07_prediction_test,"prediction")
  `CPU07_TEST(cpu07_memory_test,"memory")
  `CPU07_TEST(cpu07_fault_test,"fault")
  `CPU07_TEST(cpu07_reset_test,"reset")
  `undef CPU07_TEST
  class cpu07_mutation_test extends cpu07_base_test;
    `uvm_component_utils(cpu07_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);negative=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu07_monitor::type_id::set_type_override(cpu07_lane_corrupt_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
  class cpu07_saved_history_mutation_test extends cpu07_base_test;
    `uvm_component_utils(cpu07_saved_history_mutation_test)
    function new(string name,uvm_component parent);super.new(name,parent);negative=1;endfunction
    function void build_phase(uvm_phase phase);
      cpu07_monitor::type_id::set_type_override(cpu07_history_corrupt_monitor::get_type());super.build_phase(phase);
    endfunction
  endclass
endpackage
