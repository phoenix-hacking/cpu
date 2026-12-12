from pathlib import Path
import subprocess,sys
here=Path(__file__).resolve().parent
out=Path(sys.argv[1]).resolve()
out.mkdir(parents=True,exist_ok=True)
subprocess.check_call([sys.executable,str(here.parent/'selective-plan/live-execute/generate-variant.py'),str(out)])
subprocess.check_call([sys.executable,str(here.parent/'warm-lifetime/generate.py'),'cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv',str(out/'cpu15_lifetime_guard.sv')])
s=(out/'cpu15_selective_policy_core.sv').read_text()
for a,b in [('module cpu15_selective_policy_core #','module cpu15_combined_policy_core #'),
('cpu15_runahead_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2)) guard(',
'cpu15_lifetime_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2),.EPOCH_BITS(1)) guard(')]:
    assert s.count(a)==1,a
    s=s.replace(a,b,1)
(out/'cpu15_combined_policy_core.sv').write_text(s)
