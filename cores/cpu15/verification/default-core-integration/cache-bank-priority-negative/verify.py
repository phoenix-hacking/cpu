"""Check the actual full-core same-bank suppression failure, not just exit status."""
from pathlib import Path
import json,re,sys
p=Path(sys.argv[1]);raw=(p/'seed-1.log').read_text();rc=int((p/'seed-1.exit').read_text())
assert rc in (1,134) and 'CPU15_EVAL_PASS' not in raw
assert len(re.findall(r'^CPU15_EVAL_BEGIN seed=1 width=6 ',raw,re.M))==1
rows=[{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',l)} for l in re.findall(r'^CPU15_BANK_COLLISION_OBS (.+)$',raw,re.M)]
assert [r['variant'] for r in rows]==[0,1,2]
for c in rows[:2]:assert c['accepted']==c['rejects']==c['reject_overlap']==c['wrong_path']==0
assert rows[2]['accepted']==1 and rows[2]['rejects']==0 and rows[2]['root_return']>0
assert re.findall(r'^CPU15_EVAL_CASE workload=4 variant=(\d+) ',raw,re.M)==['0','1']
errors=[l for l in raw.splitlines() if '%Fatal:' in l or '%Error:' in l]
assert len(errors)==2
m=re.fullmatch(r'\[(\d+)\] %Fatal: cpu15_cache_bank_collision_tb\.sv:(\d+): Assertion failed in [^:]+: CPU15_BANK_COLLISION_EXPOSURE workload=4 variant=2 cycle=(\d+) expected same-bank suppression on buffered prefetch following ordinary physical return',errors[0])
assert m and errors[1].endswith('cpu15_cache_bank_collision_tb.sv:'+m[2]+': Verilog $stop')
print(json.dumps({'width':6,'seed':1,'negative_exit':rc,'checker':'CPU15_BANK_COLLISION_EXPOSURE','cycle':int(m[3]),'tick':int(m[1]),'observed':rows},indent=2))
