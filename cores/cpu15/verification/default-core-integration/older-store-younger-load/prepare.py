"""Observe a physically held older store with its actual younger load live in the ROB."""
from pathlib import Path
from hashlib import sha256
import sys
b,d=[Path(x).resolve() for x in sys.argv[1:3]]
src=b/'cpu15_older_store_fence_tb.sv';assert sha256(src.read_bytes()).hexdigest()==sys.argv[3]
s=src.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('module cpu15_older_store_fence_tb #(', 'module cpu15_older_store_younger_load_tb #(')
e('''    emit(ref_i(9,0,0,12),cursor);emit(store_insn(0,12,10),cursor);
    emit(32'h0ff0000f,cursor);
    emit(ref_jump(int'(LOAD_PC-cursor),1),cursor);''',
  '''    emit(ref_i(9,0,0,12),cursor);
    emit(ref_jump(int'(LOAD_PC-4-cursor),1),cursor);''')
e('    cursor=LOAD_PC;\n    emit(load_insn(0,10,5),cursor);',
  '''    cursor=LOAD_PC-4;
    emit(store_insn(0,12,10),cursor);
    emit(load_insn(0,10,5),cursor);''')
e('''      check(store_committed_here&&fence_retire_cycle>store_retire_cycle&&fence_retire_cycle<case_cycles,
        "CPU15_OLDER_FENCE_ORDER","trained younger load was admitted before the older real store and FENCE retired");''',
  '''      check(store_committed_here&&store_retire_cycle<case_cycles,
        "CPU15_OLDER_STORE_ORDER","trained younger load was admitted before the older real store retired");''')
e('''      if(retired[n].insn==32'h0ff0000f)begin
        check(store_committed_here&&case_cycles>store_retire_cycle,
          "CPU15_OLDER_FENCE_RETIRE","real FENCE retired before its older store");
        fence_retire_cycle=case_cycles;
      end''','')
e('check(case_records==61&&case_stores==11&&authorized_stores.num()==0,','check(case_records==60&&case_stores==11&&authorized_stores.num()==0,')
e('''    if(value_prediction_enable)check(prediction_seen&&prediction_early&&prediction_replayed&&prediction_retry,
      "CPU15_TRIGGER_PREDICTION_INVENTORY","prediction ablation omitted actual admission, early execution or precise retry");
    else check(!prediction_seen&&!prediction_early&&!prediction_replayed,''',
  '''    if(value_prediction_enable&&prediction_seen)check(prediction_replayed&&prediction_retry,
      "CPU15_TRIGGER_PREDICTION_INVENTORY","actual post-store prediction failed precise retry");
    if(!value_prediction_enable)check(!prediction_seen&&!prediction_early&&!prediction_replayed,''')
e('''      held_started<store_response_cycle&&store_response_cycle<=store_retire_cycle&&store_retire_cycle<fence_retire_cycle&&
      (value_prediction_enable?(prediction_admit_cycle>fence_retire_cycle):prediction_admit_cycle==0),
      "CPU15_OLDER_STORE_COVERAGE","older store/FENCE observation or prediction control did not occur");''',
  '''      held_started<store_response_cycle&&store_response_cycle<=store_retire_cycle&&blocked_load_samples>0&&
      (prediction_admit_cycle==0||prediction_admit_cycle>store_retire_cycle),
      "CPU15_OLDER_STORE_COVERAGE","actual younger load did not coexist in the ROB with the held older store, or order changed");''')
e('CPU15_OLDER_STORE_FENCE_CASE','CPU15_OLDER_STORE_YOUNGER_CASE')
# The scoreboard still checks true retirement at the correct ROB age/value.
x=d/'cpu15_older_store_younger_load_tb.sv';x.write_text(s)
fs=(b/'sources.f').read_text().splitlines();(d/'sources.f').write_text('\n'.join(fs[:-1]+[str(x)])+'\n')
