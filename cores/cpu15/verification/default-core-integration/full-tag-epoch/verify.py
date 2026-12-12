"""Check one full exhaustion/ACK/warm campaign and its actual release-gate mutation."""
import json,re,sys
from pathlib import Path
base=Path(sys.argv[1])
a=(base/'healthy/run.log').read_text(); b=(base/'mutant/run.log').read_text()
ra=int((base/'healthy/run.exit').read_text()); rb=int((base/'mutant/run.exit').read_text())
assert ra==0 and rb in (1,134) and not re.search(r'%Fatal|%Error|Aborting',a)
assert 'CPU15_FULL_TAG_EPOCH_PASS' not in b
rows=re.findall(r'^CPU15_FULL_TAG_EPOCH_PASS (.+)$',a,re.M); assert len(rows)==1
fields={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',rows[0])}
assert fields==dict(unique=65536,zero_latency=65533,delayed=3,stale=1,recycled=1,warm=1,reset_edges=2,checks=262164)
errors=[l for l in b.splitlines() if '%Fatal:' in l or '%Error:' in l]
assert len(errors)==2
m=re.fullmatch(r'\[(\d+)\] %Fatal: (?:[^ ]*/)?cpu15_full_tag_epoch_tb\.sv:25: Assertion failed in cpu15_full_tag_epoch_tb\.ck: CPU15_FULL_TAG_ACK_HOLD check=262154',errors[0])
assert m,errors
assert errors[1].startswith("%Error: ") and errors[1].endswith("cpu15_full_tag_epoch_tb.sv:25: Verilog $stop")
print(json.dumps({'healthy':fields,'negative':{'checker':'CPU15_FULL_TAG_ACK_HOLD','exit':rb,'tick':int(m[1])}},indent=2))
