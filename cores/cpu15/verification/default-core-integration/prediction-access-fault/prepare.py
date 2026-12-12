"""Add a true persistent memory access fault to the exact CPU15 retirement oracle."""
from pathlib import Path
from hashlib import sha256
import sys
b,d=[Path(x).resolve() for x in sys.argv[1:]]
src=b/'cpu15_policy_trigger_tb.sv';s=src.read_text()
assert sha256(src.read_bytes()).hexdigest()=='f7a4efac6a52b45ae5277302174b9314be26818cc3adc7bffae0a9622dd0913c'
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_policy_trigger_tb #(', 'module cpu15_prediction_access_fault_tb #(')
e('  int seed=1,case_id,trace_index,completed_cases;', '''  bit fault_rearmed;
  int actual_access_faults,precise_traps;
  logic[63:0] fault_trap_token,fault_replay_cycle,fault_trap_cycle;
  int seed=1,case_id,trace_index,completed_cases;''')
e('      transport_owners[key].returned=1;','''      transport_owners[key].returned=1;
      if(runahead_response.class_id==0&&response.error)begin
        check(source_updated&&runahead_response.request.kind==MEM_READ&&
          !runahead_response.request.instruction&&runahead_response.request.addr==DATA,
          "CPU15_PRED_FAULT_SOURCE","unexpected error outside the real targeted data transaction");
        actual_access_faults++;
      end''')
e('        recover_pc==LOAD_PC&&prediction_debug.replay_reason==1,"CPU15_TRIGGER_PREDICTION_REPLAY"',
  '        recover_pc==LOAD_PC&&prediction_debug.replay_reason==3&&prediction_debug.actual_fault&&!prediction_debug.trained,"CPU15_TRIGGER_PREDICTION_REPLAY"')
e('      prediction_replayed=1;prediction_replays++;coverage.note_prediction(2);',
  '      prediction_replayed=1;fault_replay_cycle=case_cycles;prediction_replays++;coverage.note_prediction(2);')
e('''        check(retired[n].pc==finish_pc&&retired[n].cause==3,"CPU15_TRIGGER_FINAL_TRAP","unexpected architectural trap");done=1;''',
  '''        check(retired[n].pc==LOAD_PC&&retired[n].cause==5&&retired[n].tval==DATA&&!retired[n].interrupt_taken,
          "CPU15_PRED_FAULT_PRECISE","fault did not retire on the exact independent load-access boundary");
        if(value_prediction_enable)check(prediction_replayed&&token>prediction_token&&owners[prediction_token].killed,
          "CPU15_PRED_FAULT_FRESH_OWNER","a guessed or canceled owner raised the architectural access fault");
        fault_trap_token=token;fault_trap_cycle=case_cycles;precise_traps++;done=1;''')
e('''          check(memory.fabric.ev.new_word==9,"CPU15_TRIGGER_SOURCE_UPDATE","real prediction-source store did not change7 to9");source_updated=1;''',
  '''          check(memory.fabric.ev.new_word==9,"CPU15_TRIGGER_SOURCE_UPDATE","real prediction-source store did not change7 to9");
          source_updated=1;
          // Independent architectural error model and real provider injection.
          memory.fabric.fail_address=DATA;memory.fabric.fail_write=0;memory.fabric.injection_armed=1;''')
e('      error_text=model.check(retired[n]);check(error_text=="","CPU15_TRIGGER_ARCHITECTURE",error_text);',
  '''      error_text=model.check(retired[n]);check(error_text=="","CPU15_TRIGGER_ARCHITECTURE",error_text);
      // The committed store which installed nine was itself successful.
      if(source_updated&&retired[n].mem_valid&&retired[n].mem_write&&retired[n].mem_addr==DATA)
        model.memory.errors[DATA]=1;''')
e('    if(source_updated&&!held_prediction_done)begin',
  '''    if(value_prediction_enable&&prediction_replayed&&!fault_rearmed)begin
      check(actual_access_faults==1,"CPU15_PRED_FAULT_REARM","retry fault was not armed after the actual initial timed fault");
      memory.fabric.injection_armed=1;fault_rearmed=1;
    end
    if(source_updated&&!held_prediction_done)begin''')
e('    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;',
  '''    actual_access_faults=0;precise_traps=0;fault_trap_token=0;fault_replay_cycle=0;fault_trap_cycle=0;fault_rearmed=0;
    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;''')
a=s.index('    check(case_records==61&&case_stores==11')
z=s.index('    else check(!prediction_seen',a)
s=s[:a]+'''    check(precise_traps==1&&case_records>20&&authorized_stores.num()==0&&
      actual_access_faults==(value_prediction_enable?2:1)&&memory.fabric.model_word(DATA)==9,
      "CPU15_PRED_FAULT_INVENTORY","fault run omitted real error, exact trap or checked preceding committed memory");
    if(value_prediction_enable)check(prediction_seen&&prediction_early&&prediction_replayed&&fault_rearmed&&
      fault_trap_cycle>fault_replay_cycle&&case_records==64'(baseline_trace.size()),
      "CPU15_PRED_FAULT_REPLAY","genuine early consumer, precise replay/fault, or baseline length missing");
'''+s[z:]
e('    coverage.note_case(which);completed_cases++;',
  '''    $display("CPU15_PRED_FAULT_CASE case=%0d provider_errors=%0d traps=%0d discarded=%0d fault_token=%0d replay_cycle=%0d trap_cycle=%0d records=%0d stores=%0d",
      which,actual_access_faults,precise_traps,prediction_token,fault_trap_token,fault_replay_cycle,fault_trap_cycle,case_records,case_stores);
    coverage.note_case(which);completed_cases++;''')
e('''    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_TRIGGER_COVERAGE","an independently checked functional bin was not observed");''',
  '''    for(int which=0;which<2;which++)run_case(which);
    check(!failed&&completed_cases==2,"CPU15_PRED_FAULT_CASES","missing independent disabled control or enabled fault");''')
new=d/'cpu15_prediction_access_fault_tb.sv';new.write_text(s)
fs=(b/'sources.f').read_text().splitlines()
(d/'sources.f').write_text('\n'.join(fs[:-1]+[str(new)])+'\n')
