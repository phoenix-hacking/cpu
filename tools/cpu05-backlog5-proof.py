#!/usr/bin/env python3
"""Run and verify source-bound reduced CPU5 safety, reachability and progress proofs.

The check/self-test paths require Python and committed archives only. The run
path additionally requires the pinned modern slang/Yosys frontend and Yices.
"""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu05/verification/backlog5'
def module(name,file):
 spec=importlib.util.spec_from_file_location(name,ROOT/file);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
source=module('cpu05_b5_source','tools/cpu05-backlog5-formal.py')
smt=module('cpu05_b5_smt','tools/cpu05-backlog5-smt.py')
PLAN={
 'csr':dict(base=8,induction=8,cover=16,mutation='bad-stack',bit=1,negative=8),
 'l2':dict(base=10,induction=10,cover=28,mutation='bad-sc',bit=3,negative=24,progress=38),
 'mmu':dict(base=10,induction=8,cover=28,mutation='bad-epoch',bit=1,negative=16,progress=32),
 'pmp':dict(base=1,induction=0,cover=1,mutation='bad-permission',bit=0,negative=1),
 'engine':dict(base=12,induction=12,cover=24,mutation='bad-trap',bit=2,negative=8),
}
COVERS={
 'csr':['locked_config_write','locked_tor_predecessor_write','machine_sync_trap','supervisor_sync_trap','machine_interrupt','supervisor_interrupt','mret','sret','illegal_csr_commit','user_privilege'],
 'l2':['client_acceptance','load_reserved','successful_sc','failed_sc','atomic_operation','word_atomic','dirty_writeback_error','held_memory_request','held_client_response','reservation_clear','delayed_owner'],
 'mmu':['translation_acceptance','stale_epoch_drain','same_cycle_fence','valid_leaf_install','tlb_hit','pte_permission_fault','walker_pmp_denial','held_translation_result','level_zero_walk'],
 'pmp':['user_allow','selected_deny','machine_allow','execute_allow'],
 'engine':['ordinary_retirement','interrupt_trap','data_response_error','translation_fault','illegal_compressed','store_retirement','illegal_csr','machine_return'],
}
SYMBOLIC={
 'csr':{'rst_ni','addr_i','wdata_i','commit_i','trap_i','trap_pc_i','trap_cause_i','mret_i','sret_i'},
 'l2':{'rst_ni','req_valid_i','req_i','mem_req_ready_i','mem_rsp_valid_i','mem_rsp_i','reservation_clear_i','rsp_ready_i'},
 'mmu':{'rst_ni','valid_i','va_i','csr_i','sfence_i','mem_ready_i','mem_valid_i','mem_rsp_i'},
 'pmp':{'cfg_i','addr_i','privilege_i','address_i','bytes_i','write_i','execute_i'},
 'engine':{'rst_ni','req_ready_i','rsp_valid_i','rsp_i','pair_allow_i','pred_valid_i'},
}
def rel(p):return str(Path(p).relative_to(ROOT))
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def read(p):return json.loads(Path(p).read_text())
def write(p,v):Path(p).write_text(json.dumps(v,indent=2,sort_keys=True)+'\n')
def inputs():
 names={'tools/cpu05-backlog5-formal.py','tools/cpu05-backlog5-smt.py',
 'cores/cpu05/verification/backlog5/FORMAL_README.md','cores/cpu05/rtl/cpu05_core.sv'}
 for target,c in source.CONFIG.items():
  names.update('cores/cpu05/rtl/'+n for n in c['deps']+[c['module']+'.sv'])
  names.add('cores/cpu05/verification/backlog5/'+target+'_observer.sv.inc')
 return {n:sha(ROOT/n)for n in sorted(names)}
def model_name(target,variant,bit,progress):return target+'-'+variant+'-'+('progress'if progress else f'property{bit}')
def run_command(cmd,log,env):
 with log.open('w')as f:r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=1200)
 return dict(command=cmd,returncode=r.returncode,log=rel(log),log_sha256=sha(log))
def make_model(target,variant,bit,progress,a):
 name=model_name(target,variant,bit,progress)
 env=os.environ.copy();env['PYTHONPATH']=a.frontend
 cmd=[sys.executable,'tools/cpu05-backlog5-smt.py','--target',target,'--variant',variant,'--bit',str(bit)]+(['--progress']if progress else[])
 r=run_command(cmd,OUT/(name+'-emit.log'),env)
 if r['returncode']:raise ValueError('frontend failed '+name)
 sv=OUT/(name+'.smt.sv');model=OUT/(name+'.smt2')
 r.update(target=target,variant=variant,bit=bit,progress=progress,sv=rel(sv),sv_sha256=sha(sv),smt=rel(model),smt_sha256=sha(model),source_hashes=inputs())
 return r

def query(target,role,model,depth,a):
 env=os.environ.copy();env['PYTHONPATH']=str(Path(a.frontend)/'pyosys/share/python3');env['PATH']=str(Path(a.yices).parent)+os.pathsep+env['PATH']
 cmd=[a.smtbmc,'-s','yices','-t',str(depth),'--noprogress']
 if role.endswith('induction'):cmd+=['-i']
 elif role=='cover':cmd+=['-c']
 else:cmd+=['--presat']
 trace=OUT/(f'proof-{target}-{role}'+('-%'if role=='cover'else'')+'.vcd')
 cmd+=['--dump-vcd',rel(trace),model['smt']]
 r=run_command(cmd,OUT/f'proof-{target}-{role}.log',env)
 r.update(role=role,depth=depth,model=model_name(target,model['variant'],model['bit'],model['progress']),model_sha256=model['smt_sha256'])
 r['traces']={rel(p):sha(p)for p in sorted(OUT.glob(f'proof-{target}-{role}*.vcd'))}
 expected=1 if role=='negative'else 0
 if r['returncode']!=expected:raise ValueError(f'{target} {role}: expected exit {expected}, saw {r["returncode"]}; see {r["log"]}')
 return r

def run_target(target,a):
 p=PLAN[target];models={};queries=[]
 solver=subprocess.run([a.yices,'--version'],capture_output=True,text=True,check=True).stdout
 def add(variant='base',bit=-1,progress=False):
  m=make_model(target,variant,bit,progress,a);models[model_name(target,variant,bit,progress)]=m;return m
 baseline=add()
 for role,depth in [('base',p['base']),('induction',p['induction']),('cover',p['cover'])]:
  if depth:
   queries.append(query(target,role,baseline,depth,a));print(target,role,'pass',flush=True)
 mutated=add(p['mutation'],p['bit'])
 queries.append(query(target,'negative',mutated,p['negative'],a));print(target,'mutation rejected',flush=True)
 repaired=add('base',p['bit'])
 queries.append(query(target,'repair',repaired,p['negative'],a));print(target,'repair pass',flush=True)
 if 'progress'in p:
  fair=add('base',5,True)
  for role in ['progress-base','progress-induction']:
   queries.append(query(target,role,fair,p['progress'],a));print(target,role,'pass',flush=True)
 r=dict(schema=1,cpu=5,target=target,status='pass',source_hashes=inputs(),solver_version=solver,models=models,queries=queries,
  semantics='Reduced actual-RTL proof; top ports symbolic; engine helpers conservative cutpoints; explicit fairness only in progress models.')
 write(OUT/f'proof-{target}-results.json',r);check_target(r);return r

def artifact(p,expected):
 if not re.fullmatch('[0-9a-f]{64}',expected or '')or sha(ROOT/p)!=expected:raise ValueError('changed artifact '+str(p))
def require(condition,message):
 if not condition:raise ValueError(message)

def check_model(m,target):
 require(m['target']==target and m['source_hashes']==inputs(),'changed proof/model source binding')
 name=model_name(target,m['variant'],m['bit'],m['progress'])
 require(m['sv']==rel(OUT/(name+'.smt.sv'))and m['smt']==rel(OUT/(name+'.smt2')),'wrong model path')
 for key in ['sv','smt','log']:artifact(m[key],m[key+'_sha256'])
 expected=smt.generated(target,m['variant'],m['bit'],m['progress'])
 require((ROOT/m['sv']).read_text()==expected,'observer is not exact production source plus declared monitor/mutation')
 expected_command=[m['command'][0],'tools/cpu05-backlog5-smt.py','--target',target,'--variant',m['variant'],'--bit',str(m['bit'])]+(['--progress']if m['progress']else[])
 require(Path(m['command'][0]).name.startswith('python')and m['command']==expected_command and m['returncode']==0,'wrong frontend invocation')
 log=(ROOT/m['log']).read_text();require('FORMAL_TOOL Yosys 0.71+40'in log and 'SMT_FILE '+m['smt']in log,'missing pinned frontend completion')
 text=(ROOT/m['smt']).read_text()
 ports=set(re.findall(r'^; yosys-smt2-input (\S+) \d+$',text,re.M));require(SYMBOLIC[target]<=ports,'symbolic input port disappeared')
 require(len(re.findall(r'^; yosys-smt2-assert ',text,re.M))==1,'wrong assertion count')
 wanted=0 if m['progress']else len(COVERS[target])
 require(len(re.findall(r'^; yosys-smt2-cover ',text,re.M))==wanted,'wrong reachable premise inventory')
 require('yosys-smt2-assume'in text,'missing environment/reset assumptions')
 if target=='engine':
  count=len(re.findall(r'^; yosys-smt2-anyseq ',text,re.M));require(count>=15,'opaque helpers did not retain symbolic cells')
  before=re.findall(r'CONSERVATIVE_SYMBOLIC_OUTPUTS (\d+)',log);require(len(before)==1 and int(before[0])>=count,'symbolic cutpoint count mismatch')
 return name

def expected_roles(target):
 p=PLAN[target]
 return [('base',p['base']),('induction',p['induction']),('cover',p['cover']),('negative',p['negative']),('repair',p['negative'])]+([('progress-base',p['progress']),('progress-induction',p['progress'])]if'progress'in p else[])

def check_target(r):
 target=r['target'];p=PLAN[target]
 require(r['status']=='pass'and r['schema']==1 and r['cpu']==5 and r['source_hashes']==inputs(),'stale/incomplete formal result')
 require('Yices 2.6.5'in r['solver_version'],'wrong SMT solver version')
 for name,m in r['models'].items():require(name==check_model(m,target),'wrong model inventory key')
 expected=[(role,n)for role,n in expected_roles(target)if n]
 require([(q['role'],q['depth'])for q in r['queries']]==expected,'incomplete proof/negative/repair/progress inventory')
 expected_models={model_name(target,'base',-1,False),model_name(target,p['mutation'],p['bit'],False),model_name(target,'base',p['bit'],False)}
 if'progress'in p:expected_models.add(model_name(target,'base',5,True))
 require(set(r['models'])==expected_models,'unexpected/missing model')
 for q in r['queries']:
  role=q['role'];variant=p['mutation']if role=='negative'else'base'
  bit=p['bit']if role in['negative','repair']else 5 if role.startswith('progress-')else -1
  name=model_name(target,variant,bit,role.startswith('progress-'));m=r['models'][name]
  require(q['model']==name and q['model_sha256']==m['smt_sha256'],'query selected wrong proof source')
  require(q['returncode']==(1 if role=='negative'else 0),'wrong proof exit code')
  logpath=OUT/f'proof-{target}-{role}.log';require(q['log']==rel(logpath),'wrong proof log path');artifact(q['log'],q['log_sha256'])
  cmd=q['command'];trace=rel(OUT/(f'proof-{target}-{role}'+('-%'if role=='cover'else'')+'.vcd'))
  flags=['-i']if role.endswith('induction')else['-c']if role=='cover'else['--presat']
  require(Path(cmd[0]).name=='yosys-smtbmc'and cmd==[cmd[0],'-s','yices','-t',str(q['depth']),'--noprogress',*flags,'--dump-vcd',trace,m['smt']],'changed proof mode/depth/model')
  text=logpath.read_text()
  require(text.count('Status: ')==1 and 'Solver: yices'in text,'malformed solver result')
  require(not any(w in text for w in ['ERROR','Traceback','Unexpected EOF','timed out','unreached cover','Unreached cover']),'solver failure or unreachable premise')
  if role=='negative':
   require('Status: FAILED'in text and 'BMC failed!'in text and text.count('Assert failed in '+source.CONFIG[target]['module']+': ')==1,'mutant did not fail the intended assertion')
   require(m['sv']in text and q['traces'],'missing mutant counterexample')
  else:
   require('Status: PASSED'in text and 'Assert failed'not in text,'nonpassing positive query')
   if role.endswith('induction'):require('Temporal induction successful.'in text,'bounded result cannot replace an inductive proof')
   elif role=='cover':
    hits=re.findall(r'Reached cover statement in step (\d+) at \S+: (\S+\.sv):(\d+)\.',text)
    expected_lines={str(i+1)for i,line in enumerate((ROOT/m['sv']).read_text().splitlines())if'always_comb cover('in line}
    require(len(hits)==len(COVERS[target])and{line for step,file,line in hits}==expected_lines and all(file==m['sv']for step,file,line in hits),'missing/duplicate named nonvacuity premises')
    require(target=='pmp'or all(int(step)>1 for step,file,line in hits),'unreset initial witness cannot satisfy reachability')
    require(len(q['traces'])==len(COVERS[target]),'missing reachability witness traces')
   else:
    require('Checking assertions in step '+str(q['depth']-1)+'..'in text and 'Checking assumptions in step '+str(q['depth']-1)+'..'in text,'incomplete base/repair assumption satisfiability check')
  for f,h in q['traces'].items():
   require(f.startswith(rel(OUT/f'proof-{target}-{role}'))and f.endswith('.vcd'),'unexpected trace artifact');artifact(f,h)
 print('PASS CPU5 reduced formal '+target)
 return r

def cells():
 c={f'proof/{t}/{role}':1 for t in PLAN for role,n in expected_roles(t)if n}
 c.update({f'nonvacuity/{t}/{name}':1 for t,names in COVERS.items()for name in names})
 c.update({f'prior-checker/{name}':1 for name in ['word_sign_extension_rejected','stale_tlb_permission_rejected','fp_rounding_bit_rejected']})
 return c

def assemble():
 runs={target:check_target(read(OUT/f'proof-{target}-results.json'))for target in PLAN}
 prior=module('cpu05_b5_prior_controls','tools/cpu05-backlog3-controls.py');old=prior.check()
 r=dict(schema=1,cpu=5,status='pass',source_hashes=inputs(),qualification_tool_sha256=sha(Path(__file__)),cells=cells(),defined=len(cells()),unhit=[],measurement_kind='Executed proof/reachability/counterexample/repair qualification; negatives are not functional coverage',targets={t:dict(path=rel(OUT/f'proof-{t}-results.json'),sha256=sha(OUT/f'proof-{t}-results.json'))for t in PLAN},
  claims=['reservation_success','atomic_serialization','permission_enforcement','walker_tlb_epoch','csr_privilege_transition','oldest_fault_delivery','fair_cache_completion','fair_walker_completion'],
  nonvacuity={t:COVERS[t]for t in PLAN},negative_controls={t:PLAN[t]['mutation']for t in PLAN},prior_checker_controls=dict(path='cores/cpu05/verification/backlog3/controls/results.json',sha256=sha(ROOT/'cores/cpu05/verification/backlog3/controls/results.json'),cells=old['cells']),
  excluded_claims=['unbounded service without fairness','unconditional SC success under reservation interference','all sixteen PMP entries simultaneously active','exhaustive floating-point formal proof','physical timing or area'])
 write(OUT/'formal-results.json',r);check(r);return r

def check(r=None):
 if r is None:r=read(OUT/'formal-results.json')
 require(r['schema']==1 and r['cpu']==5 and r['status']=='pass'and r['source_hashes']==inputs()and r['qualification_tool_sha256']==sha(Path(__file__)),'stale formal qualification')
 require(set(r['targets'])==set(PLAN),'missing formal target')
 require(r['cells']==cells()and r['defined']==len(cells())and r['unhit']==[],'missing proof qualification cells')
 require(r['claims']==['reservation_success','atomic_serialization','permission_enforcement','walker_tlb_epoch','csr_privilege_transition','oldest_fault_delivery','fair_cache_completion','fair_walker_completion'],'changed formal claims')
 require(r['nonvacuity']==COVERS and r['negative_controls']=={t:PLAN[t]['mutation']for t in PLAN},'missing formal premises/negative controls')
 for target,row in r['targets'].items():
  require(row['path']==rel(OUT/f'proof-{target}-results.json'),'wrong target archive');artifact(row['path'],row['sha256']);check_target(read(ROOT/row['path']))
 prior=module('cpu05_b5_prior_controls','tools/cpu05-backlog3-controls.py');old=prior.check();p=r['prior_checker_controls']
 require(p==dict(path='cores/cpu05/verification/backlog3/controls/results.json',sha256=sha(ROOT/'cores/cpu05/verification/backlog3/controls/results.json'),cells=old['cells']),'changed original checker validation')
 require(r['excluded_claims']==['unbounded service without fairness','unconditional SC success under reservation interference','all sixteen PMP entries simultaneously active','exhaustive floating-point formal proof','physical timing or area'],'scope silently widened')
 print('PASS CPU5 formal qualification: 5 targets, 42 reset-grounded premises, 5 RTL mutants, 2 inductive fair-progress proofs')
 return r

def self_test():
 original=check();n=0
 def rejected(fn,value):
  nonlocal n
  try:fn(value)
  except(ValueError,KeyError,TypeError,AttributeError,FileNotFoundError):n+=1
  else:raise ValueError('damaged formal archive accepted')
 for key in ['status','source_hashes','targets','claims','nonvacuity','negative_controls','prior_checker_controls','excluded_claims','cells','defined','unhit']:
  d=copy.deepcopy(original);d[key]=None;rejected(check,d)
 for target in PLAN:
  r=read(OUT/f'proof-{target}-results.json')
  for key in['source_hashes','models','queries','solver_version']:
   d=copy.deepcopy(r);d[key]=None;rejected(check_target,d)
  for role in['base','negative','repair','cover']:
   d=copy.deepcopy(r);q=next(q for q in d['queries']if q['role']==role);q['returncode']=1 if role!='negative'else 0;rejected(check_target,d)
  d=copy.deepcopy(r);d['queries'][0]['depth']+=1;rejected(check_target,d)
  d=copy.deepcopy(r);d['queries'][0]['model_sha256']='0'*64;rejected(check_target,d)
 print(f'PASS CPU5 formal archive negative controls={n}')

def propose():
 check();ledger=read(ROOT/'cores/cpu05/verification/requirements.json');row=copy.deepcopy(next(r for r in ledger['requirements']if r['id']=='CPU05-G008'))
 row['status']='checked';row['open']=[];row['inapplicability_reason']=None
 row['evidence']=[e for e in row['evidence']if e['kind'] not in ['run','artifact']and e['path']not in[rel(OUT/'FORMAL_README.md'),rel(OUT/'formal-results.json')]]
 row['evidence']+=[dict(kind='source',path=rel(OUT/'FORMAL_README.md'),detail='Exact reduced models, conservative helper abstraction, declared endpoint/fairness assumptions, named safety/progress properties and LR/SC conditions.'),dict(kind='formal',path=rel(OUT/'formal-results.json'),detail='Five source-bound actual-RTL targets: inductive CSR/cache/walker/engine safety, combinational PMP equivalence, 42 reset-grounded premises, five precise RTL mutation counterexamples plus repair, and inductive fair-memory progress. Python-only archive validation checks every proof mode, source/SMT/trace/log hash and original sign/stale-permission/rounding controls.')]
 row['interaction_evidence']=[dict(interaction=i,path=rel(OUT/'formal-results.json'),required_cells=sorted(cells()),hit_cells=sorted(cells()))for i in row['required_interactions']]
 write(OUT/'formal-proposed-rows.json',{'CPU05-G008':row});print('PROPOSE CPU05-G008 checked')

def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','assemble','check','self-test','propose']);p.add_argument('--target',choices=PLAN)
 p.add_argument('--frontend',default=os.environ.get('CPU5_FORMAL_FRONTEND','/workspace/scratch/c502e46d8cb3/formal-tools'))
 p.add_argument('--smtbmc',default=os.environ.get('YOSYS_SMTBMC','/workspace/scratch/36840c8e271c/cpu-toolchain/prefix/usr/bin/yosys-smtbmc'))
 p.add_argument('--yices',default=os.environ.get('YICES','/workspace/scratch/c502e46d8cb3/formal-tools/bin/yices-smt2'));a=p.parse_args()
 if a.action=='run':
  for t in [a.target]if a.target else PLAN:run_target(t,a)
  if not a.target:assemble()
 elif a.action=='assemble':assemble()
 elif a.action=='check':check()
 elif a.action=='self-test':self_test()
 else:propose()
if __name__=='__main__':
 try:main()
 except(OSError,ValueError,KeyError,TypeError)as error:raise SystemExit('FAIL CPU5 formal qualification: '+str(error))from error
