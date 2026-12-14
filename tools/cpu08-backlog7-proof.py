#!/usr/bin/env python3
"""Complete actual CPU8 induction with exact arithmetic and named-bit covers."""
from __future__ import annotations
import argparse,copy,fnmatch,gzip,hashlib,importlib.util,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog7/proof';BUILD=ROOT/'build/cpu08/backlog7/proof'
spec=importlib.util.spec_from_file_location('cpu08_original_frontend',ROOT/'tools/cpu08-backlog7-formal.py');base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
MODELS=base.MODELS;PAT=r'\(bvsrem (.+?) #b00000000000000000000000000000101\)'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def raw(n):return gzip.decompress((base.OUT/(n+'.smt2.gz')).read_bytes()).decode()
def packed(p,text):Path(p).write_bytes(gzip.compress(text.encode(),mtime=0))
def algebra():return '(set-logic QF_BV)\n(declare-fun operand () (_ BitVec 4))\n(assert (not (= (bvsrem (concat #b'+'0'*28+' operand) #b00000000000000000000000000000101) (concat #b'+'0'*28+' (bvurem operand #b0101)))))\n(check-sat)\n'
def components(text):
 tops=re.findall(r'^; yosys-smt2-module (\S+)$',text,re.M)
 if len(tops)!=1:raise ValueError('Changed compiled hierarchy')
 top=tops[0];exprs=re.findall(PAT,text)
 if len(exprs)!=6:raise ValueError('Changed actual six-expression modulo inventory')
 for e in exprs[:5]:
  if not re.fullmatch(r'\(concat #b0{28,29} \(\|'+re.escape(top)+r'#\d+\| state\)\)',e):raise ValueError('Original operand is not a literal zero extension')
 return top,exprs
def substitute(text,count=0):
 components(text)
 return re.sub(PAT,lambda m:'(concat #b'+'0'*28+' (bvurem ((_ extract 3 0) '+m[1]+') #b0101))',text,count=count)
def cone(text):
 top,exprs=components(text);partial=substitute(text,5);defs={};pattern=r'\|'+re.escape(top)+r'#\d+\|'
 for line in partial.splitlines():
  m=re.match(r'\((?:declare|define)-fun ('+pattern+r') ',line)
  if m:defs[m[1]]=line
 required=set();queue=re.findall(pattern,' '.join(exprs))
 while queue:
  n=queue.pop()
  if n in required:continue
  required.add(n);queue+=re.findall(pattern,defs[n])[1:]
 selected='\n'.join(line for n,line in defs.items() if n in required)
 return '(set-logic QF_UFBV)\n(declare-sort |'+top+'_s| 0)\n'+selected+'\n(declare-fun proof_state () |'+top+'_s|)\n(assert (not (and '+' '.join('(= ((_ extract 31 4) '+e.replace(' state',' proof_state')+') #b'+'0'*28+')' for e in exprs)+')))\n(check-sat)\n'
def projected(bit):
 s=substitute(raw('cover'));top='cpu08_backlog7_cover'
 if s.count('; yosys-smt2-wire witness 13')!=1 or s.count('; yosys-smt2-wire rst 1')!=1:raise ValueError('Missing named source witness/reset vector')
 s=re.sub(r'^; yosys-smt2-cover .+\n','',s,flags=re.M);marker='; yosys-smt2-topmod '+top
 if s.count(marker)!=1:raise ValueError('Changed generated model tail')
 extra='; yosys-smt2-cover 13 source_witness_'+str(bit)+' reset_reachable_source_witness_'+str(bit)+'\n(define-fun |'+top+'_c 13| ((state |'+top+'_s|)) Bool (and (|'+top+'_n rst| state) (= ((_ extract '+str(bit)+' '+str(bit)+') (|'+top+'_n witness| state)) #b1)))\n'
 return s.replace(marker,extra+marker)
def fair_stimulus():return 'always\nassume (= [program_kind] #b000)\nassume (= [offer] #b11)\nassume (= [accept_unit] #b11111)\nassume (= [complete_unit] #b11111)\nassume [commit]\nassume (not [flush])\nassume (= [symbolic_data] #b00000101)\n'
def retention():return 'always 1\nassume (=> [-1:rst] (= (bvand (bvand [-1:pending_valid] [-1:complete_unit]) (bvand (bvnot [-1:result_ready]) (bvnot [complete_unit]))) #b00000))\n'
def retained(path):
 scopes=[];ids={};values={};states=[];time=None
 for line in Path(path).read_text().splitlines():
  t=line.split()
  if t and t[0]=='$scope':scopes.append(t[2])
  elif t and t[0]=='$upscope':scopes.pop()
  elif len(t)>4 and t[0]=='$var' and len(scopes)==1 and t[4] in ['pending_valid','complete_unit','result_ready','rst']:ids[t[3]]=t[4]
  elif line.startswith('#'):
   if time is not None and time%10==0:states.append(values.copy())
   time=int(line[1:])
  elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:values[ids[t[1]]]=int(t[0][1:],2)
 if time is not None and time%10==0:states.append(values.copy())
 if set(ids.values())!={'pending_valid','complete_unit','result_ready','rst'} or len(states)<2:raise ValueError('Missing FU retention witness signals')
 for a,b in zip(states,states[1:]):
  if a.get('rst') and ((a['pending_valid']&a['complete_unit']&~a['result_ready'])&~b['complete_unit']):raise ValueError('Witness withdrew an unaccepted completion')
def specs():
 r=[('reset-base','base','base',2,None)]
 r += [(f'cover-{i:02d}-{n}',f'cover-bit-{i:02d}','cover',40,i) for i,n in enumerate(base.COVERS)]
 r += [(f'inductive-{i:02d}-{n}','step','step',1,i) for i,n in enumerate(base.INVARIANTS)]
 r += [(f'consequence-{i:02d}-{n}','step','step',1,22+i) for i,n in enumerate(base.PROPERTIES)]
 r += [(n,n,'negative',24,None) for n in base.MUTATIONS]
 r += [('repaired-'+str(i),'repair','step',1,i) for i in [13,23,11]]
 return r
SPECS=specs()
def inputs():
 ps={SELF,OUT/'README.md',OUT/'algebra.smt2',OUT/'fair-drain.smtc',OUT/'result-retention.smtc'}|{OUT/(n+'-operand-bounds.smt2') for n in MODELS}
 return base.inputs()|{rel(p):sha(p) for p in sorted(ps)}
def command(s,python,smtbmc,solver='yices'):
 name,model,kind,depth,index=s;cmd=[python,smtbmc,'-s',solver,'--unroll','--presat','--noprogress','--timeout','300']
 if kind=='cover':cmd+=['-c']
 if kind in ['cover','negative']:cmd+=['--smtc',rel(OUT/'result-retention.smtc')]
 cmd+=['-t',str(depth)]
 if kind=='step':cmd+=['--smtc',rel(base.OUT/(f'select-{index:02d}.smtc'))]
 if kind=='cover' and index==10:cmd+=['--smtc',rel(OUT/'fair-drain.smtc')]
 if kind in ['cover','negative']:cmd+=['--dump-vcd',rel(OUT/(name+'-%.vcd'))]
 return cmd+[rel(BUILD/(model+'.smt2'))]
def inspect_math(row,name):
 p=OUT/(name+'.smt2');log=OUT/(name+'.log');cmd=row['command'];text=log.read_text()
 if row['name']!=name or len(cmd)!=2 or Path(cmd[0]).name!='yices-smt2' or cmd[1]!=rel(p) or row['exit_code']!=0 or row['input_sha256']!=sha(p) or row['log_sha256']!=sha(log):raise ValueError('Wrong exact arithmetic theorem record')
 if text!='COMMAND '+json.dumps(cmd)+'\nINPUT_SHA256 '+sha(p)+'\nunsat\n':raise ValueError('Arithmetic theorem was not proved')
def inspect_run(row,s):
 name,model,kind,depth,index=s;cmd=row['command'];p=OUT/(name+'.log');text=p.read_text();expected=1 if kind=='negative' else 0
 if len(cmd)<2 or Path(cmd[0]).name not in ['python','python3'] or Path(cmd[1]).name!='yosys-smtbmc' or cmd[3] not in ['yices','z3'] or cmd!=command(s,cmd[0],cmd[1],cmd[3]):raise ValueError('Changed proof command/domain')
 if row['name']!=name or row['model']!=model or row['exit_code']!=expected or row['log_sha256']!=sha(p):raise ValueError('Wrong proof outcome')
 if not text.startswith('COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+sha(OUT/(model+'.smt2.gz'))+'\n'):raise ValueError('Changed solver/model binding')
 if ('Solver: '+cmd[3]) not in text or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover',text,re.I):raise ValueError('Incomplete solver result')
 if kind=='negative':
  if text.count('Status: FAILED')!=1 or 'BMC failed!' not in text or 'Assert failed in cpu08_backlog7_negative' not in text:raise ValueError('Mutation lacks semantic counterexample')
 elif text.count('Status: PASSED')!=1 or 'Status: FAILED' in text:raise ValueError('Missing completed proof')
 if kind in ['base','step'] and len(re.findall(r'Checking assertions in step \d+\.\.',text))!=depth:raise ValueError('Incorrect implication/reset depth')
 ws=sorted(OUT.glob(name+'-*.vcd')) if kind in ['cover','negative'] else []
 if row['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Missing/changed proof witness')
 for p in ws:retained(p)
 if kind=='cover':
  mask=0
  for p in ws:mask|=base.witness_mask(p,'cpu08_backlog7_cover')
  if text.count('Reached cover statement in step')!=1 or not mask&(1<<index):raise ValueError('Selected named source witness was not reached')
 if kind=='negative' and (len(ws)!=1 or base.witness_mask(ws[0],'cpu08_backlog7_negative','detected')!=1):raise ValueError('Missing actual defect trace')
def arbitrary_initial(n):
 if n in ['step','repair']:
  top=base.config(n)[0];expected='(define-fun |'+top+'_i| ((state |'+top+'_s|)) Bool true)'
  if raw(n).splitlines().count(expected)!=1:raise ValueError('Inductive implication has a restricted initial state')
def cells():return base.cells()|{'induction/arbitrary-current-state':1,'arithmetic/zero-extended-remainder-equivalence':1,**{'arithmetic/'+n+'/all-six-original-operand-bounds':6 for n in MODELS}}
def check(data=None,quiet=False):
 d=read(OUT/'results.json') if data is None else data
 if d.get('cpu')!=8 or d.get('status')!='pass' or d.get('requirements_closed')!=['CPU08-G008'] or d['source_hashes']!=inputs():raise ValueError('Stale/wrong CPU8 source-bound proof claim')
 if (OUT/'algebra.smt2').read_text()!=algebra() or (OUT/'fair-drain.smtc').read_text()!=fair_stimulus() or (OUT/'result-retention.smtc').read_text()!=retention():raise ValueError('Changed theorem or cover stimulus')
 if [r['name'] for r in d['frontends']]!=MODELS:raise ValueError('Missing actual-source model')
 for row,n in zip(d['frontends'],MODELS):
  base.model_check(row,n);arbitrary_initial(n)
  if row['input_fingerprint']!=base.fp(base.inputs()):raise ValueError('Original frontend source fingerprint changed')
  if gzip.decompress((OUT/(n+'.smt2.gz')).read_bytes()).decode()!=substitute(raw(n)) or (OUT/(n+'-operand-bounds.smt2')).read_text()!=cone(raw(n)):raise ValueError('Changed exact arithmetic transformation/provenance')
 for i in range(13):
  if gzip.decompress((OUT/(f'cover-bit-{i:02d}.smt2.gz')).read_bytes()).decode()!=projected(i):raise ValueError('Cover projection changed state/assumptions or selected wrong witness')
 expected_math=['algebra']+[n+'-operand-bounds' for n in MODELS]
 if [r['name'] for r in d['math']]!=expected_math or [r['name'] for r in d['runs']]!=[s[0] for s in SPECS]:raise ValueError('Incomplete executed inventory')
 for row,n in zip(d['math'],expected_math):inspect_math(row,n)
 for row,s in zip(d['runs'],SPECS):inspect_run(row,s)
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']:raise ValueError('Missing original obligation')
 if not quiet:print('PASS CPU08-G008: exact arithmetic, reset,22 inductive conjuncts,12 consequences,13 named reset covers,3 actual RTL negatives and repaired implications; eventual-service rank')
 return d
def run(a):
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True);frontends=[]
 env=dict(os.environ,PYTHONPATH=a.yosys_pythonpath+':'+a.yosys_pythonpath+'/pyosys/share/python3',PATH=str(Path(a.yices).parent)+':'+str(Path(a.z3).parent)+':'+os.environ['PATH'])
 for n in MODELS:
  row=read(base.OUT/(n+'-model.json'))
  if a.rebuild:
   base.BUILD.mkdir(parents=True,exist_ok=True)
   log=base.BUILD/(n+'-emit.log');cmd=[sys.executable,*row['command'][1:]]
   row['command']=cmd
   with log.open('w') as f:
    f.write('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+row['script_sha256']+'\n');f.flush();r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=600)
   if r.returncode:raise ValueError('Original frontend rebuild failed')
   (base.OUT/(n+'-emit.log.gz')).write_bytes(gzip.compress(log.read_bytes(),mtime=0));(base.OUT/(n+'.smt2.gz')).write_bytes(gzip.compress((base.BUILD/(n+'.smt2')).read_bytes(),mtime=0))
   row.update(log_sha256=sha(base.OUT/(n+'-emit.log.gz')),model_sha256=sha(base.OUT/(n+'.smt2.gz')),metadata=base.metadata(n));write(base.OUT/(n+'-model.json'),row)
  base.model_check(row,n);arbitrary_initial(n)
  if row['input_fingerprint']!=base.fp(base.inputs()):raise ValueError('Original source compilation snapshot changed')
  frontends.append(row);normal=substitute(raw(n));packed(OUT/(n+'.smt2.gz'),normal);(BUILD/(n+'.smt2')).write_text(normal);(OUT/(n+'-operand-bounds.smt2')).write_text(cone(raw(n)))
 (OUT/'algebra.smt2').write_text(algebra());(OUT/'fair-drain.smtc').write_text(fair_stimulus());(OUT/'result-retention.smtc').write_text(retention())
 for i in range(13):s=projected(i);packed(OUT/(f'cover-bit-{i:02d}.smt2.gz'),s);(BUILD/(f'cover-bit-{i:02d}.smt2')).write_text(s)
 before=inputs();math=[];runs=[]
 for n in ['algebra']+[v+'-operand-bounds' for v in MODELS]:
  cmd=[a.yices,rel(OUT/(n+'.smt2'))];log=OUT/(n+'.log');print('PROVE '+n,flush=True)
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nINPUT_SHA256 '+sha(OUT/(n+'.smt2'))+'\n');f.flush();r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=60)
  row={'name':n,'command':cmd,'exit_code':r.returncode,'input_sha256':sha(OUT/(n+'.smt2')),'log_sha256':sha(log)};inspect_math(row,n);math.append(row)
 write(OUT/'prepared.json',{'source_hashes':before,'frontends':frontends,'math':math})
 if a.action=='prepare':print('PREPARED CPU8 immutable source models and arithmetic theorems',flush=True);return
 execute_queries(a,SPECS);finish()
def environment(a):return dict(os.environ,PYTHONPATH=a.yosys_pythonpath+':'+a.yosys_pythonpath+'/pyosys/share/python3',PATH=str(Path(a.yices).parent)+':'+str(Path(a.z3).parent)+':'+os.environ['PATH'])
def execute_queries(a,selected):
 before=inputs();runs=[];env=environment(a)
 if read(OUT/'prepared.json')['source_hashes']!=before:raise ValueError('Shared proof preparation changed')
 for s in selected:
  name,model,kind,depth,index=s;receipt=OUT/(name+'-run.json')
  if a.resume and receipt.exists():
   row=read(receipt)
   if row.get('input_fingerprint')==base.fp(before):inspect_run(row,s);runs.append(row);continue
  cmd=command(s,sys.executable,a.smtbmc,a.solver);log=OUT/(name+'.log');print('SOLVE '+name,flush=True)
  for p in OUT.glob(name+'-*.vcd'):p.unlink()
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+sha(OUT/(model+'.smt2.gz'))+'\n');f.flush();r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=360)
  ws=sorted(OUT.glob(name+'-*.vcd')) if kind in ['cover','negative'] else []
  row={'name':name,'model':model,'command':cmd,'exit_code':r.returncode,'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in ws},'input_fingerprint':base.fp(before)}
  inspect_run(row,s);runs.append(row);write(receipt,row)
 if before!=inputs():raise ValueError('Proof inputs changed during query execution')
 print('COMPLETE CPU8 selected queries='+str(len(runs)),flush=True)
 return runs
def finish():
 prepared=read(OUT/'prepared.json');before=inputs();frontends=prepared['frontends'];math=prepared['math']
 if prepared['source_hashes']!=before:raise ValueError('Shared proof preparation changed')
 runs=[read(OUT/(q[0]+'-run.json')) for q in SPECS]
 for r,q in zip(runs,SPECS):inspect_run(r,q)
 d={'schema_version':1,'cpu':8,'status':'pass','requirements_closed':['CPU08-G008'],'source_hashes':before,'frontends':frontends,'math':math,'runs':runs,'cells':cells(),'defined':len(cells()),'unhit':[],
 'scope':'Actual production backend: two circular entries, four names per integer/FP namespace, six allocated lifetimes, all five FU ports, both lanes and full64-bit data/identities. Exact arithmetic equivalence/domain lemmas justify only remainder-operator normalization. Reset plus22 complete invariant-preservation implications and12 consequences prove safety under arbitrary service/completion delays.13 individually reached named source witnesses prevent vacuity. Natural-number rank and round-robin implications prove drain under explicit eventual FU/memory/retirement service and stable-response fairness. Three actual RTL counterexamples and unchanged-source repair implications. No unrestricted geometry/token-wrap/ISA/physical signoff.'}
 write(OUT/'results.json',d);check();proposal(d)
def proposal(d):
 row=copy.deepcopy(next(r for r in read(ROOT/'cores/cpu08/verification/requirements.json')['requirements'] if r['id']=='CPU08-G008'));path=rel(OUT/'results.json');c=sorted(d['cells'])
 row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':d['scope']}],interaction_evidence=[{'interaction':t,'path':path,'required_cells':c,'hit_cells':c} for t in row['required_interactions']]);row.pop('documentary',None);write(OUT/'proposed-rows.json',[row])
def self_test():
 d=check(quiet=True);bad=[]
 for k,v in [('status','open'),('requirements_closed',[]),('source_hashes',{}),('frontends',[]),('math',[]),('runs',[]),('cells',{}),('defined',0),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[k]=v;bad.append(b)
 for group in ['frontends','math','runs']:
  for i in range(len(d[group])):
   for k,v in [('exit_code',99),('command',[]),('log_sha256','0'*64)]:
    b=copy.deepcopy(d);b[group][i][k]=v;bad.append(b)
 for b in bad:
  try:check(b,quiet=True)
  except (ValueError,KeyError,TypeError,IndexError):pass
  else:raise ValueError('Damaged original formal evidence accepted')
 print('PASS CPU8 qualified proof damaged-record controls='+str(len(bad)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','prepare','queries','finish','check','self-test']);p.add_argument('--resume',action='store_true');p.add_argument('--select',default='*');p.add_argument('--solver',choices=['yices','z3'],default='yices');p.add_argument('--rebuild',action='store_true');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--smtbmc',default='yosys-smtbmc');p.add_argument('--yices',default='yices-smt2');p.add_argument('--z3',default='z3');a=p.parse_args()
 if a.action in ['run','prepare']:run(a)
 elif a.action=='queries':
  selected=[q for q in SPECS if any(fnmatch.fnmatchcase(q[0],pattern) for pattern in a.select.split(','))]
  if not selected:raise ValueError('No queries match requested selection')
  execute_queries(a,selected)
 elif a.action=='finish':finish()
 elif a.action=='check':check()
 else:self_test()
