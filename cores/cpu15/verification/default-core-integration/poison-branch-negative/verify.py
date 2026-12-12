"""Require the specific independent native pseudo-control branch checker."""
from pathlib import Path
import json,re,sys
p=Path(sys.argv[1]);x=(p/'seed-1.log').read_text();rc=int((p/'seed-1.exit').read_text())
assert rc in (1,134) and 'CPU15_TRIGGER_PASS' not in x
assert len(re.findall(r'^CPU15_TRIGGER_BEGIN seed=1 width=6$',x,re.M))==1
assert [int(n) for n in re.findall(r'^CPU15_TRIGGER_CASE case=(\d+) ',x,re.M)]==[0,1]
errors=[l for l in x.splitlines() if '%Error:' in l or '%Fatal:' in l]
assert len(errors)==2
m=re.fullmatch(r'\[(\d+)\] %Fatal: cpu15_policy_trigger_tb\.sv:(\d+): Assertion failed in [^:]+: CPU15_TRIGGER_PSEUDO_CONTROL case=2 cycle=(\d+) pseudo control flow differs from independent RV64 decode',errors[0])
assert m,errors
assert errors[1].startswith('%Error: ') and errors[1].endswith('/cpu15_policy_trigger_tb.sv:'+m[2]+': Verilog $stop'),errors[1]
print(json.dumps({'width':6,'seed':1,'exit':rc,'case':2,'checker':'CPU15_TRIGGER_PSEUDO_CONTROL',
                  'tick':int(m[1]),'line':int(m[2]),'cycle':int(m[3])},indent=2))
