#!/usr/bin/env python3
"""Source-bound reduced MSI proof, reset witnesses and actual RTL negatives."""
from __future__ import annotations
import argparse,copy,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu06/verification/backlog5'
ARCHIVE=OUT/'formal/archive'
SELF=Path(__file__).resolve()
TOP='cpu06_backlog5_coherence'
CASES=['positive','witnesses','bad-early-owner','bad-stale-data','bad-stuck-snoop','repair']
COVERS=['serialization','hart0','hart1','dirty-intervention','invalidation','own-hit','peer-hit','masked-store','response-backpressure','snoop-pause']
MUTATIONS={
 'bad-early-owner':('cpu06_l1.sv','L1_SHARE: if(rsp_q.hit) entries_q[index].state<=MSI_S;','L1_SHARE: if(rsp_q.hit) entries_q[index].state<=MSI_M;'),
 'bad-stale-data':('cpu06_fabric.sv','if(!own_hit_q) line_q<=l1_rsp[peer].entry.data;',"if(!own_hit_q) line_q<=l1_rsp[peer].entry.data^128'd1;"),
 'bad-stuck-snoop':('cpu06_fabric.sv','l1_rsp_ready[hart_q]=!snoop_pause_i[hart_q];',"l1_rsp_ready[hart_q]=1'b0;")}
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def mutation(name):
 f,old,new=MUTATIONS[name];source=(ROOT/'cores/cpu06/rtl'/f).read_text()
 if source.count(old)!=1:raise ValueError('Actual RTL mutation anchor changed')
 return source.replace(old,new)
def script(name):
 files=['cores/cpu06/rtl/cpu05_pkg.sv','cores/cpu06/rtl/cpu06_pkg.sv','cores/cpu06/rtl/cpu06_l1.sv',rel(OUT/'formal/memory_contract.sv'),'cores/cpu06/rtl/cpu06_fabric.sv',rel(OUT/'formal/coherence.sv')]
 if name in MUTATIONS:
  original=MUTATIONS[name][0];files=[rel(ARCHIVE/name/original) if p.endswith('/'+original) else p for p in files]
 directive=' -D BACKLOG5_WITNESS' if name not in ['positive','repair'] else ''
 return 'read_slang'+directive+' --top '+TOP+' '+' '.join(files)+';\ncutpoint w:dut.shared_l2.release_response; opt; memory_map; opt; wreduce; opt_clean; async2sync; dffunmap; opt_clean;\nwrite_smt2 -wires '+rel(ARCHIVE/name/'model.smt2')+';\n'
def inputs():
 paths={SELF,OUT/'formal/coherence.sv',OUT/'formal/memory_contract.sv',OUT/'README.md'}
 paths|={ROOT/'cores/cpu06/rtl'/p for p in ['cpu05_pkg.sv','cpu06_pkg.sv','cpu06_l1.sv','cpu06_fabric.sv']}
 paths|={ARCHIVE/n/'model.ys' for n in CASES}
 paths|={ARCHIVE/n/MUTATIONS[n][0] for n in MUTATIONS}
 return {rel(p):sha(p) for p in sorted(paths)}
def campaigns(name):
 if name in ['positive','repair']:return [('base',[],6,0),('induction',['-i'],5,0)]
 if name=='witnesses':return [('cover',['-c'],96,0)]
 return [('counterexample',[],96,1)]
def inspect(r):
 name=r['name'];directory=ARCHIVE/name
 if name not in CASES or r['script_sha256']!=sha(directory/'model.ys'):raise ValueError('Wrong formal input')
 if (directory/'model.ys').read_text()!=script(name):raise ValueError('Changed source/assumption compilation')
 model=(directory/'model.smt2').read_text()
 symbolic=len(re.findall(r'^; yosys-smt2-input ',model,re.M))
 anyseq=len(re.findall(r'^; yosys-smt2-anyseq ',model,re.M))
 if symbolic!=9 or anyseq!=1 or r['symbolic_inputs']!=symbolic or r['symbolic_cutpoints']!=anyseq:raise ValueError('Lost free request/handshake inputs')
 if r['model_sha256']!=sha(directory/'model.smt2'):raise ValueError('Changed actual transition model')
 emit=(directory/'emit.log').read_text()
 if r['emit_sha256']!=sha(directory/'emit.log') or 'PYOSYS Yosys 0.71+40' not in emit or re.search(r'ERROR:|Traceback',emit):raise ValueError('Bad model compiler record')
 expected=campaigns(name)
 if [x['name'] for x in r['runs']]!=[x[0] for x in expected]:raise ValueError('Missing proof/base/witness run')
 for run,(kind,flags,depth,code) in zip(r['runs'],expected):
  log=directory/(kind+'.log');text=log.read_text()
  command=['yosys-smtbmc','-s','yices','--unroll','--presat','--noprogress',*flags,'-t',str(depth),'--dump-vcd',rel(directory/(kind+'-%.vcd')),rel(directory/'model.smt2')]
  if run['command']!=command or run['exit_code']!=code or run['log_sha256']!=sha(log):raise ValueError('Wrong formal execution/exit')
  if not text.startswith('COMMAND '+json.dumps(command)+'\nMODEL_SHA256 '+r['model_sha256']+'\n'):raise ValueError('Bad source binding in proof log')
  if 'Solver: yices' not in text or re.search(r'Traceback|BrokenPipe|timed out|Unexpected EOF|Unreached cover',text):raise ValueError('Incomplete solver run')
  if name in MUTATIONS:
   if text.count('Status: FAILED')!=1 or 'Assert failed in' not in text or 'Status: PASSED' in text:raise ValueError('Mutation was not detected')
  else:
   if text.count('Status: PASSED')!=1 or 'Status: FAILED' in text:raise ValueError('Missing proof result')
   if kind=='induction' and 'Temporal induction successful.' not in text:raise ValueError('Bounded check mislabeled as induction')
   if kind=='cover' and text.count('Reached cover statement in step')!=len(COVERS):raise ValueError('Missing reset-reachable antecedent')
  files={rel(p):sha(p) for p in sorted(directory.glob(kind+'-*.vcd'))}
  if files!=run['witness_hashes']:raise ValueError('Missing/changed formal witness')
  if kind=='cover' and not 1<=len(files)<=len(COVERS):raise ValueError('Missing cover traces')
  if name in MUTATIONS and len(files)!=1:raise ValueError('Missing actual RTL counterexample')
def cells():
 c={'actual-msi/inductive-safety':1,'actual-msi/reset-base':1,'actual-msi/strict-ranking-progress':1,'actual-msi/repaired-source-proof':1}
 c.update({'antecedent/'+n:1 for n in COVERS});c.update({'negative/'+n:1 for n in MUTATIONS});return c
def check(record=None,quiet=False):
 r=json.loads((OUT/'formal-results.json').read_text()) if record is None else record
 if r.get('status')!='pass' or r.get('cpu')!=6 or r.get('requirements_closed')!=['CPU06-G008']:raise ValueError('Wrong reduced proof claim')
 if r['source_hashes']!=inputs():raise ValueError('Stale MSI proof sources')
 if [x['name'] for x in r['cases']]!=CASES:raise ValueError('Incomplete campaign')
 for n in MUTATIONS:
  if (ARCHIVE/n/MUTATIONS[n][0]).read_text()!=mutation(n):raise ValueError('Not the declared production RTL mutant')
 for case in r['cases']:inspect(case)
 if r['cells']!=cells() or r['defined']!=len(cells()) or r['unhit']:raise ValueError('Incomplete formal obligations')
 if not quiet:print('PASS CPU06 reduced actual MSI: reset base + temporal induction,10 reset-reachable covers,3 actual RTL counterexamples,repair; bounded-fair strict rank<=160')
 return r
def run(pythonpath,timeout):
 for n in CASES:
  d=ARCHIVE/n;d.mkdir(parents=True,exist_ok=True)
  if n in MUTATIONS:(d/MUTATIONS[n][0]).write_text(mutation(n))
  (d/'model.ys').write_text(script(n))
 before=inputs();records=[]
 for n in CASES:
  d=ARCHIVE/n;command=[sys.executable,rel(SELF),'worker','--script',rel(d/'model.ys')]
  with (d/'emit.log').open('w') as log:
   log.write('COMMAND '+json.dumps(command)+'\n');log.flush()
   result=subprocess.run(command,cwd=ROOT,stdout=log,stderr=subprocess.STDOUT,env=dict(os.environ,PYTHONPATH=pythonpath),timeout=120)
  if result.returncode:raise ValueError('Model compilation failed: '+n)
  model=(d/'model.smt2').read_text()
  row={'name':n,'script_sha256':sha(d/'model.ys'),'model_sha256':sha(d/'model.smt2'),'emit_sha256':sha(d/'emit.log'),
       'symbolic_inputs':len(re.findall(r'^; yosys-smt2-input ',model,re.M)),'symbolic_cutpoints':len(re.findall(r'^; yosys-smt2-anyseq ',model,re.M)),'runs':[]}
  for kind,flags,depth,expected in campaigns(n):
   for old in d.glob(kind+'-*.vcd'):old.unlink()
   command=['yosys-smtbmc','-s','yices','--unroll','--presat','--noprogress',*flags,'-t',str(depth),'--dump-vcd',rel(d/(kind+'-%.vcd')),rel(d/'model.smt2')]
   with (d/(kind+'.log')).open('w') as log:
    log.write('COMMAND '+json.dumps(command)+'\nMODEL_SHA256 '+row['model_sha256']+'\n');log.flush()
    env=dict(os.environ,PYTHONPATH=pythonpath+'/pyosys/share/python3')
    result=subprocess.run(command,cwd=ROOT,stdout=log,stderr=subprocess.STDOUT,env=env,timeout=timeout)
   row['runs'].append({'name':kind,'command':command,'exit_code':result.returncode,'log_sha256':sha(d/(kind+'.log')),'witness_hashes':{rel(p):sha(p) for p in sorted(d.glob(kind+'-*.vcd'))}})
   if result.returncode!=expected:raise ValueError('Unexpected solver outcome: '+n+'/'+kind)
  inspect(row);records.append(row);print('PASS CPU06 formal '+n,flush=True)
 if before!=inputs():raise ValueError('Proof inputs changed while executing')
 r={'schema_version':1,'cpu':6,'status':'pass','requirements_closed':['CPU06-G008'],'source_hashes':before,'cases':records,'cells':cells(),'defined':len(cells()),'unhit':[]}
 (OUT/'formal-results.json').write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check()
def self_test():
 r=check(quiet=True);variants=[]
 for key,value in [('status','open'),('requirements_closed',['CPU06-G007']),('source_hashes',{}),('cases',[]),('cells',{}),('defined',0),('unhit',['missing'])]:
  x=copy.deepcopy(r);x[key]=value;variants.append(x)
 for index in range(len(CASES)):
  for key,value in [('symbolic_inputs',0),('symbolic_cutpoints',0),('model_sha256','0'*64)]:
   x=copy.deepcopy(r);x['cases'][index][key]=value;variants.append(x)
  x=copy.deepcopy(r);x['cases'][index]['runs'][0]['exit_code']=17;variants.append(x)
 for x in variants:
  try:check(x,quiet=True)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Damaged proof record accepted')
 print('PASS CPU06 formal damaged-evidence controls='+str(len(variants)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','worker']);p.add_argument('--script');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--timeout',type=int,default=600);a=p.parse_args()
 if a.action=='worker':
  from pyosys import libyosys as y
  print('PYOSYS '+y.yosys_maybe_version(),flush=True);y.run_pass((ROOT/a.script).read_text())
 elif a.action=='run':run(a.yosys_pythonpath,a.timeout)
 elif a.action=='check':check()
 else:self_test()
