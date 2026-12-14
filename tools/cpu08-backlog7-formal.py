#!/usr/bin/env python3
"""Execute/recheck actual CPU8 backend induction, reachability and fair-service rank."""
from __future__ import annotations
import argparse,copy,gzip,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
OUT=ROOT/'cores/cpu08/verification/backlog7/formal';BUILD=ROOT/'build/cpu08/backlog7/formal'
RTL='cores/cpu08/rtl/cpu08_backend.sv'
INVARIANTS=['bounds','ring-pointer','head-valid','second-valid','age-order','identity-range','destination-domain','source-domain','live-identity','launch-reservation','issued-operands-ready','completed-identity','unique-entry-owner','single-writer','older-source','unready-producer','held-reservation','hold-identity-range','hold-live-owner','unique-fu-owner','zero-register','serial-head-owner']
PROPERTIES=['captured-operands','ordered-architectural-effects','rank-nonincreasing','rank-strict-service','round-robin-service','stable-fu-reservation','oldest-operands-ready','zero-register-effect','exact-operand-capture','stable-instruction-identity','serial-next-owner','serial-issue-authorization']
COVERS=['completion-hole','oldest-fault-after-prefix','fault-kills-launched-younger','dual-allocation','dual-retirement','waw-stall','request-backpressure','result-contention','stale-result-after-reuse','fp-issue','six-owner-drain','younger-branch-recovery','captured-value-after-producer-retirement']
MUTATIONS={
 'bad-waw':('if(available>0&&!waw_block&&','if(available>0&&'),
 'bad-architectural-write':('d[slot].result=result_i[winner];d[slot].done=1;','d[slot].result=result_i[winner];d[slot].done=1; if(slot!=int\'(head_d)&&d[slot].uop.destination_valid&&!d[slot].uop.destination_fp&&d[slot].uop.destination!=0)x_d[d[slot].uop.destination]=result_i[winner].value;'),
 'bad-stale-identity':('d[i].valid&&d[i].token==result_i[winner].token','d[i].valid&&(d[i].token==result_i[winner].token||(d[i].token>=3&&d[i].token[0]==result_i[winner].token[0]))')}
MODELS=['step','base','cover',*MUTATIONS,'repair']
def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def fp(x):return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def mutation(n):
 s=(ROOT/RTL).read_text();old,new=MUTATIONS[n]
 if s.count(old)!=1:raise ValueError('Production mutation anchor changed: '+n)
 return s.replace(old,new)
def config(n):
 if n=='cover':return 'cpu08_backlog7_cover','cover.sv',[]
 if n in MUTATIONS:return 'cpu08_backlog7_negative','negative.sv',['-G','CHECK='+str(list(MUTATIONS).index(n))]
 return 'cpu08_backlog7_properties','properties.sv',(['-G','BASE=1'] if n=='base' else [])
def script(n):
 top,harness,params=config(n);backend=rel(OUT/(n+'.sv')) if n in MUTATIONS else RTL
 return {'frontend':'read_slang -D SYNTHESIS --top '+top+' '+(' '.join(params)+' ' if params else '')+' '.join(['cores/cpu08/rtl/cpu05_pkg.sv','cores/cpu08/rtl/cpu08_pkg.sv',backend,rel(OUT/harness)]),
 'clear_output_ports':True,'passes':'opt; memory_map; opt; wreduce; opt; async2sync; dffunmap; opt_clean; write_smt2 -wires '+rel(BUILD/(n+'.smt2'))}
def inputs():
 ps={SELF,OUT.parent/'README.md',OUT/'properties.sv',OUT/'cover.sv',OUT/'negative.sv',ROOT/RTL,ROOT/'cores/cpu08/rtl/cpu05_pkg.sv',ROOT/'cores/cpu08/rtl/cpu08_pkg.sv'}
 ps|={OUT/(n+'.script.json') for n in MODELS}|{OUT/(n+'.sv') for n in MUTATIONS}|{OUT/(f'select-{i:02d}.smtc') for i in range(34)}
 return {rel(p):sha(p) for p in sorted(ps)}
def specs():
 # Reach a real completion hole before accepting ordered retirement assertions.
 r=[('reset-base','base','base',2,None),('nonvacuity','cover','cover',40,None)]
 r += [(f'inductive-{i:02d}-{name}','step','step',1,i) for i,name in enumerate(INVARIANTS)]
 r += [(f'consequence-{i:02d}-{name}','step','step',1,22+i) for i,name in enumerate(PROPERTIES)]
 r += [(n,n,'negative',24,None) for n in MUTATIONS]
 r += [('repaired-'+str(i),'repair','step',1,i) for i in [13,23,11]]
 return r
SPECS=specs()
def metadata(n):
 s=gzip.decompress((OUT/(n+'.smt2.gz')).read_bytes()).decode()
 return {'counts':{k:len(re.findall(r'^; yosys-smt2-'+k+r' ',s,re.M)) for k in ['input','anyseq','assert','assume','cover']},
 'input_widths':{name:int(width) for name,width in re.findall(r'^; yosys-smt2-input (\S+) (\d+)$',s,re.M)}}
def model_check(row,n):
 top,harness,params=config(n);log=OUT/(n+'-emit.log.gz');s=gzip.decompress(log.read_bytes()).decode();cmd=row['command']
 if row['name']!=n or row['exit_code']!=0 or len(cmd)!=5 or Path(cmd[0]).name not in ['python','python3'] or cmd[1:]!=[rel(SELF),'worker','--script',rel(OUT/(n+'.script.json'))]:raise ValueError('Wrong model invocation')
 if row['script_sha256']!=sha(OUT/(n+'.script.json')) or read(OUT/(n+'.script.json'))!=script(n):raise ValueError('Changed actual-source elaboration')
 if row['log']!=rel(log) or row['log_sha256']!=sha(log) or not s.startswith('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+row['script_sha256']+'\n'):raise ValueError('Changed compiler record')
 if 'PYOSYS Yosys 0.71+40 ' not in s or 'Creating SMT-LIBv2 representation of module '+top+'.' not in s or re.search(r'ERROR:|Traceback',s):raise ValueError('Compilation failed')
 model=OUT/(n+'.smt2.gz');meta=metadata(n)
 if row['model']!=rel(model) or row['model_sha256']!=sha(model) or row['metadata']!=meta:raise ValueError('Stale model')
 expected={'step':(1,2,0),'repair':(1,2,0),'base':(1,1,0),'cover':(0,2,13)}.get(n,(1,2,0))
 if tuple(meta['counts'][k] for k in ['assert','assume','cover'])!=expected or meta['counts']['anyseq']!=0:raise ValueError('Changed proof assumptions/assertions')
 if n in ['step','repair'] and meta['input_widths']!={'observed_register':5,'flush':1,'commit':1,'response':2655,'unit_ready':5,'supplied_operation':726,'offer':2,'property_select':6,'clk_i':1}:raise ValueError('Lost symbolic safety inputs')
 if n=='cover' and set(meta['input_widths'])!={'clk_i','program_kind','offer','accept_unit','complete_unit','commit','flush','symbolic_data'}:raise ValueError('Lost cover timing inputs')
def command(spec,python,smtbmc):
 name,model,kind,depth,selection=spec
 cmd=[python,smtbmc,'-s','yices','--unroll','--presat','--noprogress','--timeout','300']
 if kind=='cover':cmd+=['-c']
 cmd+=['-t',str(depth)]
 if selection is not None:cmd+=['--smtc',rel(OUT/(f'select-{selection:02d}.smtc'))]
 if kind in ['cover','negative']:cmd+=['--dump-vcd',rel(OUT/(name+'-%.vcd'))]
 cmd+=[rel(BUILD/(model+'.smt2'))];return cmd
def witness_mask(p,top,signal='witness'):
 scopes=[];ids=set();mask=0
 for line in Path(p).read_text().splitlines():
  t=line.split()
  if len(t)>2 and t[0]=='$scope':scopes.append(t[2])
  elif t and t[0]=='$upscope':scopes.pop()
  elif len(t)>4 and t[0]=='$var' and t[4]==signal and scopes==[top]:ids.add(t[3])
  elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:mask|=int(t[0][1:],2)
 return mask

def run_check(row,spec):
 name,model,kind,depth,selection=spec;log=OUT/(name+'.log');s=log.read_text();cmd=row['command'];expected=1 if kind=='negative' else 0
 if len(cmd)<2 or Path(cmd[0]).name not in ['python','python3'] or Path(cmd[1]).name!='yosys-smtbmc' or cmd!=command(spec,cmd[0],cmd[1]):raise ValueError('Noncanonical solver command')
 if row['name']!=name or row['model']!=model or row['kind']!=kind or row['exit_code']!=expected or row['log']!=rel(log) or row['log_sha256']!=sha(log):raise ValueError('Wrong solver result record')
 if not s.startswith('COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+sha(OUT/(model+'.smt2.gz'))+'\n'):raise ValueError('Solver/model binding differs')
 if 'Solver: yices' not in s or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover',s,re.I):raise ValueError('Incomplete proof execution')
 if kind=='negative':
  if s.count('Status: FAILED')!=1 or 'BMC failed!' not in s or 'Assert failed in cpu08_backlog7_negative' not in s:raise ValueError('Mutation lacked semantic counterexample')
 else:
  if s.count('Status: PASSED')!=1 or 'Status: FAILED' in s:raise ValueError('Missing proved obligation')
  if kind in ['step','base'] and len(re.findall(r'Checking assertions in step \d+\.\.',s))!=depth:raise ValueError('Wrong base/inductive implication depth')
 ws=sorted(OUT.glob(name+'-*.vcd')) if kind in ['cover','negative'] else []
 if row['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Changed/missing witness')
 if kind=='cover':
  mask=0
  for p in ws:mask|=witness_mask(p,'cpu08_backlog7_cover')
  if s.count('Reached cover statement in step')!=13 or mask!=8191:raise ValueError('Missing reset-reachable cover antecedent')
 if kind=='negative' and (len(ws)!=1 or witness_mask(ws[0],'cpu08_backlog7_negative','detected')!=1):raise ValueError('Missing detected RTL counterexample')
def cells():
 c={'reset-establishes-invariant':1}
 c.update({'induction/'+n:1 for n in INVARIANTS});c.update({'consequence/'+n:1 for n in PROPERTIES});c.update({'cover/'+n:1 for n in COVERS})
 c.update({'actual-rtl-negative/'+n:1 for n in MUTATIONS});c.update({'repaired/'+str(i):1 for i in [13,23,11]});return c

def check(data=None,quiet=False):
 d=read(OUT/'results.json') if data is None else data
 if d.get('status')!='pass' or d.get('cpu')!=8 or d.get('requirements_closed')!=['CPU08-G008'] or d['source_hashes']!=inputs():raise ValueError('Stale/wrong original CPU8 proof closure')
 for n in MUTATIONS:
  if (OUT/(n+'.sv')).read_text()!=mutation(n):raise ValueError('Mutation differs from production source')
 for i in range(34):
  if (OUT/(f'select-{i:02d}.smtc')).read_text()!='always\nassume (= [property_select] #b'+format(i,'06b')+')\n':raise ValueError('Property selection changed')
 if [r['name'] for r in d['models']]!=MODELS or [r['name'] for r in d['runs']]!=[r[0] for r in SPECS]:raise ValueError('Incomplete executed proof inventory')
 for row,n in zip(d['models'],MODELS):model_check(row,n)
 for row,spec in zip(d['runs'],SPECS):run_check(row,spec)
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']!=[]:raise ValueError('Missing formal obligation')
 if not quiet:print('PASS CPU08-G008: reset + 22 inductive invariant conjuncts + 12 consequences, 13 reset covers, 3 actual RTL negatives/repair; explicit eventual-service rank')
 return d

def run(a):
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
 for n in MUTATIONS:(OUT/(n+'.sv')).write_text(mutation(n))
 for n in MODELS:write(OUT/(n+'.script.json'),script(n))
 for i in range(34):(OUT/(f'select-{i:02d}.smtc')).write_text('always\nassume (= [property_select] #b'+format(i,'06b')+')\n')
 before=inputs();models=[];runs=[]
 env=dict(os.environ,PYTHONPATH=a.yosys_pythonpath+':'+a.yosys_pythonpath+'/pyosys/share/python3',PATH=a.yosys_pythonpath+'/bin:'+os.environ['PATH'])
 for n in MODELS:
  receipt=OUT/(n+'-model.json')
  if a.resume and receipt.exists():
   row=read(receipt)
   if row.get('input_fingerprint')==fp(before):
    model_check(row,n);(BUILD/(n+'.smt2')).write_bytes(gzip.decompress((OUT/(n+'.smt2.gz')).read_bytes()));models.append(row);continue
  cmd=[sys.executable,rel(SELF),'worker','--script',rel(OUT/(n+'.script.json'))];log=BUILD/(n+'-emit.log');print('ELABORATE '+n,flush=True)
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+sha(OUT/(n+'.script.json'))+'\n');f.flush();r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=600)
  archive=OUT/(n+'-emit.log.gz');archive.write_bytes(gzip.compress(log.read_bytes(),mtime=0))
  if r.returncode:raise ValueError('Frontend failed: '+n)
  model=OUT/(n+'.smt2.gz');model.write_bytes(gzip.compress((BUILD/(n+'.smt2')).read_bytes(),mtime=0))
  row={'name':n,'command':cmd,'exit_code':r.returncode,'script_sha256':sha(OUT/(n+'.script.json')),'log':rel(archive),'log_sha256':sha(archive),'model':rel(model),'model_sha256':sha(model),'metadata':metadata(n),'input_fingerprint':fp(before)}
  model_check(row,n);models.append(row);write(receipt,row)
 for spec in SPECS:
  name,n,kind,depth,selection=spec;receipt=OUT/(name+'-run.json')
  if a.resume and receipt.exists():
   row=read(receipt)
   if row.get('input_fingerprint')==fp(before):run_check(row,spec);runs.append(row);continue
  cmd=command(spec,sys.executable,a.smtbmc);log=OUT/(name+'.log');print('SOLVE '+name,flush=True)
  for p in OUT.glob(name+'-*.vcd'):p.unlink()
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+sha(OUT/(n+'.smt2.gz'))+'\n');f.flush();r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=360)
  ws=sorted(OUT.glob(name+'-*.vcd')) if kind in ['cover','negative'] else []
  row={'name':name,'model':n,'kind':kind,'command':cmd,'exit_code':r.returncode,'log':rel(log),'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in ws},'input_fingerprint':fp(before)}
  run_check(row,spec);runs.append(row);write(receipt,row)
 if before!=inputs():raise ValueError('Proof source inputs changed during execution')
 d={'schema_version':1,'cpu':8,'status':'pass','requirements_closed':['CPU08-G008'],'source_hashes':before,'models':models,'runs':runs,'cells':cells(),'defined':len(cells()),'unhit':[],
 'scope':'Actual production backend reduced to two circular entries, four names per namespace and six allocated lifetimes. Full 64-bit data/identity/retirement. Reset base plus complete invariant preservation proves safety for arbitrary completion/service delays; 13 reset-reachable covers prevent vacuity. Separate natural-number and response-arbiter rank implications establish drain under explicitly stated eventual FU/memory/retirement service and response-retention fairness. Three production RTL defects are rejected and repaired obligations replayed. Not unrestricted geometry, token-wrap, ISA or physical signoff.'}
 write(OUT/'results.json',d);check();proposal(d)
def proposal(d):
 rows=read(ROOT/'cores/cpu08/verification/requirements.json')['requirements'];row=copy.deepcopy(next(r for r in rows if r['id']=='CPU08-G008'));path=rel(OUT/'results.json');c=sorted(d['cells'])
 row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':d['scope']}],interaction_evidence=[{'interaction':t,'path':path,'required_cells':c,'hit_cells':c} for t in row['required_interactions']]);row.pop('documentary',None)
 write(OUT/'proposed-rows.json',[row])
def self_test():
 d=check(quiet=True);bad=[]
 for k,v in [('status','open'),('requirements_closed',[]),('source_hashes',{}),('models',[]),('runs',[]),('cells',{}),('defined',0),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[k]=v;bad.append(b)
 for group in ['models','runs']:
  for i in range(len(d[group])):
   for k,v in [('exit_code',99),('command',[]),('log_sha256','0'*64)]:
    b=copy.deepcopy(d);b[group][i][k]=v;bad.append(b)
 for b in bad:
  try:check(b,quiet=True)
  except (ValueError,KeyError,TypeError,IndexError):pass
  else:raise ValueError('Damaged formal evidence accepted')
 print('PASS CPU08 formal damaged-record controls='+str(len(bad)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','worker']);p.add_argument('--script');p.add_argument('--resume',action='store_true');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--smtbmc',default='yosys-smtbmc');a=p.parse_args()
 if a.action=='worker':
  from pyosys import libyosys as y
  cfg=read(ROOT/a.script);print('PYOSYS '+y.yosys_maybe_version(),flush=True);print('FRONTEND '+cfg['frontend'],flush=True)
  d=y.Design();y.run_pass(cfg['frontend'],d)
  for w in d.top_module().wires_.values():
   if w.port_output:w.port_output=False;w.port_id=0
  d.top_module().fixup_ports();y.run_pass(cfg['passes'],d)
 elif a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
