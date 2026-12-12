"""Keep the independent IRQ checker and add the declared delayed controls."""
from hashlib import sha256
from pathlib import Path
import subprocess,sys
repo,out=[Path(a).resolve() for a in sys.argv[1:]]
parent=repo/'cores/cpu15/verification/policy-trigger-irq/prepare.py'
assert sha256(parent.read_bytes()).hexdigest()=='0852e46b174bf2b980c998eea982e1c0c23cf7f2b9044596e9ca92bceadf6821'
out.mkdir(exist_ok=True,parents=True)
base=out/'irq-base'
subprocess.run([sys.executable,str(parent),str(base)],cwd=repo,check=True)
src=base/'cpu15_policy_trigger_irq_tb.sv'
s=src.read_text()
def e(a,b):
 global s
 assert s.count(a)==1,a
 s=s.replace(a,b,1)
e('for(int which=8;which<12;which++)run_case(which);','for(int which=8;which<16;which++)run_case(which);')
e('check(!failed&&completed_cases==4,','check(!failed&&completed_cases==8,')
p=out/src.name;p.write_text(s)
(out/'sources.f').write_text('\n'.join((base/'sources.f').read_text().splitlines()[:-1]+[str(p)])+'\n')
