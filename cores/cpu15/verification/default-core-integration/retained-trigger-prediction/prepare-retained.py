"""Directed V008 retained physical trigger drainage before restored prediction."""
from pathlib import Path
from hashlib import sha256
import sys
parent,out=[Path(x).resolve() for x in sys.argv[1:]]
p=parent/'cpu15_cache_pollution_tb.sv'
assert sha256(p.read_bytes()).hexdigest()=='42cf7960dc7244a36df9fd4c9cb8f34b339787b190a96eb27bdd5702f194063e'
s=p.read_text()
def e(old,new):
 global s
 if s.count(old)!=1:raise ValueError(old)
 s=s.replace(old,new,1)
e('module cpu15_cache_pollution_tb #(', 'module cpu15_retained_trigger_prediction_tb #(')
e('  int victim_lower, wrong_path_lower;', '''  int victim_lower, wrong_path_lower, retired_roots, post_drain_prediction, wrong_validation, fresh_replay, blocked_fetch_cycles;
  logic retained_seen, restored_original;
  logic [15:0] retained_id;
  logic [63:0] retained_token, original_transport_token, fresh_token, admission_cycle, physical_return_cycle;''')
a=s.index('    if(workload==4)begin'); b=s.index('    if(workload==3)begin',a)
s=s[:a]+'''    if(workload==4)begin
      for(int n=0;n<4;n++)begin
        emit(ref_i(n==3?9:7,0,0,13),pc);
        emit(sd(0,13,10),pc);emit(32'h0ff0000f,pc); // independent memory data change
        emit(ref_jump(int'(LOAD_PC-pc),1),pc);
      end
      emit(sd(1536,7,10),pc);finish_pc=pc;emit(32'h00100073,pc);
      body=LOAD_PC;
      emit(ld(0,10,5),body);
      emit(32'h00029463,body); // bne x5,x0,+8
      emit(32'h00100073,body); // unreachable architecturally, stops poisoned exploration
      emit(ref_r(0,5,7,0,7),body); // actual arithmetic consumer
      emit(32'h00008067,body);return;
    end
'''+s[b:]
e("      item='0;item.admission_cycle=cycles;predicted[key]=item;predictions++;",'''      item='0;item.admission_cycle=cycles;predicted[key]=item;predictions++;
      if(retained_seen&&restored_original)begin
        check(!barrier&&physical_return_cycle>0&&cycles>physical_return_cycle&&retained_token!=0&&prediction_debug.owner.token!=retained_token&&
          prediction_debug.pc==LOAD_PC&&prediction_debug.predicted_value==7,
          "CPU15_RETAINED_TRIGGER_PREDICTION","new trained prediction did not bind a distinct restored owner after original trigger drainage");
        fresh_token=prediction_debug.owner.token;post_drain_prediction++;admission_cycle=cycles;
      end''')
e('      if(prediction_debug.actual_match)matched_values++;else mismatches++;', '''      if(prediction_debug.actual_match)matched_values++;else mismatches++;
      if(post_drain_prediction!=0&&prediction_debug.owner.token==fresh_token)begin
        check(!prediction_debug.actual_match&&prediction_debug.actual_value==9&&cycles>admission_cycle,
          "CPU15_RETAINED_TRIGGER_ACTUAL_VALIDATION","fresh load validated before retained response drained or used stale value");
        wrong_validation++;
      end''')
e('    if(prediction_debug.replay_accepted)begin', '''    if(prediction_debug.replay_accepted)begin
      if(variant==3&&prediction_debug.owner.token==fresh_token&&post_drain_prediction!=0)fresh_replay++;''')
e('    if(runahead_debug.entry)begin entries++;check(!checkpoint_live,"CPU15_EVAL_CHECKPOINT","nested checkpoint");end', '''    if(runahead_debug.entry)begin
      entries++;check(!checkpoint_live,"CPU15_EVAL_CHECKPOINT","nested checkpoint");
      check(retained_seen&&physical_owner.exists(int'(retained_id))&&runahead_debug.pc==LOAD_PC&&runahead_debug.address==DATA&&
        runahead_debug.owner.token!=0,"CPU15_RETAINED_TRIGGER_ENTRY_OWNER","entry does not bind the original architectural root");
      retained_token=runahead_debug.owner.token;
    end''')
e('      checkpoint_live=0;restores++;', '''      if(variant==3)begin
        check(retained_seen&&physical_owner.exists(int'(retained_id))&&physical_return_cycle==0,
          "CPU15_RETAINED_TRIGGER_RESTORE","original physical trigger did not outlive restoration");
        restored_original=1;
      end
      checkpoint_live=0;restores++;''')
a=s.index('        if(!request.instruction&&request.addr==DATA)begin')
b=s.index('      end\n    end\n    if(rsp_valid',a)
s=s[:a]+'''        if(!request.instruction&&request.addr==DATA&&retired_roots==3&&!retained_seen)begin
          check(runahead_send.class_id==0,"CPU15_RETAINED_TRIGGER_REQUEST","invalid original root owner class");
          retained_seen=1;retained_id=request.id;
          original_transport_token=runahead_send.owner.parent.token;
          held_until=cycles+900;
        end
'''+s[b:]
e("      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;",'''      if(retained_seen&&physical_return_cycle==0&&response.id==retained_id)begin
        check(response.rdata==9,"CPU15_RETAINED_TRIGGER_RESPONSE","provider did not return actual new word");
        physical_return_cycle=cycles;
      end
      latency=cycles-physical_start[int'(response.id)];physical_latency+=latency;''')
e('          if(retired[n].pc==LOAD_PC)begin root_load_residence+=latency;root_loads++;end', '''          if(retired[n].pc==LOAD_PC)begin root_load_residence+=latency;root_loads++;retired_roots++;end''')
e('    hold_trigger=cycles<held_until;commit_ready=1;', '''    hold_trigger=cycles<held_until;commit_ready=1;
    external_runahead=variant==3&&retired_roots==3&&!restored_original;
    value_prediction_enable=variant==3&&(retired_roots<3||restored_original);''')
e('workload=workload_id;variant=variant_id;value_prediction_enable=variant[0];external_runahead=variant[1];',
  'workload=workload_id;variant=variant_id;value_prediction_enable=variant==3;external_runahead=0;')
e('physical_writes=0;victim_lower=0;wrong_path_lower=0;', '''physical_writes=0;victim_lower=0;wrong_path_lower=0;
    retired_roots=0;post_drain_prediction=0;wrong_validation=0;fresh_replay=0;blocked_fetch_cycles=0;retained_seen=0;restored_original=0;
    retained_id=0;retained_token=0;original_transport_token=0;fresh_token=0;admission_cycle=0;physical_return_cycle=0;''')
e('    if(!external_runahead)check(entries==0&&prefetches==0&&pseudos==0,','    if(variant==0)check(entries==0&&prefetches==0&&pseudos==0,')
a=s.index('    $display("CPU15_POLLUTION_OBS '); b=s.index('    completed_cases++;',a)
s=s[:a]+'''    $display("CPU15_RETAINED_TRIGGER_OBS variant=%0d roots=%0d restored=%0d blocked=%0d post_drain_predictions=%0d wrong_validations=%0d replays=%0d admission=%0d retained_return=%0d original_arch_token=%0d transport_token=%0d fresh_token=%0d",
      variant,retired_roots,restored_original,blocked_fetch_cycles,post_drain_prediction,wrong_validation,fresh_replay,admission_cycle,physical_return_cycle,retained_token,original_transport_token,fresh_token);
    check(retired_roots==4&&retained_seen&&physical_return_cycle!=0,
      "CPU15_RETAINED_TRIGGER_STIMULUS","missing root retirement and real terminal return");
    if(variant==3)check(entries==1&&restores==1&&restored_original&&blocked_fetch_cycles>100&&post_drain_prediction==1&&wrong_validation==1&&fresh_replay==1&&
      0<physical_return_cycle&&physical_return_cycle<admission_cycle,
      "CPU15_RETAINED_TRIGGER_COVERAGE","missing ordered drain, distinct new prediction, wrong-value rejection or replay");
'''+s[b:]
e('for(int v=0;v<4;v++)run_case(4,v);','run_case(4,0);run_case(4,3);')
e('    barrier=runahead_debug.active||runahead_debug.entry;', """    barrier=runahead_debug.active||runahead_debug.entry;
    if(variant==3&&restored_original&&physical_return_cycle==0)begin
      check(!dut.ra_head.valid&&!prediction_debug.admitted&&physical_owner.exists(int'(retained_id)),
        "CPU15_RETAINED_TRIGGER_SLOT","restart allocated a fresh head before the sole ordinary response drained");
      blocked_fetch_cycles++;
    end
    if(variant==3&&(prediction_debug.trained||prediction_debug.admitted||runahead_debug.restore||
      (restored_original&&physical_return_cycle==0&&cycles%25==0)))
      $display("CPU15_RETAINED_TRIGGER_DIAG cycle=%0d enabled=%0d restore=%0d head=%h mem_cand=%0d hit=%0d eligible=%0d train=%0d admit=%0d confidence=%0d",
        cycles,value_prediction_enable,runahead_debug.restore,dut.ra_head.pc,dut.value_prediction_candidate.valid,
        prediction_debug.lookup_hit,prediction_debug.prediction_eligible,prediction_debug.trained,prediction_debug.admitted,prediction_debug.confidence);""")
e('completed_cases==4','completed_cases==2')
out.mkdir(exist_ok=True)
new=out/'cpu15_retained_trigger_prediction_tb.sv';new.write_text(s)
files=(parent/'sources.f').read_text().splitlines()
(out/'sources.f').write_text('\n'.join(files[:-1]+[str(new)])+'\n')
