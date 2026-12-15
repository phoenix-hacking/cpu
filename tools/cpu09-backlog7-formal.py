#!/usr/bin/env python3
"""Prove/recheck reduced CPU9 induction, reachable antecedents and fair drain."""
from __future__ import annotations
import argparse,copy,datetime,fnmatch,gzip,hashlib,json,os,re,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
OUT=ROOT/'cores/cpu09/verification/backlog7/formal';BUILD=ROOT/'build/cpu09/backlog7/formal'
RTL='cores/cpu09/rtl/cpu09_backend.sv'
INVARIANTS=['bounds','ring-and-live-prefix','program-age-order','identity-range','name-domain',
 'live-instruction','scheduled-and-accepted','completed-identity','unique-rob-owner','older-source',
 'unready-producer-retained','request-reservation','held-identity-range','held-live-owner',
 'unique-fu-owner','held-payload-and-class','serial-head-owner','integer-producer-map',
 'fp-producer-map','zero-register','source-name-and-version']
PROPERTIES=['captured-value-retention','matching-value-delivery','precise-architectural-effects',
 'stable-instruction-identity','stalled-request-retention','youngest-older-source-capture',
 'conditional-map-clear','drain-rank-nonincreasing','drain-rank-strict-service','round-robin-service',
 'oldest-operands-ready','transactional-ports','serial-issue-authorization','live-owner-conservation',
 'recovery-survivor-conservation']
COVERS=['completion-hole','oldest-fault-after-prefix','fault-kills-launched-younger','dual-allocation',
 'dual-retirement','concurrent-integer-versions','request-backpressure','result-contention',
 'stale-result-after-reuse','fp-issue','six-owner-drain','younger-branch-recovery',
 'captured-value-after-producer-retirement','clear-preserves-existing-younger-map',
 'concurrent-fp-versions','stale-equal-low-index-rejected']
MUTATIONS={
 'bad-map-clear':('if(xmap_d[rob_q[slot].uop.destination]==rob_q[slot].token)', 'if(1\'b1)'),
 'bad-lifetime':('rob_d[slot].token==result_i[selected_result].token',
                 'rob_d[slot].token[0]==result_i[selected_result].token[0]')}
MODELS=['step','base','reach',*MUTATIONS,'repair']
PROOF_TOOL_REVISION='83320dc12'

def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def digest(b):return hashlib.sha256(b).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def fp(x):return digest(json.dumps(x,sort_keys=True,separators=(',',':')).encode())
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def packed(p,b):Path(p).write_bytes(gzip.compress(b,mtime=0))

def mutation(name):
 s=(ROOT/RTL).read_text();old,new=MUTATIONS[name]
 if s.count(old)!=1:raise ValueError('Production mutation anchor changed: '+name)
 return s.replace(old,new)

def config(name):
 reach=name=='reach' or name in MUTATIONS
 top='cpu09_backlog7_reach' if reach else 'cpu09_backlog7_properties'
 harness='reach.sv' if reach else 'properties.sv'
 param=' -G BASE=1' if name=='base' else (' -G CHECK='+str(list(MUTATIONS).index(name)+1) if name in MUTATIONS else '')
 backend=rel(OUT/(name+'.sv')) if name in MUTATIONS else RTL
 return {'top':top,'frontend':'read_slang -D SYNTHESIS --top '+top+param+' '+
         ' '.join(['cores/cpu09/rtl/cpu05_pkg.sv','cores/cpu09/rtl/cpu08_pkg.sv',backend,rel(OUT/harness)]),
         'clear_output_ports':True,'arbitrary_initial_state':name in ['step','repair'],
         'initializer_prefix':rel(BUILD/name),
         'passes':'opt; memory_map; opt; wreduce; opt; async2sync; dffunmap; opt_clean; write_smt2 -wires '+rel(BUILD/(name+'.smt2'))}

def selections():
 return {f'select-{i:02d}.smtc':'always\nassume (= [property_select] #b'+format(i,'06b')+')\n' for i in range(len(INVARIANTS)+len(PROPERTIES))}
def inputs():
 ps={SELF,OUT/'README.md',OUT/'properties.sv',OUT/'reach.sv',ROOT/RTL,
     ROOT/'cores/cpu09/rtl/cpu05_pkg.sv',ROOT/'cores/cpu09/rtl/cpu08_pkg.sv'}
 ps|={OUT/(n+'.sv') for n in MUTATIONS}|{OUT/(n+'.script.json') for n in MODELS}|{OUT/n for n in selections()}
 return {rel(p):sha(p) for p in sorted(ps)}
def specs():
 out=[('reset-base','base','base',2,None)]
 out += [(f'inductive-{i:02d}-{n}','step','step',1,i) for i,n in enumerate(INVARIANTS)]
 out += [(f'consequence-{i:02d}-{n}','step','step',1,len(INVARIANTS)+i) for i,n in enumerate(PROPERTIES)]
 out += [(f'cover-{i:02d}-{n}',f'cover-{i:02d}','cover',40,i) for i,n in enumerate(COVERS)]
 out += [(n,n,'negative',32,None) for n in MUTATIONS]
 out += [('repaired-map-clear','repair','step',1,17),('repaired-lifetime','repair','step',1,7)]
 return out
SPECS=specs()

def project_cover(raw,index):
 top='cpu09_backlog7_reach';marker='; yosys-smt2-topmod '+top
 if raw.count('; yosys-smt2-wire witness 16')!=1 or raw.count('; yosys-smt2-wire rst 1')!=1 or raw.count(marker)!=1:
  raise ValueError('Compiled reachability observer changed')
 # Only the selected cover predicate changes. State/transition/assumptions and
 # the source-defined 16-bit sticky witness remain byte-for-byte identical.
 s=re.sub(r'^; yosys-smt2-cover .+\n','',raw,flags=re.M)
 extra='; yosys-smt2-cover 16 source_witness_'+str(index)+' reset_reachable_source_witness_'+str(index)+'\n'+\
  '(define-fun |'+top+'_c 16| ((state |'+top+'_s|)) Bool (and (|'+top+'_n rst| state) '+\
  '(= ((_ extract '+str(index)+' '+str(index)+') (|'+top+'_n witness| state)) #b1)))\n'
 return s.replace(marker,extra+marker)

def metadata(raw):
 return {'counts':{k:len(re.findall(r'^; yosys-smt2-'+k+r' ',raw,re.M)) for k in ['input','anyseq','assert','assume','cover']},
  'input_widths':{n:int(w) for n,w in re.findall(r'^; yosys-smt2-input (\S+) (\d+)$',raw,re.M)}}

def model_check(row,name):
 cfg=config(name);log=OUT/(name+'-emit.log.gz');archive=OUT/(name+'.smt2.gz')
 raw=gzip.decompress(archive.read_bytes());s=gzip.decompress(log.read_bytes()).decode();cmd=row['command']
 if row['name']!=name or row['exit_code']!=0 or len(cmd)!=5 or Path(cmd[0]).name not in ['python','python3'] or cmd[1:]!=[rel(SELF),'worker','--script',rel(OUT/(name+'.script.json'))]:raise ValueError('Wrong model invocation')
 if read(OUT/(name+'.script.json'))!=cfg or row['script_sha256']!=sha(OUT/(name+'.script.json')):raise ValueError('Changed source elaboration')
 if row['log_sha256']!=sha(log) or row['archive_sha256']!=sha(archive) or row['raw_sha256']!=digest(raw) or row['raw_bytes']!=len(raw):raise ValueError('Changed model/compiler archive')
 if row['source_hashes']!=inputs():raise ValueError('Changed actual source compilation inputs')
 if not s.startswith('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+row['script_sha256']+'\n') or 'PYOSYS Yosys 0.71+40 (git sha1 '+PROOF_TOOL_REVISION not in s or 'Creating SMT-LIBv2 representation of module '+cfg['top']+'.' not in s or re.search(r'ERROR:|Traceback',s):raise ValueError('Incomplete source compilation')
 m=metadata(raw.decode())
 if row['metadata']!=m or m['counts']['anyseq']!=0:raise ValueError('Changed symbolic model')
 expected=(0,2,16) if name=='reach' else ((1,2,0) if name in MUTATIONS else (1,1 if name=='base' else 2,0))
 if tuple(m['counts'][k] for k in ['assert','assume','cover'])!=expected:raise ValueError('Changed assertions/assumptions')
 if name in ['step','repair']:
  if m['input_widths']!={'clk_i':1,'property_select':6,'offer':2,'supplied_operation':726,'unit_ready':5,'response':2655,'commit':1,'flush':1,'observed_register':5}:raise ValueError('Safety inputs lost symbolic freedom')
  if raw.decode().splitlines().count('(define-fun |cpu09_backlog7_properties_i| ((state |cpu09_backlog7_properties_s|)) Bool true)')!=1:raise ValueError('Inductive premise is not arbitrary state')
  before=gzip.decompress((OUT/(name+'-initialized.il.gz')).read_bytes())
  after=gzip.decompress((OUT/(name+'-arbitrary.il.gz')).read_bytes())
  transformed,n=re.subn(rb'^[ \t]*attribute \\init [^\n]*\n',b'',before,flags=re.M)
  if n==0 or transformed!=after or row['initializer_transform']!={'before_sha256':digest(before),'after_sha256':digest(after),'removed_initializers':n}:raise ValueError('Initial-state transformation changed transition logic')

def command(spec,python,smtbmc,solver='yices'):
 name,model,kind,depth,index=spec
 cmd=[python,smtbmc,'-s',solver,'--unroll','--presat','--noprogress','--timeout','180']
 if kind=='cover':cmd+=['-c']
 cmd+=['-t',str(depth)]
 if kind=='step':cmd+=['--smtc',rel(OUT/f'select-{index:02d}.smtc')]
 if kind in ['cover','negative']:cmd+=['--dump-vcd',rel(OUT/(name+'-%.vcd'))]
 return cmd+[rel(BUILD/(model+'.smt2'))]

def witness_mask(path,signal='witness'):
 scopes=[];ids=set();mask=0
 for line in Path(path).read_text().splitlines():
  t=line.split()
  if len(t)>2 and t[0]=='$scope':scopes.append(t[2])
  elif t and t[0]=='$upscope':scopes.pop()
  elif len(t)>4 and t[0]=='$var' and t[4]==signal and scopes==['cpu09_backlog7_reach']:ids.add(t[3])
  elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:mask|=int(t[0][1:],2)
 return mask

def run_check(row,spec):
 name,model,kind,depth,index=spec;log=OUT/(name+'.log');s=log.read_text();cmd=row['command'];archive=OUT/(model+'.smt2.gz')
 raw=gzip.decompress(archive.read_bytes());identity={'path':rel(BUILD/(model+'.smt2')),'sha256':digest(raw),'bytes':len(raw),'archive':rel(archive),'archive_sha256':sha(archive)}
 if len(cmd)<4 or Path(cmd[0]).name not in ['python','python3'] or Path(cmd[1]).name!='yosys-smtbmc' or cmd!=command(spec,cmd[0],cmd[1],cmd[3]):raise ValueError('Wrong solver command')
 if row['name']!=name or row['model']!=model or row['kind']!=kind or row['exit_code']!=(1 if kind=='negative' else 0) or row['log_sha256']!=sha(log):raise ValueError('Wrong solver result')
 if row['input_before']!=identity or row['input_after']!=identity:raise ValueError('Solver did not consume frozen actual model')
 if row['source_hashes']!=inputs():raise ValueError('Changed proof inputs')
 if not s.startswith('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(identity,sort_keys=True)+'\n'):raise ValueError('Solver input/log binding differs')
 if 'Solver: '+cmd[3] not in s or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable',s,re.I):raise ValueError('Incomplete or vacuous solver result')
 if kind=='negative':
  if s.count('Status: FAILED')!=1 or 'BMC failed!' not in s or 'Assert failed in cpu09_backlog7_reach' not in s:raise ValueError('Missing semantic RTL counterexample')
 elif s.count('Status: PASSED')!=1 or 'Status: FAILED' in s:raise ValueError('Missing proved obligation')
 if kind in ['step','base'] and len(re.findall(r'Checking assertions in step \d+\.\.',s))!=depth:raise ValueError('Wrong induction/base depth')
 ws=sorted(OUT.glob(name+'-*.vcd')) if kind in ['cover','negative'] else []
 if row['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Missing/changed witness')
 if kind=='cover' and (s.count('Reached cover statement in step')!=1 or not any(witness_mask(p)&(1<<index) for p in ws)):raise ValueError('Missing selected reset-reachable antecedent')
 if kind=='negative' and (len(ws)!=1 or witness_mask(ws[0],'detected')!=1):raise ValueError('Missing exact RTL defect observation')

def environment():
 return dict(os.environ,PYTHONPATH=str(ROOT/'.tools/formal')+':'+str(ROOT/'.tools/formal/pyosys/share/python3'),
  PATH=str(ROOT/'.tools/formal/bin')+':'+str(ROOT/'.tools/python/bin')+':'+os.environ['PATH'])
def prepare(a):
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
 for n in MUTATIONS:(OUT/(n+'.sv')).write_text(mutation(n))
 for n,s in selections().items():(OUT/n).write_text(s)
 for n in MODELS:write(OUT/(n+'.script.json'),config(n))
 before=inputs();models=[]
 for name in MODELS:
  receipt=OUT/(name+'-model.json')
  if a.resume and receipt.exists() and read(receipt).get('source_hashes')==before:
   row=read(receipt);model_check(row,name);(BUILD/(name+'.smt2')).write_bytes(gzip.decompress((OUT/(name+'.smt2.gz')).read_bytes()));models.append(row);continue
  print('ELABORATE '+name,flush=True);cmd=[sys.executable,rel(SELF),'worker','--script',rel(OUT/(name+'.script.json'))]
  log=BUILD/(name+'-emit.log')
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+sha(OUT/(name+'.script.json'))+'\n');f.flush()
   run=subprocess.run(cmd,cwd=ROOT,env=environment(),stdout=f,stderr=subprocess.STDOUT,timeout=600)
  packed(OUT/(name+'-emit.log.gz'),log.read_bytes())
  if run.returncode:raise ValueError('Elaboration failed: '+name)
  raw=(BUILD/(name+'.smt2')).read_bytes();archive=OUT/(name+'.smt2.gz');packed(archive,raw)
  row={'name':name,'command':cmd,'exit_code':0,'script_sha256':sha(OUT/(name+'.script.json')),
   'log_sha256':sha(OUT/(name+'-emit.log.gz')),'archive_sha256':sha(archive),'raw_sha256':digest(raw),'raw_bytes':len(raw),
   'metadata':metadata(raw.decode()),'source_hashes':before}
  if name in ['step','repair']:
   init=(BUILD/(name+'-initialized.il')).read_bytes();uninit=(BUILD/(name+'-arbitrary.il')).read_bytes()
   packed(OUT/(name+'-initialized.il.gz'),init);packed(OUT/(name+'-arbitrary.il.gz'),uninit)
   row['initializer_transform']={'before_sha256':digest(init),'after_sha256':digest(uninit),'removed_initializers':len(re.findall(rb'^[ \t]*attribute \\init [^\n]*\n',init,re.M))}
  model_check(row,name);write(receipt,row);models.append(row)
 for i in range(len(COVERS)):
  raw=project_cover(gzip.decompress((OUT/'reach.smt2.gz').read_bytes()).decode(),i).encode()
  packed(OUT/(f'cover-{i:02d}.smt2.gz'),raw);(BUILD/(f'cover-{i:02d}.smt2')).write_bytes(raw)
 if before!=inputs():raise ValueError('Sources changed during compilation')
 smtbmc=ROOT/a.smtbmc;solver=ROOT/'.tools/formal/bin/yices-smt2'
 tools_used={rel(p):sha(p) for p in [smtbmc,ROOT/'.tools/formal/pyosys/libyosys.so',ROOT/'.tools/formal/pyosys/share/python3/smtio.py',solver]}
 write(OUT/'prepared.json',{'models':models,'source_hashes':before,'tool_hashes':tools_used,
  'tool_versions':{'yosys':'0.71+40 (83320dc12)','smtbmc_source_revision':PROOF_TOOL_REVISION,'yices':subprocess.check_output([str(solver),'--version'],text=True).strip()}})
 print('PREPARED CPU09 frozen actual-source proof models',flush=True)

def identity(model):
 raw=BUILD/(model+'.smt2');archive=OUT/(model+'.smt2.gz')
 if raw.read_bytes()!=gzip.decompress(archive.read_bytes()):raise ValueError('Raw/archive model differs before solver use')
 return {'path':rel(raw),'sha256':sha(raw),'bytes':raw.stat().st_size,'archive':rel(archive),'archive_sha256':sha(archive)}
def execute_one(a,spec):
 name,model,kind,depth,index=spec;receipt=OUT/(name+'-run.json');before=inputs()
 if a.resume and receipt.exists() and read(receipt).get('source_hashes')==before:
  row=read(receipt);run_check(row,spec);print('REUSE '+name,flush=True);return row
 print('SOLVE '+name,flush=True);cmd=command(spec,sys.executable,a.smtbmc);log=OUT/(name+'.log')
 for p in OUT.glob(name+'-*.vcd'):p.unlink()
 pre=identity(model);started=now()
 with log.open('w') as f:
  f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(pre,sort_keys=True)+'\n');f.flush()
  run=subprocess.run(cmd,cwd=ROOT,env=environment(),stdout=f,stderr=subprocess.STDOUT,timeout=210)
 post=identity(model)
 row={'name':name,'model':model,'kind':kind,'command':cmd,'exit_code':run.returncode,
  'log_sha256':sha(log),'input_before':pre,'input_after':post,'source_hashes':before,
  'started_utc':started,'finished_utc':now(),
  'witness_hashes':{rel(p):sha(p) for p in sorted(OUT.glob(name+'-*.vcd'))}}
 write(receipt,row);run_check(row,spec)
 if before!=inputs():raise ValueError('Sources changed during solver query')
 print('PASS '+name,flush=True);return row
def queries(a):
 prepared=read(OUT/'prepared.json')
 if prepared['source_hashes']!=inputs():raise ValueError('Shared proof preparation changed')
 selected=[s for s in SPECS if any(fnmatch.fnmatchcase(s[0],p) for p in a.select.split(','))]
 if not selected:raise ValueError('No proof queries selected')
 # Each independent query consumes immutable models and has its own input/log
 # fingerprint, result gate and (where applicable) reset-reachable witness.
 with ThreadPoolExecutor(max_workers=a.jobs) as pool:list(pool.map(lambda s:execute_one(a,s),selected))

def cells():
 return {'reset-establishes-invariant':1,**{'induction/'+n:1 for n in INVARIANTS},
  **{'consequence/'+n:1 for n in PROPERTIES},**{'cover/'+n:1 for n in COVERS},
  **{'actual-rtl-negative/'+n:1 for n in MUTATIONS},'repaired/map-clear':1,'repaired/lifetime':1}
def check(data=None,quiet=False):
 d=read(OUT/'results.json') if data is None else data
 if d.get('cpu')!=9 or d.get('status')!='pass' or d.get('requirements_closed')!=['CPU09-G008'] or d['source_hashes']!=inputs():raise ValueError('Stale/wrong CPU09 formal closure')
 for n in MUTATIONS:
  if (OUT/(n+'.sv')).read_text()!=mutation(n):raise ValueError('Wrong production mutation')
 for n,s in selections().items():
  if (OUT/n).read_text()!=s:raise ValueError('Property selection changed')
 if [m['name'] for m in d['models']]!=MODELS or [r['name'] for r in d['runs']]!=[s[0] for s in SPECS]:raise ValueError('Incomplete actual-source proof inventory')
 for row,n in zip(d['models'],MODELS):model_check(row,n)
 source=gzip.decompress((OUT/'reach.smt2.gz').read_bytes()).decode()
 for i in range(len(COVERS)):
  if gzip.decompress((OUT/(f'cover-{i:02d}.smt2.gz')).read_bytes()).decode()!=project_cover(source,i):raise ValueError('Cover projection changed transition logic')
 for row,s in zip(d['runs'],SPECS):run_check(row,s)
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']:raise ValueError('Missing proof obligation')
 if d['tool_versions'].get('yosys')!='0.71+40 (83320dc12)' or d['tool_versions'].get('smtbmc_source_revision')!=PROOF_TOOL_REVISION or 'Yices 2.6.5' not in d['tool_versions'].get('yices',''):raise ValueError('Wrong formal toolchain')
 if not quiet:print('PASS CPU09-G008: reset + 21 inductive conjuncts + 15 consequences + 16 reached covers + 2 actual RTL negatives and repaired proofs; explicit fair-service rank')
 return d

def finish():
 p=read(OUT/'prepared.json');d={**p,'schema_version':1,'cpu':9,'status':'pass','requirements_closed':['CPU09-G008'],
  'runs':[read(OUT/(s[0]+'-run.json')) for s in SPECS],'cells':cells(),'defined':len(cells()),'unhit':[],
  'scope':'Actual unchanged CPU9 backend with two circular entries, four architectural names per integer/FP namespace and six allocated lifetimes. Both allocation/retirement lanes, all five FU ports, full64-bit values and identity comparisons. Reset base plus every conjunct of the same invariant and fifteen transition consequences establish reduced inductive safety for arbitrary result/service delays. Sixteen reset-reachable witnesses include existing-younger-map retention, both namespaces, physical-slot reuse, completion holes and stale replies. Separate finite rank and round-robin implications establish eventual drain under stated request/result/retirement fairness. Two actual source mutations fail at independent map/lifetime observers and unchanged-source implications pass. No unbounded token exhaustion, unrestricted geometry, ISA or physical signoff claim.'}
 check(d,quiet=True);write(OUT/'results.json',d)
 row=copy.deepcopy(next(x for x in read(ROOT/'cores/cpu09/verification/requirements.json')['requirements'] if x['id']=='CPU09-G008'))
 names=sorted(d['cells']);path=rel(OUT/'results.json')
 row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':d['scope']}],
  interaction_evidence=[{'interaction':x,'path':path,'required_cells':names,'hit_cells':names} for x in row['required_interactions']])
 write(OUT/'proposed-rows.json',[row]);check()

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
  else:raise ValueError('Damaged proof evidence accepted')
 print('PASS CPU09 formal damaged-record controls='+str(len(bad)))

if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','prepare','queries','finish','check','self-test','worker'])
 p.add_argument('--script');p.add_argument('--smtbmc',default='.tools/formal/yosys-smtbmc');p.add_argument('--resume',action='store_true')
 p.add_argument('--select',default='*');p.add_argument('--jobs',type=int,default=2);a=p.parse_args()
 if a.action=='worker':
  from pyosys import libyosys as y
  cfg=read(ROOT/a.script);print('PYOSYS '+y.yosys_maybe_version(),flush=True);print('FRONTEND '+cfg['frontend'],flush=True)
  d=y.Design();y.run_pass(cfg['frontend'],d)
  for w in d.top_module().wires_.values():
   if w.port_output:w.port_output=False;w.port_id=0
  d.top_module().fixup_ports()
  if cfg['arbitrary_initial_state']:
   y.run_pass('write_rtlil '+cfg['initializer_prefix']+'-initialized.il',d)
   y.run_pass('setattr -unset init w:*',d)
   y.run_pass('write_rtlil '+cfg['initializer_prefix']+'-arbitrary.il',d)
  y.run_pass(cfg['passes'],d)
 elif a.action=='run':prepare(a);queries(a);finish()
 elif a.action=='prepare':prepare(a)
 elif a.action=='queries':queries(a)
 elif a.action=='finish':finish()
 elif a.action=='check':check()
 else:self_test()
