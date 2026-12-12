from pathlib import Path
import subprocess, sys
here=Path(__file__).resolve().parent
d=Path(sys.argv[1]).resolve()
d.mkdir(parents=True,exist_ok=True)
s=d/'source-variants'
s.mkdir(exist_ok=True)
g=s
subprocess.check_call([sys.executable,str(here.parent/'selective-plan/live-execute/generate-variant.py'),str(s)])
subprocess.check_call([sys.executable,str(here.parent/'warm-lifetime/generate.py'),'cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv',str(s/'cpu15_lifetime_guard.sv')])
def once(text,a,b):
 assert text.count(a)==1,a
 return text.replace(a,b,1)
core=(s/'cpu15_selective_policy_core.sv').read_text()
core=core.replace('cpu15_selective_policy_core','cpu15_policy_core').replace('cpu15_selective_policy_backend','cpu15_policy_backend')
core=once(core,'cpu15_runahead_guard #','cpu15_policy_warm_epoch_guard #')
guard=(g/'cpu15_lifetime_guard.sv').read_text().replace('cpu15_lifetime_guard','cpu15_policy_warm_epoch_guard')
guard=once(guard,'MAX_TAGS=65536,SLOTS=4,\n  EPOCH_BITS=64,parameter bit UNSAFE_WRAP=0','MAX_TAGS=65536,SLOTS=4')
guard=once(guard,"64'hffffffffffffffff >> (64-EPOCH_BITS)","64'hffffffffffffffff")
guard=once(guard,'warm_resets_o==LAST_EPOCH&&!UNSAFE_WRAP','warm_resets_o==LAST_EPOCH')
guard=once(guard,"warm_resets_o==LAST_EPOCH?64'd0:warm_resets_o+1","warm_resets_o+1")
guard=once(guard,'&&EPOCH_BITS>=1&&EPOCH_BITS<=64','')
# Embed private policy-only helper modules so the existing qualified source
# lists still resolve the same top; leave the old common helpers untouched.
def inline(smod):
 return '/* verilator lint_off DECLFILENAME */\n'+smod.rstrip()+'\n/* verilator lint_on DECLFILENAME */\n'
(d/'cpu15_policy_core.sv').write_text(core.rstrip()+'\n\n'+inline(guard))
b=(s/'cpu15_selective_policy_backend.sv').read_text()
b=b.replace('cpu15_selective_policy_backend','cpu15_policy_backend').replace('cpu15_selective_prediction_control','cpu15_policy_prediction_control')
b=b.replace('cpu15_selective_operand_fabric','cpu15_policy_repair_operand_fabric').replace('cpu15_selective_replay_plan','cpu15_policy_repair_plan')
f=(s/'cpu15_selective_operand_fabric.sv').read_text().replace('cpu15_selective_operand_fabric','cpu15_policy_repair_operand_fabric')
plan=Path('cores/cpu15/verification/selective-plan/cpu15_selective_replay_plan.sv').read_text().replace('cpu15_selective_replay_plan','cpu15_policy_repair_plan')
(d/'cpu15_policy_backend.sv').write_text(b.rstrip()+'\n\n'+inline(f)+'\n'+inline(plan))
ctl=(s/'cpu15_selective_prediction_control.sv').read_text().replace('cpu15_selective_prediction_control','cpu15_policy_prediction_control')
(d/'cpu15_policy_prediction_control.sv').write_text(ctl)

for mode,original,oldcore in (
 ('reissue',here.parent/'selective-plan/live-execute/cpu15_selective_execute_tb.sv','cpu15_selective_policy_core'),
 ('fallback',here.parent/'selective-plan/execution-deltas/fallback-timer/cpu15_selective_fallback_timer_tb.sv','cpu15_selective_policy_core'),
):
    original=original.resolve()
    old=original.stem
    src=original.read_text().replace(old,f'cpu15_default_{mode}_tb').replace(oldcore,'cpu15_policy_core')
    (d/f'cpu15_default_{mode}_tb.sv').write_text(src)
