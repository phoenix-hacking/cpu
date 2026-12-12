"""Only the true equal-value coherence checker can accept this negative."""
from pathlib import Path
import json,re,sys
d=Path(sys.argv[1]);x=(d/'seed-1.log').read_text();rc=int((d/'seed-1.exit').read_text())
assert rc in (1,134) and 'CPU15_POLICY_PROBES_PASS' not in x
assert len(re.findall(r'^CPU15_POLICY_PROBES_BEGIN seed=1 width=4$',x,re.M))==1
assert [int(n) for n in re.findall(r'^CPU15_W2_CASE case=(\d+) ',x,re.M)]==list(range(4))
errors=[l for l in x.splitlines() if '%Error:' in l or '%Fatal:' in l]
assert len(errors)==2
m=re.fullmatch(r'\[(\d+)\] %Fatal: (?:cores/cpu15/verification/policy-uvm/)?cpu15_policy_probes_tb\.sv:(\d+): Assertion failed in [^:]+: CPU15_W2_ORDER_COMMIT_GATE case=4 cycle=(\d+) real coherent revocation was not acknowledged before simultaneous commit eligibility',errors[0])
assert m,errors[0]
assert errors[1]=='%Error: cores/cpu15/verification/policy-uvm/cpu15_policy_probes_tb.sv:'+m[2]+': Verilog $stop'
print(json.dumps({'width':4,'seed':1,'exit':rc,'case':4,'checker':'CPU15_W2_ORDER_COMMIT_GATE',
  'tick':int(m[1]),'line':int(m[2]),'cycle':int(m[3])},indent=2))
