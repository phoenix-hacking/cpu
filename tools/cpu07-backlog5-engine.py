#!/usr/bin/env python3
"""Source-bound CPU7 structural safety, nonvacuity, and fair-service progress."""
from __future__ import annotations
import argparse,copy,gzip,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu07/verification/backlog5/engine'
BUILD=ROOT/'build/cpu07/backlog5/qualified-engine'
TOP='cpu07_backlog5_engine'
ENGINE='cores/cpu07/rtl/cpu05_engine.sv'
FILES=['cpu05_pkg.sv','cpu05_fp_pkg.sv','cpu05_fp_execute.sv','rv64c_decode.sv','rv64_execute.sv','cpu05_csr.sv','cpu05_mmu.sv','cpu05_pmp.sv','cpu05_engine.sv','cpu07_pkg.sv','cpu07_pairing.sv']
BLACKBOX=['cpu05_fp_execute','cpu05_mmu','cpu05_csr','cpu05_pmp']
COVERS=['dual-retirement','precise-trap','wrong-next-group-prediction','wrong-prediction-resolution','prediction-cancel','single-retirement','raw-exclusion','waw-exclusion','fourth-translation-request-opportunity','fourth-translation-result-opportunity','fourth-memory-request-opportunity','fourth-memory-response-opportunity','fourth-wake-opportunity']
MUTATIONS={
 'bad-prefix':('event1.order<=order_q+1','event1.order<=order_q+2'),
 'bad-older-squash':('retire0_o<=event0; retire1_o<=event1;','retire0_o<=event0; retire1_o<=event1; if(pred_inflight && prediction_q!=(pair_q?event1.next_pc:event0.next_pc))retire0_o.valid<=0;'),
 'bad-lane-value':('if(pair_q&&event1.rd_write)x[event1.rd]<=event1.rd_data;','if(pair_q&&event1.rd_write)x[event1.rd]<=event0.rd_data;')}
MODELS=['safety','fair',*MUTATIONS,'repair']
RUNS=[('safety-base','safety','base',8),('safety-induction','safety','induction',6),('fair-base','fair','base',8),('fair-induction','fair','induction',6),('nonvacuity','fair','cover',30),*[(n,n,'negative',18) for n in MUTATIONS],('repair-base','repair','base',8),('repair-induction','repair','induction',6)]
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def generated(name):
 s=(ROOT/ENGINE).read_text()
 old,new=MUTATIONS[name]
 if s.count(old)!=1:raise ValueError('Mutation anchor changed: '+name)
 return s.replace(old,new)
def script(name):
 files=['cores/cpu07/rtl/'+f for f in FILES]
 if name in MUTATIONS:files[files.index(ENGINE)]=rel(OUT/(name+'.sv'))
 return 'read_slang --top '+TOP+(' -G FAIR=1' if name=='fair' else '')+' '+''.join('--blackboxed-module '+m+' ' for m in BLACKBOX)+' '.join(files)+' '+rel(OUT/'formal.sv')+';\ncutpoint -blackbox; opt; memory_map; opt; wreduce; opt; async2sync; dffunmap; opt_clean;\nwrite_smt2 -wires '+rel(BUILD/(name+'.smt2'))+';\n'
def inputs():
 ps={Path(__file__),OUT/'README.md',OUT/'formal.sv'}|{ROOT/'cores/cpu07/rtl'/f for f in FILES}|{OUT/(n+'.sv') for n in MUTATIONS}|{OUT/(n+'.ys') for n in MODELS}
 return {rel(p):sha(p) for p in sorted(ps)}
def metadata(model):
 text=gzip.decompress((OUT/(model+'.smt2.gz')).read_bytes()).decode()
 result={k:len(re.findall(r'^; yosys-smt2-'+k+r' ',text,re.M)) for k in ['input','anyseq','assert','assume','cover']}
 result['input_widths']={n:int(w) for n,w in re.findall(r'^; yosys-smt2-input (\S+) (\d+)$',text,re.M)}
 return result

def inspect_model(r,name):
 if r['name']!=name or r['exit_code']!=0:raise ValueError('Failed model '+name)
 p=OUT/(name+'-elaborate.log.gz');s=gzip.decompress(p.read_bytes()).decode()
 command=[r['command'][0],rel(Path(__file__)),'worker','--script',rel(OUT/(name+'.ys'))]
 if r['command']!=command or Path(command[0]).name not in ['python','python3']:raise ValueError('Wrong frontend invocation')
 if r['log']!=rel(p) or r['log_sha256']!=sha(p) or not s.startswith('COMMAND '+json.dumps(command)+'\nSCRIPT_SHA256 '+sha(OUT/(name+'.ys'))+'\n'):raise ValueError('Wrong model log')
 if 'PYOSYS Yosys 0.71+40 ' not in s or 'Creating SMT-LIBv2 representation of module '+TOP+'.' not in s or re.search(r'ERROR:|Traceback',s):raise ValueError('Wrong frontend outcome')
 m=OUT/(name+'.smt2.gz')
 if r['model']!=rel(m) or r['model_sha256']!=sha(m):raise ValueError('Stale model')
 meta=metadata(name)
 if r['metadata']!=meta or meta['input_widths']!={'clk_i':1,'pair_enable':1,'req_ready':1,'rsp_valid':1,'rsp':82,'prediction_valid':1,'prediction_pc':64,'irq':12,'time_value':64,'register_index':5}:raise ValueError('Lost symbolic input')
 if meta['anyseq']!=18 or meta['assert']<25 or meta['assume']!=(5 if name=='fair' else 0) or meta['cover']!=13:raise ValueError('Wrong safety/fairness/cover model')
def witness_mask(p):
 ids=set();scope=[];mask=0
 for line in Path(p).read_text().splitlines():
  t=line.split()
  if len(t)>2 and t[0]=='$scope':scope.append(t[2])
  elif t and t[0]=='$upscope':scope.pop()
  elif len(t)>4 and t[0]=='$var' and t[4]=='witness' and scope==[TOP]:ids.add(t[3])
  elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:mask|=int(t[0][1:],2)
 return mask

def inspect_run(r,spec):
 name,model,kind,depth=spec;p=OUT/(name+'.log');s=p.read_text()
 command=[r['command'][0],'-s','yices','--unroll','--presat','--noprogress','--timeout','300']
 if kind=='induction':command+=['-i']
 if kind=='cover':command+=['-c']
 command+=['-t',str(depth)]
 if kind in ['negative','cover']:command+=['--dump-vcd',rel(OUT/(name+'-%'+'.vcd' if kind=='cover' else name+'.vcd'))]
 command+=[rel(BUILD/(model+'.smt2'))]
 if Path(command[0]).name!='yosys-smtbmc' or r['command']!=command or r['name']!=name or r['model']!=model:raise ValueError('Wrong solver invocation')
 if r['log']!=rel(p) or r['log_sha256']!=sha(p) or not s.startswith('COMMAND '+json.dumps(command)+'\nMODEL_SHA256 '+sha(OUT/(model+'.smt2.gz'))+'\n'):raise ValueError('Stale solver log')
 expected=1 if kind=='negative' else 0
 if r['exit_code']!=expected or re.search(r'Traceback|Unexpected EOF|timed out|unreached cover',s,re.I):raise ValueError('Solver failed improperly')
 if kind=='negative':
  if s.count('Status: FAILED')!=1 or 'BMC failed!' not in s or 'Assert failed in '+TOP not in s:raise ValueError('Missing semantic counterexample')
 elif s.count('Status: PASSED')!=1:raise ValueError('No completed proof')
 if kind=='induction' and 'Temporal induction successful.' not in s:raise ValueError('No unbounded induction proof')
 if kind=='base' and len(re.findall(r'Checking assertions in step \d+\.\.',s))!=depth:raise ValueError('Missing reset base')
 ws=[OUT/(name+'.vcd')] if kind=='negative' else sorted(OUT.glob(name+'-*.vcd')) if kind=='cover' else []
 if r['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Stale/missing witness')
 if kind=='cover':
  if s.count('Reached cover statement in step')!=13 or not ws:raise ValueError('Missing reachability goals')
  mask=0
  for p in ws:mask|=witness_mask(p)
  if mask!=8191:raise ValueError('VCDs do not reach all 13 antecedents: '+str(mask))
def cells():
 return {**{'engine/'+n:1 for n,_,kind,_ in RUNS if kind!='cover'},**{'engine/cover/'+c:1 for c in COVERS}}
def check(d=None):
 if d is None:d=json.loads((OUT/'results.json').read_text())
 if d.get('status')!='pass' or d.get('cpu')!=7 or d.get('requirements_closed')!=[]:raise ValueError('Invalid engine-only result')
 if d['source_hashes']!=inputs():raise ValueError('Source inputs changed')
 for n in MUTATIONS:
  if (OUT/(n+'.sv')).read_text()!=generated(n):raise ValueError('Mutation does not correspond to production')
 for n in MODELS:
  if (OUT/(n+'.ys')).read_text()!=script(n):raise ValueError('Changed elaboration script')
 if [r['name'] for r in d['models']]!=MODELS or [r['name'] for r in d['runs']]!=[n for n,_,_,_ in RUNS]:raise ValueError('Wrong exact campaign inventory')
 for r,n in zip(d['models'],MODELS):inspect_model(r,n)
 for r,spec in zip(d['runs'],RUNS):inspect_run(r,spec)
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']!=[]:raise ValueError('Missing campaign cells')
 print('PASS CPU7 actual engine: unbounded safety and fair-service ranking, 13 reached antecedents, 3 RTL counterexamples and repaired induction')
 return d

def run(a):
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
 for n in MUTATIONS:(OUT/(n+'.sv')).write_text(generated(n))
 for n in MODELS:(OUT/(n+'.ys')).write_text(script(n))
 before=inputs();models=[];runs=[]
 env=dict(os.environ,PYTHONPATH=a.yosys_pythonpath+':'+a.yosys_pythonpath+'/pyosys/share/python3',PATH=a.yosys_pythonpath+'/bin:'+os.environ['PATH'])
 for n in MODELS:
  command=[sys.executable,rel(Path(__file__)),'worker','--script',rel(OUT/(n+'.ys'))];p=BUILD/(n+'-elaborate.log')
  print('ELABORATE '+n,flush=True)
  with p.open('w') as f:
   f.write('COMMAND '+json.dumps(command)+'\nSCRIPT_SHA256 '+sha(OUT/(n+'.ys'))+'\n');f.flush()
   result=subprocess.run(command,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=180)
  archived=OUT/(n+'-elaborate.log.gz');archived.write_bytes(gzip.compress(p.read_bytes(),mtime=0))
  model=OUT/(n+'.smt2.gz');model.write_bytes(gzip.compress((BUILD/(n+'.smt2')).read_bytes(),mtime=0))
  r={'name':n,'command':command,'exit_code':result.returncode,'log':rel(archived),'log_sha256':sha(archived),'model':rel(model),'model_sha256':sha(model),'metadata':metadata(n)}
  inspect_model(r,n);models.append(r)
  for spec in [s for s in RUNS if s[1]==n]:
   name,_,kind,depth=spec
   command=[a.smtbmc,'-s','yices','--unroll','--presat','--noprogress','--timeout','300']
   if kind=='induction':command+=['-i']
   if kind=='cover':command+=['-c']
   command+=['-t',str(depth)]
   if kind in ['negative','cover']:command+=['--dump-vcd',rel(OUT/(name+'-%'+'.vcd' if kind=='cover' else name+'.vcd'))]
   command+=[rel(BUILD/(n+'.smt2'))]
   log=OUT/(name+'.log');print('SOLVE '+name,flush=True)
   if kind=='cover':
    for p in OUT.glob(name+'-*.vcd'):p.unlink()
   with log.open('w') as f:
    f.write('COMMAND '+json.dumps(command)+'\nMODEL_SHA256 '+sha(model)+'\n');f.flush()
    result=subprocess.run(command,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=360)
   ws=[OUT/(name+'.vcd')] if kind=='negative' else sorted(OUT.glob(name+'-*.vcd')) if kind=='cover' else []
   r={'name':name,'model':n,'command':command,'exit_code':result.returncode,'log':rel(log),'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in ws}}
   inspect_run(r,spec);runs.append(r)
 if before!=inputs():raise ValueError('Sources changed during proof')
 runs.sort(key=lambda r:[s[0] for s in RUNS].index(r['name']))
 d={'schema_version':1,'cpu':7,'status':'pass','requirements_closed':[],'source_hashes':before,'models':models,'runs':runs,'cells':cells(),'defined':len(cells()),'unhit':[],'scope':'Actual production engine, pairing policy, compressed decoder and ALUs; conservative arbitrary-output FP/MMU/CSR/PMP abstraction. Safety has no service or prediction assumptions. Separate progress theorem assumes service/wake by each fourth waiting opportunity and uses an inductive rank to bound retirement/trap gaps below 80 clocks. Pair policy proof and inherited semantic/architectural evidence are separate.'}
 (OUT/'results.json').write_text(json.dumps(d,indent=2,sort_keys=True)+'\n');check()
def self_test():
 d=check();tests=[]
 for k,v in [('status','open'),('requirements_closed',['CPU07-G008']),('defined',0),('unhit',['unhit'])]:
  b=copy.deepcopy(d);b[k]=v;tests.append(b)
 for inventory in ['models','runs']:
  b=copy.deepcopy(d);b[inventory].pop();tests.append(b)
  for i in range(len(d[inventory])):
   for k,v in [('exit_code',42),('log_sha256','0'*64),('command',['wrong'])]:
    b=copy.deepcopy(d);b[inventory][i][k]=v;tests.append(b)
 for i in range(len(d['models'])):
  b=copy.deepcopy(d);b['models'][i]['metadata']['anyseq']=0;tests.append(b)
 b=copy.deepcopy(d);b['source_hashes'][ENGINE]='0'*64;tests.append(b)
 for b in tests:
  try:check(b)
  except (ValueError,KeyError,TypeError,IndexError):pass
  else:raise ValueError('Damaged record accepted')
 print('PASS CPU7 engine damaged-record controls='+str(len(tests)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','worker']);p.add_argument('--script');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--smtbmc',default='yosys-smtbmc');a=p.parse_args()
 if a.action=='worker':
  from pyosys import libyosys as ys
  print('PYOSYS '+ys.yosys_maybe_version(),flush=True);ys.run_pass((ROOT/a.script).read_text())
 elif a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
