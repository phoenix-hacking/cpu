"""Add a distinct retirement-training observation on exact production CPU15."""
from pathlib import Path
from hashlib import sha256
import sys
root,b,d=[Path(x).resolve() for x in sys.argv[1:]]
p=b/'cpu15_policy_trigger_tb.sv';s=p.read_text()
assert sha256(p.read_bytes()).hexdigest()=='f7a4efac6a52b45ae5277302174b9314be26818cc3adc7bffae0a9622dd0913c'
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_policy_trigger_tb','module cpu15_squash_training_four_tb')
e('  int seed=1,case_id,trace_index,completed_cases;','''  bit train_fresh_seen;
  int seed=1,case_id,trace_index,completed_cases;''')
e('    longint unsigned token;\n    owner_key_t key;','''    longint unsigned token;
    value_prediction_debug_t training_sample;
    owner_key_t key;''')
e('    cycles++;case_cycles++;time_value++;model.tick(time_value,12\'b0);','''    training_sample=prediction_debug;
    cycles++;case_cycles++;time_value++;model.tick(time_value,12'b0);''')
e('    if(prediction_debug.replay_accepted)begin','''    if(training_sample.trained&&prediction_seen&&training_sample.train_token==prediction_token)
      check(0,"CPU15_EXACT_TRAIN_KILLED","discarded load trained before fresh retirement");
    if(prediction_debug.replay_accepted)begin
      $display("CPU15_EXACT_TRAIN_DISCARDED case=%0d token=%0d cycle=%0d",case_id,prediction_token,case_cycles);''')
e('''        prediction_retry=1;coverage.note_prediction(3);''','''        if(!prediction_retry)begin
          check(training_sample.trained&&training_sample.train_token==token&&
            training_sample.train_pc==LOAD_PC&&training_sample.train_value==9,
            "CPU15_EXACT_TRAIN_FRESH","fresh corrected load did not train on its checked retirement edge");
          train_fresh_seen=1;
          $display("CPU15_EXACT_TRAIN_FRESH_OBS case=%0d old=%0d fresh=%0d value=9 cycle=%0d",
            case_id,prediction_token,token,case_cycles);
        end
        prediction_retry=1;coverage.note_prediction(3);''')
e('    matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;',
  '    train_fresh_seen=0;matrix_offer=0;matrix_wait_start=0;matrix_physical_cycle=0;matrix_notification_cycle=0;')
e('if(value_prediction_enable)check(prediction_seen&&prediction_early&&prediction_replayed&&prediction_retry,',
  'if(value_prediction_enable)check(prediction_seen&&prediction_early&&prediction_replayed&&prediction_retry&&train_fresh_seen,')
e('''    for(int which=0;which<CASES;which++)run_case(which);
    check(!failed&&completed_cases==CASES&&coverage.hits()==REQUIRED_POINTS,
      "CPU15_TRIGGER_COVERAGE","an independently checked functional bin was not observed");''',
  '''    for(int which=0;which<2;which++)run_case(which);
    check(!failed&&completed_cases==2,"CPU15_EXACT_TRAIN_CASES","missing disabled and natural prediction controls");''')
p=d/'cpu15_squash_training_four_tb.sv';p.write_text(s)
files=(b/'sources.f').read_text().splitlines()[:-1]+[str(p)]
(d/'sources.f').write_text('\n'.join(files)+'\n')
# Single-source deliberate checker control, with healthy input left unchanged.
f='cores/cpu15/rtl/policy_integrated/cpu15_policy_prediction_control.sv'
src=(root/f).read_text()
def r(a,b):
 global src
 assert src.count(a)==1,a
 src=src.replace(a,b,1)
r('''  assign training_valid=training_i.valid&&
    (!active_q||training_i.token!=owner_q.token||tracker_train_valid);''',
  '''  wire fault_training=tracker_replay_ready&&replay_reason==2'd1&&!actual_fault_q;
  assign training_valid=fault_training||(training_i.valid&&
    (!active_q||training_i.token!=owner_q.token||tracker_train_valid));''')
r('''.train_valid_i(training_valid),.train_committed_i(training_i.valid),
    .train_value_valid_i(training_i.valid),.train_order_valid_i(training_i.valid),
    .train_squashed_i(1'b0),.train_pc_i(training_i.pc),.train_domain_i(domain_i),
    .train_value_i(training_i.value),''','''.train_valid_i(training_valid),.train_committed_i(fault_training||training_i.valid),
    .train_value_valid_i(fault_training||training_i.valid),.train_order_valid_i(fault_training||training_i.valid),
    .train_squashed_i(1'b0),.train_pc_i(fault_training?pc_q:training_i.pc),.train_domain_i(domain_i),
    .train_value_i(fault_training?actual_q:training_i.value),''')
r('debug_o.train_token=training_i.token;debug_o.train_pc=training_i.pc;debug_o.train_value=training_i.value;',
  'debug_o.train_token=fault_training?owner_q.token:training_i.token;debug_o.train_pc=fault_training?pc_q:training_i.pc;debug_o.train_value=fault_training?actual_q:training_i.value;')
mut=d/Path(f).name;mut.write_text(src)
assert files.count(f)==1
(d/'mutant.f').write_text('\n'.join(str(mut) if x==f else x for x in files)+'\n')
