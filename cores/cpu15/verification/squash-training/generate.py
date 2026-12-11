from pathlib import Path
import sys
r=Path('cores/cpu15/rtl/policy_integrated')
q=Path(sys.argv[1]).resolve()
o=Path('cores/cpu15/verification/selective-plan/live-observer')
def one(s,a,b):
 assert s.count(a)==1,a
 return s.replace(a,b,1)
core=one((r/'cpu15_policy_core.sv').read_text(),'module cpu15_policy_core #','module cpu15_train_check_core #')
core=one(core,'  cpu15_policy_backend #','  cpu15_train_check_backend #')
(q/'cpu15_train_check_core.sv').write_text(core)
b=one((r/'cpu15_policy_backend.sv').read_text(),'module cpu15_policy_backend #','module cpu15_train_check_backend #')
b=one(b,'  cpu15_policy_prediction_control #','  cpu15_train_check_control #')
(q/'cpu15_train_check_backend.sv').write_text(b)
s=one((r/'cpu15_policy_prediction_control.sv').read_text(),'module cpu15_policy_prediction_control #','module cpu15_train_check_control #')
s=one(s,'  assign training_valid=training_i.valid&&\n    (!active_q||training_i.token!=owner_q.token||tracker_train_valid);','''  logic fault_train;
`ifdef CPU15_TRAIN_ON_SQUASH_NEGATIVE
  // Deliberate verifier mutant: train on the real killed owner using its
  // actual load data, even though it did not reach retirement.
  assign fault_train=tracker_replay_ready&&replay_reason==2'd1&&!actual_fault_q;
`else
  assign fault_train=1'b0;
`endif
  assign training_valid=fault_train||(training_i.valid&&
    (!active_q||training_i.token!=owner_q.token||tracker_train_valid));''')
s=one(s,'''    .train_valid_i(training_valid),.train_committed_i(training_i.valid),
    .train_value_valid_i(training_i.valid),.train_order_valid_i(training_i.valid),
    .train_squashed_i(1'b0),.train_pc_i(training_i.pc),.train_domain_i(domain_i),
    .train_value_i(training_i.value),.train_accepted_o(predictor_train_accepted),''','''    .train_valid_i(training_valid),.train_committed_i(fault_train||training_i.valid),
    .train_value_valid_i(fault_train||training_i.valid),.train_order_valid_i(fault_train||training_i.valid),
    .train_squashed_i(1'b0),.train_pc_i(fault_train?pc_q:training_i.pc),.train_domain_i(domain_i),
    .train_value_i(fault_train?actual_q:training_i.value),.train_accepted_o(predictor_train_accepted),''')
s=one(s,'    debug_o.train_token=training_i.token;debug_o.train_pc=training_i.pc;debug_o.train_value=training_i.value;',
 '''    debug_o.train_token=fault_train?owner_q.token:training_i.token;
    debug_o.train_pc=fault_train?pc_q:training_i.pc;debug_o.train_value=fault_train?actual_q:training_i.value;''')
(q/'cpu15_train_check_control.sv').write_text(s)
t=(o/'cpu15_selective_live_tb.sv').read_text().replace('cpu15_selective_live_tb','cpu15_train_check_tb').replace('cpu15_policy_core #','cpu15_train_check_core #')
t=t.replace('CPU15_SELECTIVE_LIVE_','CPU15_TRAIN_CHECK_')
t=one(t,'  bit duplicate_accepted,branch_seen,final_quiet;','''  bit duplicate_accepted,branch_seen,final_quiet;
  logic [63:0] squashed_load_token;
  bit fresh_training_seen;''')
t=one(t,'    load_sent=0;load_returned=0;','    squashed_load_token=0;fresh_training_seen=0;\n    load_sent=0;load_returned=0;')
t=one(t,'    if(observed.replay_accepted)begin','''    if(observed.replay_accepted)begin
      squashed_load_token=current_prediction.token;
      check(!observed.trained||observed.train_token!=squashed_load_token,
        "CPU15_TRAIN_CHECK_SQUASHED_TRAINED","real wrong-value replay trained the killed load owner before retirement");
      $display("CPU15_TRAIN_CHECK_KILLED token=%0d pc=%h",squashed_load_token,LOAD_PC);''')
t=one(t,'      difference=model.check(retired[lane]);','''      if(squashed_load_token!=0&&retired[lane].pc==LOAD_PC&&!fresh_training_seen)begin
        check(retired_token[lane]>squashed_load_token&&retired[lane].rd_data==9&&
          observed.trained&&observed.train_token==retired_token[lane]&&observed.train_pc==LOAD_PC&&observed.train_value==9,
          "CPU15_TRAIN_CHECK_FRESH_OWNER","fresh load did not train exactly at matched retirement");
        fresh_training_seen=1;
        $display("CPU15_TRAIN_CHECK_TRAINED old_token=%0d fresh_token=%0d value=9",
          squashed_load_token,retired_token[lane]);
      end
      difference=model.check(retired[lane]);''')
t=one(t,'    check(model.x[5]==','    check(fresh_training_seen,"CPU15_TRAIN_CHECK_REQUIRED","fresh matched training did not occur");\n    check(model.x[5]==')
(q/'cpu15_train_check_tb.sv').write_text(t)
subs={
  'cpu15_policy_core.sv':'cpu15_train_check_core.sv',
  'cpu15_policy_backend.sv':'cpu15_train_check_backend.sv',
  'cpu15_policy_prediction_control.sv':'cpu15_train_check_control.sv'}
lines=[]
for p in (o/'sources.f').read_text().splitlines()[:-1]:
 name=Path(p).name
 if name in subs:lines.append(str((q/subs[name]).resolve()))
 elif name=='cpu15_selective_replay_plan.sv':lines.append(str(Path(p).resolve()))
 else:lines.append(p)
(q/'sources.f').write_text('\n'.join(lines+[str((q/'cpu15_train_check_tb.sv').resolve())])+'\n')
