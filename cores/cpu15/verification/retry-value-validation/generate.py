from pathlib import Path
import sys
r=Path('cores/cpu15/rtl/policy_integrated')
q=Path(sys.argv[1]).resolve()
o=Path('cores/cpu15/verification/selective-plan/live-observer')
def one(s,a,b):
 assert s.count(a)==1,a
 return s.replace(a,b,1)
c=one((r/'cpu15_policy_core.sv').read_text(),'module cpu15_policy_core #','module cpu15_validate_retire_core #')
c=one(c,'  cpu15_policy_backend #','  cpu15_validate_retire_backend #')
(q/'cpu15_validate_retire_core.sv').write_text(c)
b=one((r/'cpu15_policy_backend.sv').read_text(),'module cpu15_policy_backend #','module cpu15_validate_retire_backend #')
a="  always_comb begin : durable_write_ownership"
b=one(b,a,'''  logic [63:0] validation_token,validation_pc,precheck_value;
  logic validation_active,validation_write;
  always_ff @(posedge clk_i)begin
    if(!rst_ni||flush_i)begin
      validation_active<=0;validation_token<=0;validation_pc<=0;precheck_value<=0;
    end else if(value_prediction_debug_o.replay_accepted&&value_prediction_debug_o.replay_reason==2'd1)begin
      validation_active<=1;validation_token<=value_replay_token;validation_pc<=value_replay_pc;
      precheck_value<=value_prediction_debug_o.predicted_value;
    end else if(validation_write)validation_active<=0;
  end
'''+a)
a="    for(int p=0;p<2;p++)begin\n      delivery_write[p]='0;"
b=one(b,a,"    validation_write=0;\n"+a)
a="        delivery_write[p].cluster=queue_q[i].cluster;delivery_write[p].value=durable_result_o[p].value;"
b=one(b,a,a+'''
        if(validation_active&&queue_q[i].token>validation_token&&queue_q[i].uop.pc==validation_pc&&
           durable_result_o[p].mem_valid&&!durable_result_o[p].mem_write&&durable_result_o[p].value!=precheck_value)begin
          validation_write=1;
`ifdef CPU15_RETIRE_INVALID_VALUE_NEGATIVE
          // Verification-only precise fault: bypass the validated data choice
          // at the actual durable PRF write. Not a perturbation of the oracle.
          delivery_write[p].value=precheck_value;
`endif
        end''')
(q/'cpu15_validate_retire_backend.sv').write_text(b)
t=(o/'cpu15_selective_live_tb.sv').read_text().replace('cpu15_selective_live_tb','cpu15_validate_retire_tb').replace('cpu15_policy_core #','cpu15_validate_retire_core #')
t=t.replace('CPU15_SELECTIVE_LIVE_','CPU15_VALIDATE_RETIRE_')
t=one(t,'  bit duplicate_accepted,branch_seen,final_quiet;','''  bit duplicate_accepted,branch_seen,final_quiet;
  bit correct_durable_result_seen;''')
t=one(t,'    load_sent=0;load_returned=0;','    correct_durable_result_seen=0;\n    load_sent=0;load_returned=0;')
a='    if(observed.replay_accepted)begin'
t=one(t,a,'''    if(dut.backend.validation_write)begin
      bit matched;
      matched=0;
      for(int p=0;p<2;p++)if(dut.backend.delivery_write[p].valid&&
        dut.backend.delivery_write[p].token>current_prediction.token&&
        dut.backend.durable_result_o[p].mem_valid&&
        dut.backend.durable_result_o[p].value==64'd9)begin
        matched=1;
        $display("CPU15_VALIDATE_RETIRE_DURABLE old=%0d fresh=%0d validated=%0d written=%0d",
          current_prediction.token,dut.backend.delivery_write[p].token,
          dut.backend.durable_result_o[p].value,dut.backend.delivery_write[p].value);
      end
      check(branch_seen&&matched,"CPU15_VALIDATE_RETIRE_PHYSICAL_RETRY","test did not see a fresh validated durable load");
      correct_durable_result_seen=1;
    end
'''+a)
t=one(t,'    check(model.x[5]==','    check(correct_durable_result_seen,"CPU15_VALIDATE_RETIRE_REQUIRED","no fresh durable retry for validation control");\n    check(model.x[5]==')
(q/'cpu15_validate_retire_tb.sv').write_text(t)
subs={'cpu15_policy_core.sv':'cpu15_validate_retire_core.sv','cpu15_policy_backend.sv':'cpu15_validate_retire_backend.sv'}
paths=[]
for p in (o/'sources.f').read_text().splitlines()[:-1]:
 n=Path(p).name
 if n in subs:paths.append(str((q/subs[n]).resolve()))
 elif n=='cpu15_selective_replay_plan.sv':paths.append(str(Path(p).resolve()))
 else:paths.append(p)
(q/'sources.f').write_text('\n'.join(paths+[str((q/'cpu15_validate_retire_tb.sv').resolve())])+'\n')
