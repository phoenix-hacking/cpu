#!/usr/bin/env python3
"""Actual CPU7 pairing truth-table proof and nonvacuity; not whole-core closure."""
from __future__ import annotations
import argparse,copy,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu07/verification/backlog5/pairing'
PRODUCTION='cores/cpu07/rtl/cpu07_pairing.sv'
TOP='cpu07_backlog5_pairing'
NAMES=['positive','covers','bad-raw','bad-younger-fault','repair']
COVERS=['accepted','missing','older-fault','younger-fault','unsupported-class','raw','waw','resource','zero-register-no-dependence','two-distinct-writers','word-pair','upper-immediate-pair']
MUTATIONS={
 'bad-raw':('else if (older.write_rd &&\n        ((younger.use_rs1',"else if (1'b0 &&\n        ((younger.use_rs1"),
 'bad-younger-fault':('else if (fault1_i) reason_o = PAIR_YOUNGER_FAULT;',"else if (1'b0) reason_o = PAIR_YOUNGER_FAULT;")}
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def generated(name):
 s=(ROOT/PRODUCTION).read_text()
 if name in MUTATIONS:
  old,new=MUTATIONS[name]
  if s.count(old)!=1:raise ValueError('Mutation anchor changed')
  s=s.replace(old,new)
 return s
def script(name):
 source=PRODUCTION if name in ['positive','repair','covers'] else rel(OUT/(name+'.sv'))
 s='read_slang --top '+TOP+' cores/cpu07/rtl/cpu05_pkg.sv cores/cpu07/rtl/cpu07_pkg.sv '+source+' '+rel(OUT/'formal.sv')+'; opt; memory_map; opt;\n'
 if name=='covers':
  for n in range(len(COVERS)):
   s+=f'sat -set witness[{n}] 1 -show-inputs -show-outputs -dump_vcd {rel(OUT/("cover-%02d.vcd"%n))};\n'
 else:
  s+='sat -prove bad 0 '+('-falsify' if name.startswith('bad-') else '-verify')+' -show-inputs -show-outputs'
  if name.startswith('bad-'):s+=' -dump_vcd '+rel(OUT/(name+'.vcd'))
  s+=';\n'
 return s
def inputs():
 paths={Path(__file__),OUT/'formal.sv',ROOT/PRODUCTION,ROOT/'cores/cpu07/rtl/cpu05_pkg.sv',ROOT/'cores/cpu07/rtl/cpu07_pkg.sv',OUT/'README.md'}
 paths|={OUT/(n+'.ys') for n in NAMES}
 paths|={OUT/(n+'.sv') for n in MUTATIONS}
 return {rel(p):sha(p) for p in sorted(paths)}
def inspect_run(r,name):
 p=OUT/(name+'.log');s=p.read_text()
 if r['name']!=name or r['exit_code']!=0 or r['log']!=rel(p) or r['log_sha256']!=sha(p):raise ValueError('Wrong raw run identity')
 expected=[r['command'][0],rel(Path(__file__)),'worker','--script',rel(OUT/(name+'.ys'))]
 if r['command']!=expected or Path(r['command'][0]).name not in ['python','python3']:raise ValueError('Wrong formal worker command')
 if not s.startswith('COMMAND '+json.dumps(r['command'])+'\nSCRIPT_SHA256 '+sha(OUT/(name+'.ys'))+'\n'):raise ValueError('Wrong log input header')
 if len(re.findall(r'^PYOSYS Yosys 0\.71\+40 .*$',s,re.M))!=1 or re.search(r'ERROR:|Traceback|TIMED OUT',s):raise ValueError('Failed or wrong formal tool')
 ok=s.count('SAT proof finished - no model found: SUCCESS!');bad=s.count('SAT proof finished - model found: FAIL!');sat=s.count('SAT solving finished - model found:')
 expected=(0,0,12) if name=='covers' else (0,1,0) if name.startswith('bad-') else (1,0,0)
 if (ok,bad,sat)!=expected:raise ValueError('Incomplete exact proof/cover/negative outcomes')
 if name=='covers':
  for n in range(12):
   if s.count('Import set-constraint: \\witness ['+str(n)+"] = 1'1")!=1:raise ValueError('Wrong cover target')
   witness=OUT/('cover-%02d.vcd'%n)
   if r['witness_hashes'].get(rel(witness))!=sha(witness):raise ValueError('Missing cover witness')
 elif name.startswith('bad-'):
  witness=OUT/(name+'.vcd')
  if r['witness_hashes']!={rel(witness):sha(witness)}:raise ValueError('Missing counterexample')
 elif r['witness_hashes']:raise ValueError('Unexpected witness')
def check(record=None):
 d=json.loads((OUT/'results.json').read_text()) if record is None else record
 if d.get('status')!='pass' or d.get('cpu')!=7 or d.get('requirements_closed')!=[]:raise ValueError('Pairing proof cannot claim full G008 closure')
 if d['source_hashes']!=inputs():raise ValueError('Stale source inputs')
 for n in NAMES:
  if (OUT/(n+'.ys')).read_text()!=script(n):raise ValueError('Changed proof command')
 for n in MUTATIONS:
  if (OUT/(n+'.sv')).read_text()!=generated(n):raise ValueError('Changed actual RTL mutation')
 if [r['name'] for r in d['runs']]!=NAMES:raise ValueError('Incomplete execution inventory')
 for r,n in zip(d['runs'],NAMES):inspect_run(r,n)
 cells={'pairing/combinational-proof':1,'pairing/repaired-proof':1}
 cells.update({'pairing/cover/'+n:1 for n in COVERS});cells.update({'pairing/counterexample/'+n:1 for n in MUTATIONS})
 if d['cells']!=cells or d['defined']!=len(cells) or d['unhit']!=[]:raise ValueError('Wrong exact cells')
 print('PASS CPU7 pairing: all input combinations, 12 SAT witnesses, 2 actual RTL counterexamples, repaired source replay; whole G008 remains open')
 return d
def run(pythonpath):
 OUT.mkdir(parents=True,exist_ok=True)
 for n in MUTATIONS:(OUT/(n+'.sv')).write_text(generated(n))
 for n in NAMES:(OUT/(n+'.ys')).write_text(script(n))
 before=inputs();runs=[]
 for n in NAMES:
  command=[sys.executable,rel(Path(__file__)),'worker','--script',rel(OUT/(n+'.ys'))];log=OUT/(n+'.log')
  with log.open('w') as stream:
   stream.write('COMMAND '+json.dumps(command)+'\nSCRIPT_SHA256 '+sha(OUT/(n+'.ys'))+'\n');stream.flush()
   result=subprocess.run(command,cwd=ROOT,env=dict(os.environ,PYTHONPATH=pythonpath),stdout=stream,stderr=subprocess.STDOUT,timeout=120)
  witnesses=[OUT/('cover-%02d.vcd'%i) for i in range(12)] if n=='covers' else [OUT/(n+'.vcd')] if n.startswith('bad-') else []
  r={'name':n,'command':command,'exit_code':result.returncode,'log':rel(log),'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in witnesses}}
  inspect_run(r,n);runs.append(r)
 if before!=inputs():raise ValueError('Inputs changed during proof')
 cells={'pairing/combinational-proof':1,'pairing/repaired-proof':1};cells.update({'pairing/cover/'+n:1 for n in COVERS});cells.update({'pairing/counterexample/'+n:1 for n in MUTATIONS})
 d={'schema_version':1,'cpu':7,'status':'pass','requirements_closed':[],'source_hashes':before,'runs':runs,'cells':cells,'defined':len(cells),'unhit':[],
 'scope':'Unbounded combinational all-input proof of actual CPU7 pairing policy only. Does not prove engine retirement, recovery, progress, or inherited ISA semantics; G008 remains open until those independent obligations are qualified.'}
 (OUT/'results.json').write_text(json.dumps(d,indent=2,sort_keys=True)+'\n');check()
def self_test():
 d=check();variants=[]
 for field,value in [('status','pending'),('requirements_closed',['CPU07-G008']),('defined',1),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[field]=value;variants.append(b)
 b=copy.deepcopy(d);b['runs']=b['runs'][:-1];variants.append(b)
 b=copy.deepcopy(d);b['source_hashes'][PRODUCTION]='0'*64;variants.append(b)
 for i in range(5):
  for field,value in [('exit_code',1),('log_sha256','0'*64),('command',['python','wrong.py'])]:
   b=copy.deepcopy(d);b['runs'][i][field]=value;variants.append(b)
 for b in variants:
  try:check(b)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Damaged proof record accepted')
 print('PASS CPU7 pairing damaged-record controls='+str(len(variants)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','worker']);p.add_argument('--script');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));a=p.parse_args()
 if a.action=='worker':
  from pyosys import libyosys as ys
  print('PYOSYS '+ys.yosys_maybe_version(),flush=True);ys.run_pass((ROOT/a.script).read_text())
 elif a.action=='run':run(a.yosys_pythonpath)
 elif a.action=='check':check()
 else:self_test()
