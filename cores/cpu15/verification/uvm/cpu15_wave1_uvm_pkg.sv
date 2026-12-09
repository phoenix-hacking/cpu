`timescale 1ns/1ps
package cpu15_wave1_uvm_pkg;
  import uvm_pkg::*;
  import cpu15_wave1_types_pkg::*;
  `include "uvm_macros.svh"

  class cpu15_command extends uvm_sequence_item;
    `uvm_object_utils(cpu15_command)
    stimulus_t s;
    function new(string name="cpu15_command"); super.new(name); endfunction
  endclass
  class cpu15_observation extends uvm_sequence_item;
    `uvm_object_utils(cpu15_observation)
    stimulus_t s;
    observation_t o;
    function new(string name="cpu15_observation"); super.new(name); endfunction
  endclass
  class cpu15_driver extends uvm_driver#(cpu15_command);
    `uvm_component_utils(cpu15_driver)
    virtual cpu15_wave1_if vif;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu15_wave1_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_W1_NO_VIF","missing driver interface")
    endfunction
    task run_phase(uvm_phase phase);
      cpu15_command item;
      forever begin
        seq_item_port.get_next_item(item);
        @(negedge vif.clk); vif.drive=item.s;
        @(posedge vif.clk); #1; seq_item_port.item_done();
      end
    endtask
  endclass
  class cpu15_monitor extends uvm_component;
    `uvm_component_utils(cpu15_monitor)
    virtual cpu15_wave1_if vif;
    uvm_analysis_port#(cpu15_observation) observed;
    function new(string name,uvm_component parent);
      super.new(name,parent); observed=new("observed",this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if(!uvm_config_db#(virtual cpu15_wave1_if)::get(this,"","vif",vif))
        `uvm_fatal("CPU15_W1_NO_VIF","missing monitor interface")
    endfunction
    task run_phase(uvm_phase phase);
      cpu15_observation item;
      forever begin
        // The driver changes inputs only at the falling edge. The monitor
        // copies public pre-edge values before nonblocking RTL state updates.
        @(posedge vif.clk);
        item=cpu15_observation::type_id::create("edge");
        item.s=vif.drive; item.o=vif.observed; observed.write(item);
      end
    endtask
  endclass

  // UVM termination may schedule $finish and return to the current caller.
  // A failed check must therefore leave write/check_phase itself, not merely
  // return from a reporting helper and execute another check on the same edge.
  `define CPU15_W1_CHECK(GOOD, ID, DETAIL) \
    begin \
      if(failed) return; \
      checks++; \
      if((GOOD) !== 1'b1)begin \
        failed=1; \
        `uvm_fatal(ID,$sformatf("cycle=%0d %s",cycles,DETAIL)) \
        return; \
      end \
    end

  class cpu15_scoreboard extends uvm_subscriber#(cpu15_observation);
    `uvm_component_utils(cpu15_scoreboard)
    typedef struct packed {
      bit valid; bit[63:0] pc,value; bit[15:0] domain; int unsigned confidence;
    } history_t;
    typedef struct packed {
      owner_t owner; age_t age; bit[63:0] pc,prediction,actual; bit[15:0] domain;
      bit value_seen,fault,order_seen,legal; int arrival;
    } pending_t;
    history_t history[PRED_ENTRIES];
    // This model uses an age-ordered queue, not DUT allocation slots or any
    // internal DUT ready bit, index, counter, valid bit or state enumeration.
    pending_t owners[$];
    bit replay_pending,replay_new,after_drain,failed;
    owner_t restart_owner,failed_owner;
    age_t restart_age;
    bit[63:0] restart_pc;
    int replay_reason,replay_arrival,replay_choice;
    longint unsigned checks,cycles,allocations,commits,predictor_updates,replays;
    longint unsigned stale_values,stale_orders,linked_updates,store_blocks;
    bit p_event_hit[14],p_gate_hit[8],confidence_hit[4],index_hit[PRED_ENTRIES];
    bit t_event_hit[21],outcome_hit[4][3],reset_hit[5][2],path_hit[2];
    bit choice_hit[5],stale_field_hit[8][2],tag_bit_hit[80];

    covergroup predictor_events_cg with function sample(int event_kind);
      event_seen: coverpoint event_kind {bins events[]={[0:13]}; illegal_bins invalid=default;}
    endgroup
    covergroup predictor_gates_cg with function sample(int gate_kind);
      rejected_gate: coverpoint gate_kind {bins gates[]={[0:7]}; illegal_bins invalid=default;}
    endgroup
    covergroup confidence_cg with function sample(int confidence);
      actual_confidence: coverpoint confidence {bins levels[]={[0:3]}; illegal_bins invalid=default;}
    endgroup
    covergroup predictor_indices_cg with function sample(int entry_index);
      accepted_index: coverpoint entry_index {bins entries[]={[0:PRED_ENTRIES-1]}; illegal_bins invalid=default;}
    endgroup
    covergroup tracker_events_cg with function sample(int event_kind);
      event_seen: coverpoint event_kind {bins events[]={[0:20]}; illegal_bins invalid=default;}
    endgroup
    covergroup outcomes_cg with function sample(int outcome,int arrival);
      accepted_outcome: coverpoint outcome {bins legal_commit={0};bins mismatch={1};bins ordering={2};bins fault={3};illegal_bins invalid=default;}
      actual_arrival: coverpoint arrival {bins value_first={0};bins order_first={1};bins same_edge={2};illegal_bins invalid=default;}
      outcome_arrival: cross accepted_outcome,actual_arrival;
    endgroup
    covergroup reset_states_cg with function sample(int state_kind,int action);
      occupied_state: coverpoint state_kind {bins empty={0};bins awaiting_value={1};bins awaiting_order={2};bins validated={3};bins replay={4};illegal_bins invalid=default;}
      accepted_action: coverpoint action {bins reset={0};bins flush={1};illegal_bins invalid=default;}
      state_action: cross occupied_state,accepted_action;
    endgroup
    covergroup training_paths_cg with function sample(int path_kind);
      committed_path: coverpoint path_kind {bins direct={0};bins tracker_commit={1};illegal_bins invalid=default;}
    endgroup
    covergroup recovery_choice_cg with function sample(int choice);
      observed_choice: coverpoint choice {bins single_failure={0};bins older_value={1};bins older_order={2};bins equal_age_order={3};bins equal_age_fault={4};illegal_bins invalid=default;}
    endgroup
    covergroup stale_fields_cg with function sample(int region,int response_kind);
      full_identity_region: coverpoint region {bins regions[]={[0:7]};illegal_bins invalid=default;}
      accepted_response: coverpoint response_kind {bins value={0};bins order={1};illegal_bins invalid=default;}
      field_response: cross full_identity_region,accepted_response;
    endgroup
    covergroup predictor_tag_bits_cg with function sample(int bit_index);
      rejected_tag_bit: coverpoint bit_index {bins bits[]={[0:79]};illegal_bins invalid=default;}
    endgroup

    function new(string name,uvm_component parent);
      super.new(name,parent);
      predictor_events_cg=new();predictor_gates_cg=new();confidence_cg=new();predictor_indices_cg=new();
      tracker_events_cg=new();outcomes_cg=new();reset_states_cg=new();training_paths_cg=new();
      recovery_choice_cg=new();stale_fields_cg=new();predictor_tag_bits_cg=new();
    endfunction
    function void p_event(int n); p_event_hit[n]=1;predictor_events_cg.sample(n);endfunction
    function void p_gate(int n); p_gate_hit[n]=1;predictor_gates_cg.sample(n);endfunction
    function void t_event(int n); t_event_hit[n]=1;tracker_events_cg.sample(n);endfunction
    function void outcome_event(int n,int a);
      outcome_hit[n][a]=1;outcomes_cg.sample(n,a);
    endfunction
    function int history_index(bit[63:0] pc,bit[15:0] domain);
      int index_value,width_value,mask;
      // Fold complete chunks arithmetically; RTL folds individual bits.
      if(PRED_ENTRIES==1)return 0;
      width_value=$clog2(PRED_ENTRIES);mask=PRED_ENTRIES-1;index_value=0;
      for(int off=0;off<64;off+=width_value)index_value^=int'((pc>>off)&64'(mask));
      for(int off=0;off<16;off+=width_value)index_value^=int'((16'(domain)>>off)&16'(mask));
      return index_value;
    endfunction
    function int owner_index(owner_t owner);
      foreach(owners[i])if(owners[i].owner==owner)return i;
      return -1;
    endfunction
    function int control_state();
      if(replay_pending)return 4;
      if(owners.size()==0)return 0;
      if(!owners[0].value_seen)return 1;
      if(!owners[0].order_seen||!owners[0].legal)return 2;
      return 3;
    endfunction

    function void write(cpu15_observation t);
      stimulus_t s;
      observation_t o;
      pending_t entry,train_entry;
      history_t old_history;
      int vi,oi,ci,ai,fail_index,fail_reason,old_state,pi,li;
      owner_t delta_owner;
      bit active,va,vr,oa,orr,can_allocate,can_commit,can_store,failure,commit_fire,alloc_fire;
      bit train_valid,train_committed,train_actual,train_order,train_squashed,train_allowed;
      bit[63:0] train_pc,train_value,expected_prediction;
      bit[15:0] train_domain;
      bit expected_hit,expected_eligible;
      int expected_confidence;
      if(failed)return;
      s=t.s;o=t.o;cycles++;train_entry='0;
      old_state=control_state();
      if(!s.rst_n)begin
        reset_hit[old_state][0]=1;reset_states_cg.sample(old_state,0);t_event(18);
        owners.delete();replay_pending=0;replay_new=0;after_drain=1;
      end
      vi=owner_index(s.value_owner);oi=owner_index(s.order_owner);
      ci=owner_index(s.commit_owner);ai=owner_index(s.alloc_owner);
      active=s.rst_n&&!s.t_flush&&!replay_pending;
      va=0;vr=0;oa=0;orr=0;
      if(active&&s.value_valid)begin
        if(vi>=0)begin va=!owners[vi].value_seen;vr=owners[vi].value_seen;end
        else vr=1;
      end
      if(active&&s.order_valid)begin
        if(oi>=0)begin oa=!owners[oi].order_seen||(owners[oi].legal&&!s.order_ok);orr=!oa;end
        else orr=1;
      end
      failure=0;fail_index=-1;fail_reason=0;
      if(va)if(s.value_fault||s.value_data!=owners[vi].prediction)begin
        failure=1;fail_index=vi;fail_reason=s.value_fault?3:1;
      end
      if(oa&&!s.order_ok)begin
        if(!failure)begin failure=1;fail_index=oi;fail_reason=2;end
        else if(owners[oi].age<owners[fail_index].age||
               (owners[oi].age==owners[fail_index].age&&fail_reason==1))begin fail_index=oi;fail_reason=2;end
      end
      can_allocate=active&&!failure&&owners.size()<TRACK_ENTRIES&&ai<0;
      foreach(owners[i])if(s.alloc_age<=owners[i].age)can_allocate=0;
      can_commit=0;
      if(active&&!failure&&ci==0&&owners.size()>0)
        can_commit=owners[0].value_seen&&!owners[0].fault&&owners[0].order_seen&&owners[0].legal&&
                   owners[0].actual==owners[0].prediction;
      can_store=active&&!failure;
      foreach(owners[i])if(owners[i].age<=s.store_age)can_store=0;
      if(s.alloc_valid&&can_allocate&&s.alloc_age<=s.store_age)can_store=0;
      commit_fire=s.commit_valid&&can_commit;alloc_fire=s.alloc_valid&&can_allocate;
      if(commit_fire)train_entry=owners[0];

      `CPU15_W1_CHECK(o.live_count===COUNT_W'(owners.size()),"CPU15_W1_LIVE_SET","live count differs from accepted external tuple queue");
      `CPU15_W1_CHECK(o.value_ready===active&&o.order_ready===active,"CPU15_W1_RESPONSE_READY","transport readiness crossed reset/flush/replay barrier");
      `CPU15_W1_CHECK(o.value_accepted===va&&o.value_rejected===vr,
              vi<0?"CPU15_W1_OWNER_MATCH":"CPU15_W1_VALUE_EVENT","actual completion was accepted/rejected for the wrong complete owner");
      `CPU15_W1_CHECK(o.order_accepted===oa&&o.order_rejected===orr,"CPU15_W1_ORDER_EVENT","order verdict was accepted/rejected for wrong lifetime or duplicate");
      `CPU15_W1_CHECK(o.alloc_ready===can_allocate,"CPU15_W1_ALLOCATION","capacity, duplicate identity, age monotonicity or failure barrier violated");
      `CPU15_W1_CHECK(o.commit_ready===can_commit,"CPU15_W1_VALIDATION_GATE","retirement requires oldest owner plus stored actual value and legal order");
      `CPU15_W1_CHECK(o.store_allow===can_store,"CPU15_W1_STORE_BARRIER","speculation store barrier did not match older live predictions");
      `CPU15_W1_CHECK(o.train_valid===commit_fire,"CPU15_W1_COMMIT_TRAIN","training occurred without true validated commit");
      if(commit_fire)begin
        `CPU15_W1_CHECK(o.train_owner===train_entry.owner&&o.train_pc===train_entry.pc&&o.train_domain===train_entry.domain&&
                o.train_value===train_entry.actual,"CPU15_W1_TRAIN_IDENTITY","training packet changed committed owner/domain/actual data");
      end
      `CPU15_W1_CHECK(o.replay_valid===(replay_pending&&s.rst_n&&!s.t_flush),"CPU15_W1_REPLAY_VALID","replay request was lost or invented");
      if(o.replay_valid)begin
        `CPU15_W1_CHECK(o.replay_restart_owner===restart_owner&&o.replay_restart_age===restart_age&&o.replay_restart_pc===restart_pc&&
                o.replay_failed_owner===failed_owner&&o.replay_reason===2'(replay_reason),
                "CPU15_W1_REPLAY_IDENTITY","held replay changed oldest checkpoint or failed identity/reason");
        if(replay_new)begin
          `CPU15_W1_CHECK(replay_arrival>=0&&replay_arrival<3,"CPU15_W1_MODEL_ARRIVAL","missing externally accepted response order");
          t_event(11+replay_reason);outcome_event(replay_reason,replay_arrival);
          choice_hit[replay_choice]=1;recovery_choice_cg.sample(replay_choice);replay_new=0;replays++;
        end
        if(!s.replay_ready)t_event(15);
        else t_event(16);
      end

      // Derive predictor training from the independently expected commit, not
      // from the DUT's train-valid output; that output was checked above.
      train_valid=s.link_train?commit_fire:s.p_train;
      train_committed=s.link_train?1:s.p_committed;
      train_actual=s.link_train?1:s.p_actual;
      train_order=s.link_train?1:s.p_order;
      train_squashed=s.link_train?0:s.p_squashed;
      train_pc=s.link_train?train_entry.pc:s.p_train_pc;
      train_domain=s.link_train?train_entry.domain:s.p_train_domain;
      train_value=s.link_train?train_entry.actual:s.p_value;
      train_allowed=s.rst_n&&s.p_enable&&train_valid&&train_committed&&train_actual&&train_order&&!train_squashed&&
                    !s.p_flush_all&&!(s.p_flush_domain&&s.p_flush_domain_id==train_domain);
      li=history_index(s.p_lookup_pc,s.p_lookup_domain);pi=history_index(train_pc,train_domain);
      expected_hit=s.rst_n&&s.p_enable&&s.p_lookup&&!s.p_flush_all&&
                   !(s.p_flush_domain&&s.p_flush_domain_id==s.p_lookup_domain)&&
                   history[li].valid&&history[li].pc==s.p_lookup_pc&&history[li].domain==s.p_lookup_domain;
      expected_confidence=expected_hit?int'(history[li].confidence):0;
      expected_eligible=expected_hit&&expected_confidence>=THRESHOLD;
      expected_prediction=expected_eligible?history[li].value:0;
      `CPU15_W1_CHECK(o.p_hit===expected_hit,"CPU15_W1_LOOKUP_TAG","lookup did not compare full PC/domain or respect controls");
      `CPU15_W1_CHECK(o.p_confidence===2'(expected_confidence),"CPU15_W1_CONFIDENCE","confidence differs from independently committed observation history");
      `CPU15_W1_CHECK(o.p_predict===expected_eligible&&o.p_value===expected_prediction,"CPU15_W1_PREDICTION","prediction eligibility or value is incorrect");
      `CPU15_W1_CHECK(o.p_train_accepted===train_allowed,"CPU15_W1_TRAIN_GATE","squashed, uncommitted, invalid, disabled or flushed training was accepted");
      if(!s.rst_n)p_event(0);
      if(s.rst_n&&!s.p_enable)p_event(11);
      if(s.rst_n&&s.p_flush_all)p_event(12);
      if(s.rst_n&&s.p_flush_domain)p_event(13);
      if(s.rst_n&&s.p_enable&&s.p_lookup&&!s.p_flush_all&&
         !(s.p_flush_domain&&s.p_flush_domain_id==s.p_lookup_domain))begin
        if(o.p_hit)begin
          confidence_hit[int'(o.p_confidence)]=1;confidence_cg.sample(int'(o.p_confidence));
          if(o.p_predict)p_event(9);else p_event(10);
        end else begin
          p_event(1);
          if(history[li].valid)begin
            if(history[li].domain==s.p_lookup_domain)for(int b=0;b<64;b++)
              if(history[li].pc[b]!=s.p_lookup_pc[b])begin tag_bit_hit[b]=1;predictor_tag_bits_cg.sample(b);end
            if(history[li].pc==s.p_lookup_pc)for(int b=0;b<16;b++)
              if(history[li].domain[b]!=s.p_lookup_domain[b])begin tag_bit_hit[64+b]=1;predictor_tag_bits_cg.sample(64+b);end
          end
        end
      end
      if(train_valid&&!train_allowed)begin
        p_event(8);
        if(!s.p_enable)p_gate(0);if(!train_committed)p_gate(1);if(!train_actual)p_gate(2);if(!train_order)p_gate(3);
        if(train_squashed)p_gate(4);if(s.p_flush_all)p_gate(5);
        if(s.p_flush_domain&&s.p_flush_domain_id==train_domain)p_gate(6);if(!s.rst_n)p_gate(7);
      end
      old_history=history[pi];
      if(!s.rst_n||s.p_flush_all)begin
        foreach(history[i])history[i]='0;
      end else begin
        if(s.p_flush_domain)foreach(history[i])if(history[i].domain==s.p_flush_domain_id)history[i].valid=0;
        if(train_allowed)begin
          predictor_updates++;index_hit[pi]=1;predictor_indices_cg.sample(pi);
          path_hit[int'(s.link_train)]=1;training_paths_cg.sample(int'(s.link_train));if(s.link_train)linked_updates++;
          if(!old_history.valid)p_event(2);
          else if(old_history.pc!=train_pc)p_event(6);
          else if(old_history.domain!=train_domain)p_event(7);
          else if(old_history.value!=train_value)p_event(5);
          else if(old_history.confidence==3)p_event(4);
          else p_event(3);
          history[pi].valid=1;history[pi].pc=train_pc;history[pi].domain=train_domain;history[pi].value=train_value;
          if(old_history.valid&&old_history.pc==train_pc&&old_history.domain==train_domain&&old_history.value==train_value)
            history[pi].confidence=old_history.confidence<3?old_history.confidence+1:3;
          else history[pi].confidence=0;
        end
      end

      if(s.rst_n)begin
        if(o.store_allow)t_event(10);else begin t_event(11);store_blocks++;end
        if(s.commit_valid&&!o.commit_ready)t_event(9);
        if(s.alloc_valid&&!o.alloc_ready&&active&&!failure)begin
          if(owners.size()==TRACK_ENTRIES)t_event(1);
          else if(ai>=0)t_event(2);
          else t_event(3);
        end
      end
      if(s.rst_n&&s.t_flush)begin
        reset_hit[old_state][1]=1;reset_states_cg.sample(old_state,1);t_event(17);
        owners.delete();replay_pending=0;replay_new=0;after_drain=1;
      end else if(s.rst_n&&replay_pending)begin
        if(s.replay_ready)begin owners.delete();replay_pending=0;replay_new=0;after_drain=1;end
      end else if(active)begin
        if(va)begin
          t_event(4);owners[vi].actual=s.value_data;owners[vi].value_seen=1;owners[vi].fault=s.value_fault;
          if(owners[vi].arrival<0)owners[vi].arrival=oa&&oi==vi?2:0;
        end
        if(vr)begin
          t_event(5);stale_values++;
          foreach(owners[i])begin
            delta_owner=owners[i].owner^s.value_owner;
            if($countones(delta_owner)==1)for(int b=0;b<128;b++)if(delta_owner[b])begin
              stale_field_hit[b/16][0]=1;stale_fields_cg.sample(b/16,0);
            end
          end
        end
        if(oa)begin
          t_event(6);owners[oi].order_seen=1;owners[oi].legal=s.order_ok;
          if(owners[oi].arrival<0)owners[oi].arrival=va&&vi==oi?2:1;
        end
        if(orr)begin
          t_event(7);stale_orders++;
          foreach(owners[i])begin
            delta_owner=owners[i].owner^s.order_owner;
            if($countones(delta_owner)==1)for(int b=0;b<128;b++)if(delta_owner[b])begin
              stale_field_hit[b/16][1]=1;stale_fields_cg.sample(b/16,1);
            end
          end
        end
        if(failure)begin
          replay_pending=1;replay_new=1;restart_owner=owners[0].owner;restart_age=owners[0].age;restart_pc=owners[0].pc;
          failed_owner=owners[fail_index].owner;replay_reason=fail_reason;replay_arrival=owners[fail_index].arrival;
          replay_choice=0;
          if(va&&oa&&!s.order_ok&&(s.value_fault||s.value_data!=owners[vi].prediction))begin
            if(vi==oi)replay_choice=s.value_fault?4:3;
            else replay_choice=fail_index==vi?1:2;
          end
          if(s.commit_valid||s.alloc_valid)t_event(19);
        end
        if(commit_fire)begin
          `CPU15_W1_CHECK(owners[0].arrival>=0&&owners[0].arrival<3,"CPU15_W1_MODEL_ARRIVAL","missing externally accepted response order");
          t_event(8);outcome_event(0,owners[0].arrival);entry=owners.pop_front();commits++;
        end
        if(alloc_fire)begin
          entry='0;entry.owner=s.alloc_owner;entry.age=s.alloc_age;entry.pc=s.alloc_pc;entry.domain=s.alloc_domain;
          entry.prediction=s.prediction;entry.arrival=-1;owners.push_back(entry);allocations++;t_event(0);
          if(after_drain)begin t_event(20);after_drain=0;end
        end
      end
    endfunction

    function void check_phase(uvm_phase phase);
      int hits,defined_points;
      if(failed)return;
      super.check_phase(phase);
      `CPU15_W1_CHECK(owners.size()==0&&!replay_pending,"CPU15_W1_DRAIN","test ended with unretired prediction or replay");
      `CPU15_W1_CHECK(cycles>500&&checks>5000&&allocations>50&&commits>20&&predictor_updates>50&&
              replays>=9&&linked_updates>=4&&stale_values>=8&&stale_orders>=2&&store_blocks>10,
              "CPU15_W1_NONVACUOUS","insufficient actual accepted and independently checked work");
      hits=0;defined_points=0;
      foreach(p_event_hit[i])begin defined_points++;hits+=int'(p_event_hit[i]);`CPU15_W1_CHECK(p_event_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing predictor event %0d",i));end
      foreach(p_gate_hit[i])begin defined_points++;hits+=int'(p_gate_hit[i]);`CPU15_W1_CHECK(p_gate_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing predictor gate %0d",i));end
      foreach(confidence_hit[i])begin defined_points++;hits+=int'(confidence_hit[i]);`CPU15_W1_CHECK(confidence_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing confidence %0d",i));end
      foreach(index_hit[i])begin defined_points++;hits+=int'(index_hit[i]);`CPU15_W1_CHECK(index_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing predictor index %0d",i));end
      foreach(t_event_hit[i])begin defined_points++;hits+=int'(t_event_hit[i]);`CPU15_W1_CHECK(t_event_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing tracker event %0d",i));end
      foreach(outcome_hit[i,j])begin defined_points++;hits+=int'(outcome_hit[i][j]);`CPU15_W1_CHECK(outcome_hit[i][j],"CPU15_W1_COVERAGE",$sformatf("missing outcome/arrival %0d/%0d",i,j));end
      foreach(reset_hit[i,j])begin defined_points++;hits+=int'(reset_hit[i][j]);`CPU15_W1_CHECK(reset_hit[i][j],"CPU15_W1_COVERAGE",$sformatf("missing state/action %0d/%0d",i,j));end
      foreach(path_hit[i])begin defined_points++;hits+=int'(path_hit[i]);`CPU15_W1_CHECK(path_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing training path %0d",i));end
      foreach(choice_hit[i])begin defined_points++;hits+=int'(choice_hit[i]);`CPU15_W1_CHECK(choice_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing recovery priority %0d",i));end
      foreach(stale_field_hit[i,j])begin defined_points++;hits+=int'(stale_field_hit[i][j]);`CPU15_W1_CHECK(stale_field_hit[i][j],"CPU15_W1_COVERAGE",$sformatf("missing stale field/response %0d/%0d",i,j));end
      foreach(tag_bit_hit[i])begin defined_points++;hits+=int'(tag_bit_hit[i]);`CPU15_W1_CHECK(tag_bit_hit[i],"CPU15_W1_COVERAGE",$sformatf("missing predictor tag bit %0d",i));end
      $display("CPU15_W1_PASS cycles=%0d checks=%0d transactions=%0d allocations=%0d commits=%0d predictor_updates=%0d replays=%0d stale_values=%0d stale_orders=%0d linked_updates=%0d coverage_hit=%0d coverage_defined=%0d",
               cycles,checks,allocations+commits+predictor_updates,allocations,commits,predictor_updates,replays,stale_values,stale_orders,linked_updates,hits,defined_points);
    endfunction
  endclass

  `undef CPU15_W1_CHECK

  class cpu15_wave1_sequence extends uvm_sequence#(cpu15_command);
    `uvm_object_utils(cpu15_wave1_sequence)
    int unsigned seed=1,random_state=1,serial=1;
    bit link_mode;
    function new(string name="cpu15_wave1_sequence");super.new(name);endfunction
    function int unsigned next_random();
      random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
      return random_state;
    endfunction
    function stimulus_t idle();
      stimulus_t s;
      s='0;s.rst_n=1;s.p_enable=1;s.p_committed=1;s.p_actual=1;s.p_order=1;s.order_ok=1;
      s.p_lookup=1;s.p_lookup_pc=64'h4000;s.p_lookup_domain=16'h55;s.link_train=link_mode;
      s.alloc_age=1;
      return s;
    endfunction
    function owner_t new_owner();
      owner_t o;
      // Full tuple regions remain distinguishable when ROB/PRF low indices
      // are reused. The checker treats all128 identity bits independently.
      o=128'h5a31_9742_ae53_c064_d275_e386_f497_0000|128'(serial);
      serial++;
      return o;
    endfunction
    function int reference_index(bit[63:0] pc,bit[15:0] domain);
      int result_value,w,mask;
      if(PRED_ENTRIES==1)return 0;
      w=$clog2(PRED_ENTRIES);mask=PRED_ENTRIES-1;result_value=0;
      for(int off=0;off<64;off+=w)result_value^=int'((pc>>off)&64'(mask));
      for(int off=0;off<16;off+=w)result_value^=int'((domain>>off)&16'(mask));
      return result_value;
    endfunction
    function bit[63:0] pc_for_index(int target,bit[15:0] domain);
      bit[63:0] pc;
      for(int n=0;n<4096;n++)begin
        pc=64'h8000+64'(2*n);
        if(reference_index(pc,domain)==target)return pc;
      end
      `uvm_fatal("CPU15_W1_SEQUENCE_INDEX","unable to construct required public predictor index")
      return 0;
    endfunction
    task send(stimulus_t s);
      cpu15_command item;
      item=cpu15_command::type_id::create("drive_edge");start_item(item);item.s=s;finish_item(item);
    endtask
    task reset_all();
      stimulus_t s;
      link_mode=0;s=idle();s.rst_n=0;s.p_train=1;
      send(s);send(s);send(idle());
    endtask
    task flush_tracker();
      stimulus_t s;
      s=idle();s.t_flush=1;send(s);send(idle());
    endtask
    task probe(bit[63:0] pc,bit[15:0] domain);
      stimulus_t s;
      s=idle();s.p_lookup_pc=pc;s.p_lookup_domain=domain;send(s);
    endtask
    task train(bit[63:0] pc,bit[15:0] domain,bit[63:0] value_data,int blocked_gate=-1);
      stimulus_t s;
      s=idle();s.p_train=1;s.p_train_pc=pc;s.p_train_domain=domain;s.p_value=value_data;
      s.p_lookup_pc=pc;s.p_lookup_domain=domain;
      case(blocked_gate)
        0:s.p_enable=0;
        1:s.p_committed=0;
        2:s.p_actual=0;
        3:s.p_order=0;
        4:s.p_squashed=1;
        5:s.p_flush_all=1;
        6:begin s.p_flush_domain=1;s.p_flush_domain_id=domain;end
        7:s.rst_n=0;
        default:begin end
      endcase
      send(s);probe(pc,domain);
    endtask
    task allocate(owner_t owner,int age,bit[63:0] predicted=7,bit[63:0] pc=64'h4000,bit[15:0] domain=16'h55);
      stimulus_t s;
      s=idle();s.alloc_valid=1;s.alloc_owner=owner;s.alloc_age=age_t'(age);s.alloc_pc=pc;
      s.alloc_domain=domain;s.prediction=predicted;s.store_age='1;send(s);
    endtask
    task actual(owner_t owner,bit[63:0] data=7,bit fault=0);
      stimulus_t s;
      s=idle();s.value_valid=1;s.value_owner=owner;s.value_data=data;s.value_fault=fault;s.store_age='1;send(s);
    endtask
    task ordering(owner_t owner,bit legal=1);
      stimulus_t s;
      s=idle();s.order_valid=1;s.order_owner=owner;s.order_ok=legal;s.store_age='1;send(s);
    endtask
    task both(owner_t owner,bit[63:0] data=7,bit legal=1,bit fault=0);
      stimulus_t s;
      s=idle();s.value_valid=1;s.value_owner=owner;s.value_data=data;s.value_fault=fault;
      s.order_valid=1;s.order_owner=owner;s.order_ok=legal;s.store_age='1;send(s);
    endtask
    task attempt_commit(owner_t owner);
      stimulus_t s;
      s=idle();s.commit_valid=1;s.commit_owner=owner;s.store_age='1;send(s);
    endtask
    task finish_legal(owner_t owner,bit[63:0] data=7,int arrival=2);
      case(arrival)
        0:begin actual(owner,data);attempt_commit(owner);ordering(owner);end
        1:begin ordering(owner);attempt_commit(owner);actual(owner,data);end
        default:both(owner,data);
      endcase
      attempt_commit(owner);send(idle());
    endtask
    task finish_replay(owner_t held_owner);
      stimulus_t s;
      s=idle();s.value_valid=1;s.value_owner=held_owner;s.value_data=7;
      s.order_valid=1;s.order_owner=held_owner;s.order_ok=1;s.commit_valid=1;s.commit_owner=held_owner;s.store_age='1;
      // Both response payloads remain stable while replay backpressures them.
      repeat(3)send(s);
      s.replay_ready=1;send(s);
      s.replay_ready=0;send(s); // Old responses drain as rejected after ack.
      send(idle());
    endtask

    task predictor_cases();
      stimulus_t s;
      bit[63:0] pc,alias_pc,wrong_pc;
      bit[15:0] domain,alias_domain,wrong_domain;
      int idx_bits;
      reset_all();domain=16'h52a5;pc=64'h8000;idx_bits=PRED_ENTRIES>1?$clog2(PRED_ENTRIES):1;
      probe(pc,domain);
      repeat(6)train(pc,domain,7);
      train(pc,domain,9);repeat(4)train(pc,domain,9);
      for(int gate_kind=0;gate_kind<8;gate_kind++)begin
        repeat(4)train(pc,domain,7);
        train(pc,domain,9,gate_kind);
      end
      repeat(4)train(pc,domain,7);
      // Two-bit XOR-fold collisions isolate full-tag comparison from indexing.
      for(int b=0;b<64;b++)begin
        wrong_pc=pc^(64'b1<<b)^(64'b1<<((b+idx_bits)%64));probe(wrong_pc,domain);
      end
      for(int b=0;b<16;b++)begin
        wrong_domain=domain^(16'b1<<b)^(16'b1<<((b+idx_bits)%16));probe(pc,wrong_domain);
      end
      alias_pc=pc;
      for(int n=1;n<4096;n++)if(alias_pc==pc&&reference_index(pc+64'(2*n),domain)==reference_index(pc,domain))alias_pc=pc+64'(2*n);
      train(alias_pc,domain,11);probe(pc,domain);
      repeat(4)train(pc,domain,7);
      alias_domain=domain^(16'b1|(16'b1<<idx_bits));
      train(pc,alias_domain,13);probe(pc,domain);probe(pc,alias_domain);
      repeat(4)train(pc,domain,7);
      s=idle();s.p_flush_domain=1;s.p_flush_domain_id=domain;s.p_train=1;
      s.p_train_pc=pc;s.p_train_domain=alias_domain;s.p_value=19;s.p_lookup_pc=pc;s.p_lookup_domain=domain;
      send(s);probe(pc,domain);probe(pc,alias_domain);
      for(int entry_index=0;entry_index<PRED_ENTRIES;entry_index++)begin
        pc=pc_for_index(entry_index,16'h1234);
        repeat(5)train(pc,16'h1234,64'h1234567800000000+64'(entry_index));
      end
      // Deterministic seeded input traffic uses only public interface values.
      repeat(512)begin
        s=idle();s.p_lookup_pc=64'h9000+64'(2*(next_random()%64));s.p_lookup_domain=16'(next_random()%16);
        s.p_enable=(next_random()%13)!=0;s.p_train=(next_random()%3)!=0;
        s.p_train_pc=s.p_lookup_pc;s.p_train_domain=s.p_lookup_domain;s.p_value=64'(next_random()%8);
        case(next_random()%23)
          0:s.p_committed=0;1:s.p_actual=0;2:s.p_order=0;3:s.p_squashed=1;
          4:s.p_flush_all=1;
          5:begin s.p_flush_domain=1;s.p_flush_domain_id=16'(next_random()%16);end
          default:begin end
        endcase
        send(s);
      end
    endtask

    task tracker_outcomes();
      owner_t owner;
      for(int outcome_kind=0;outcome_kind<4;outcome_kind++)for(int arrival_kind=0;arrival_kind<3;arrival_kind++)begin
        flush_tracker();owner=new_owner();allocate(owner,1);
        if(outcome_kind==0)finish_legal(owner,7,arrival_kind);
        else begin
          if(arrival_kind==0)begin
            actual(owner,outcome_kind==1?9:7,outcome_kind==3);
            if(outcome_kind==2)ordering(owner,0);
          end else if(arrival_kind==1)begin
            ordering(owner,outcome_kind!=2);
            if(outcome_kind!=2)actual(owner,outcome_kind==1?9:7,outcome_kind==3);
          end else both(owner,outcome_kind==1?9:7,outcome_kind!=2,outcome_kind==3);
          finish_replay(owner);
        end
      end
    endtask

    task tracker_boundaries();
      stimulus_t s;
      owner_t owner,older,younger,next_owner,full_owners[TRACK_ENTRIES],recovery_owners[4];
      flush_tracker();owner=new_owner();allocate(owner,1);
      // Exercise every one-bit full-identity change on BOTH response channels.
      for(int b=0;b<128;b++)begin
        s=idle();s.value_valid=1;s.value_owner=owner^(128'b1<<b);s.value_data=7;
        s.order_valid=1;s.order_owner=s.value_owner;s.order_ok=1;send(s);
      end
      actual(owner);actual(owner);ordering(owner);ordering(owner);
      attempt_commit(owner);attempt_commit(owner);send(idle());

      // A previously legal order observation is revocable before true commit.
      owner=new_owner();allocate(owner,1);both(owner);
      s=idle();s.order_valid=1;s.order_owner=owner;s.order_ok=0;s.commit_valid=1;s.commit_owner=owner;
      s.alloc_valid=1;s.alloc_owner=new_owner();s.alloc_age=2;s.alloc_pc=64'h5000;s.prediction=7;s.store_age='1;
      send(s);finish_replay(owner);

      // A response to a same-edge new allocation is not a completed live owner.
      owner=new_owner();s=idle();s.alloc_valid=1;s.alloc_owner=owner;s.alloc_age=1;s.alloc_pc=64'h4000;
      s.alloc_domain=16'h55;s.prediction=7;s.value_valid=1;s.value_owner=owner;s.value_data=7;
      s.order_valid=1;s.order_owner=owner;s.order_ok=1;s.store_age=1;send(s);
      finish_legal(owner);

      // Capacity pressure, followed by actual completion/retirement and reuse.
      for(int n=0;n<TRACK_ENTRIES;n++)begin full_owners[n]=new_owner();allocate(full_owners[n],n+1);end
      next_owner=new_owner();
      s=idle();s.alloc_valid=1;s.alloc_owner=next_owner;s.alloc_age=age_t'(TRACK_ENTRIES+1);
      s.alloc_pc=64'h6000;s.alloc_domain=16'h55;s.prediction=7;s.store_age='1;send(s);
      s.value_valid=1;s.value_owner=full_owners[0];s.value_data=7;
      s.order_valid=1;s.order_owner=full_owners[0];s.order_ok=1;send(s);
      s.value_valid=0;s.order_valid=0;s.commit_valid=1;s.commit_owner=full_owners[0];send(s);
      s.commit_valid=0;send(s); // Reserved new allocation is accepted after old slot frees.
      for(int n=1;n<TRACK_ENTRIES;n++)finish_legal(full_owners[n]);
      finish_legal(next_owner);

      // Duplicate identities and active-cohort age rollover fail closed.
      owner=new_owner();allocate(owner,1);
      s=idle();s.alloc_valid=1;s.alloc_owner=owner;s.alloc_age=2;s.alloc_pc=64'h4000;s.prediction=7;send(s);
      flush_tracker();owner=new_owner();allocate(owner,(1<<AGE_W)-1);
      s=idle();s.alloc_valid=1;s.alloc_owner=new_owner();s.alloc_age=0;s.alloc_pc=64'h4000;s.prediction=7;send(s);
      flush_tracker();owner=new_owner();allocate(owner,0);finish_legal(owner);

      // Already-validated younger predictions cannot retire before the oldest.
      older=new_owner();younger=new_owner();allocate(older,1,7,64'h7100);allocate(younger,2,7,64'h7200);
      both(younger);attempt_commit(younger);finish_legal(older);attempt_commit(younger);send(idle());

      // Recovery restarts at an older still-live checkpoint even when a
      // younger prediction fails. It never restarts only the failed consumer.
      older=new_owner();younger=new_owner();allocate(older,1,7,64'h7300);allocate(younger,2,17,64'h7400);
      actual(younger,19);finish_replay(younger);

      // The four-entry profiles retain four distinct checkpoint owners when
      // the youngest fails. Validated middle owners still cannot escape the
      // oldest restart or commit on the failure edge.
      if(TRACK_ENTRIES>=4)begin
        for(int n=0;n<4;n++)begin
          recovery_owners[n]=new_owner();allocate(recovery_owners[n],n+1,7,64'h7800+64'(n*256));
        end
        both(recovery_owners[1]);both(recovery_owners[2]);
        s=idle();s.value_valid=1;s.value_owner=recovery_owners[3];s.value_data=9;
        s.commit_valid=1;s.commit_owner=recovery_owners[1];s.store_age='1;
        s.alloc_valid=1;s.alloc_owner=new_owner();s.alloc_age=5;s.alloc_pc=64'h7c00;s.prediction=7;
        send(s);finish_replay(recovery_owners[3]);
      end

      // All simultaneous failure age/tie priorities are observed, not inferred
      // from the requested scenario number.
      for(int choice=1;choice<=4;choice++)begin
        older=new_owner();younger=new_owner();allocate(older,1,7,64'h7500);allocate(younger,2,7,64'h7600);
        s=idle();s.value_valid=1;s.order_valid=1;s.value_data=9;s.order_ok=0;s.store_age='1;
        if(choice==1)begin s.value_owner=older;s.value_fault=1;s.order_owner=younger;end
        if(choice==2)begin s.value_owner=younger;s.value_fault=1;s.order_owner=older;end
        if(choice==3)begin s.value_owner=older;s.order_owner=older;end
        if(choice==4)begin s.value_owner=older;s.order_owner=older;s.value_fault=1;end
        send(s);finish_replay(older);
      end
    endtask

    task tracker_reset_matrix();
      stimulus_t s;
      owner_t owner;
      for(int action=0;action<2;action++)for(int state_kind=0;state_kind<5;state_kind++)begin
        flush_tracker();owner=new_owner();
        if(state_kind>0)allocate(owner,1);
        if(state_kind==2)actual(owner);
        if(state_kind==3)both(owner);
        if(state_kind==4)begin actual(owner,9);send(idle());end
        s=idle();
        if(action==0)s.rst_n=0;else s.t_flush=1;
        // Coincident held or real completion cannot survive a reset/flush.
        s.value_valid=1;s.value_owner=owner;s.value_data=7;s.order_valid=1;s.order_owner=owner;s.order_ok=1;
        s.commit_valid=1;s.commit_owner=owner;s.store_age='1;send(s);
        s.rst_n=1;s.t_flush=0;send(s); // Explicit late pre-reset response drainage.
        send(idle());
      end
    endtask

    task linked_training();
      owner_t owner;
      stimulus_t s;
      reset_all();link_mode=1;
      for(int n=0;n<6;n++)begin
        owner=new_owner();allocate(owner,1,7,64'h4000,16'h55);finish_legal(owner,7,n%3);
      end
      // A wrong speculative value causes recovery and contributes no training.
      owner=new_owner();allocate(owner,1,7,64'h4000,16'h55);actual(owner,9);finish_replay(owner);
      // Correct equality still cannot train until the independent order verdict.
      owner=new_owner();allocate(owner,1,7,64'h4000,16'h55);actual(owner,7);attempt_commit(owner);
      ordering(owner);attempt_commit(owner);send(idle());
      link_mode=0;
      // Nonpredicted normal execution can later train the newly committed value.
      train(64'h4000,16'h55,9);repeat(4)train(64'h4000,16'h55,9);
    endtask

    task seeded_tracker();
      owner_t owner;
      bit[63:0] expected;
      int arrival_kind,outcome_kind;
      for(int n=0;n<64;n++)begin
        owner=new_owner();expected=64'(next_random());arrival_kind=int'(next_random()%3);outcome_kind=int'(next_random()%4);
        allocate(owner,1,expected,64'h9000+64'(n*4),16'(n));
        repeat(next_random()%4)send(idle());
        if(outcome_kind==0)finish_legal(owner,expected,arrival_kind);
        else begin
          if(arrival_kind==0)begin
            actual(owner,outcome_kind==1?expected^64'h100000000:expected,outcome_kind==3);
            if(outcome_kind==2)ordering(owner,0);
          end else if(arrival_kind==1)begin
            ordering(owner,outcome_kind!=2);
            if(outcome_kind!=2)actual(owner,outcome_kind==1?expected^64'h100000000:expected,outcome_kind==3);
          end else both(owner,outcome_kind==1?expected^64'h100000000:expected,outcome_kind!=2,outcome_kind==3);
          finish_replay(owner);
        end
      end
      // The campaign must end naturally drained by its actual commit/replay
      // handshakes. Do not hide an unfinished owner behind a final flush.
      send(idle());
    endtask

    task body();
      if(!$value$plusargs("SEED=%d",seed))seed=1;
      random_state=seed==0?32'h1:seed;
      $display("CPU15_W1_BEGIN seed=%0d predictor_entries=%0d threshold=%0d tracker_entries=%0d age_width=%0d",
               seed,PRED_ENTRIES,THRESHOLD,TRACK_ENTRIES,AGE_W);
      predictor_cases();tracker_outcomes();tracker_boundaries();tracker_reset_matrix();linked_training();seeded_tracker();
      send(idle());
    endtask
  endclass

  class cpu15_wave1_env extends uvm_env;
    `uvm_component_utils(cpu15_wave1_env)
    uvm_sequencer#(cpu15_command) sequencer;
    cpu15_driver driver;
    cpu15_monitor monitor;
    cpu15_scoreboard scoreboard;
    function new(string name,uvm_component parent);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sequencer=uvm_sequencer#(cpu15_command)::type_id::create("sequencer",this);
      driver=cpu15_driver::type_id::create("driver",this);
      monitor=cpu15_monitor::type_id::create("monitor",this);
      scoreboard=cpu15_scoreboard::type_id::create("scoreboard",this);
    endfunction
    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);driver.seq_item_port.connect(sequencer.seq_item_export);
      monitor.observed.connect(scoreboard.analysis_export);
    endfunction
  endclass
  class cpu15_wave1_test extends uvm_test;
    `uvm_component_utils(cpu15_wave1_test)
    cpu15_wave1_env env;
    function new(string name,uvm_component parent=null);super.new(name,parent);endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);env=cpu15_wave1_env::type_id::create("env",this);
    endfunction
    task run_phase(uvm_phase phase);
      cpu15_wave1_sequence sequence_run;
      phase.raise_objection(this);
      sequence_run=cpu15_wave1_sequence::type_id::create("sequence_run");sequence_run.start(env.sequencer);
      #20;phase.drop_objection(this);
    endtask
  endclass
endpackage
