#!/usr/bin/env python3
"""Execute/revalidate the independent SV FP oracle and actual-core matrix."""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog5';SELF='tools/cpu05-backlog5-fp.py'
def module(n,p):
 s=importlib.util.spec_from_file_location(n,ROOT/p);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
model=module('cpu05_b5_math','tools/cpu05-backlog5-fp-model.py');source=module('cpu05_b5_core_sources','tools/cpu05-backlog5-core-source.py');buildtool=module('cpu05_b5_builder','tools/cpu04-07-backlog.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return Path(p).relative_to(ROOT).as_posix()
def read(p):return json.loads(Path(p).read_text())
def write(p,v):Path(p).write_text(json.dumps(v,sort_keys=True,indent=2)+'\n')
def mutated():
 text=(ROOT/'cores/cpu05/rtl/cpu05_fp_pkg.sv').read_text();old='r.flags[0]=inexact;'
 if text.count(old)!=1:raise ValueError('FP mutation anchor changed')
 return '/* verilator lint_off DECLFILENAME */\n'+text.replace(old,"r.flags[0]=1'b0;")
def files(tier):
 if tier=='core':return ['cores/cpu05/'+n for n in(ROOT/'cores/cpu05/rtl.f').read_text().splitlines()]+[rel(OUT/n)for n in('cpu05_fp_reference_pkg.sv','cpu05_ref_pkg.sv')]+['cores/cpu05/tb/cpu05_program_pkg.sv',rel(OUT/'cpu05_backlog5_core_tb.sv')]
 return['cores/cpu05/rtl/cpu05_fp_pkg.sv'if tier=='fp'else rel(OUT/'cpu05_fp_pkg_mutated.sv'),'cores/cpu05/rtl/cpu05_fp_execute.sv',rel(OUT/'cpu05_fp_reference_pkg.sv'),rel(OUT/'cpu05_fp_reference_tb.sv')]
def inputs():
 paths=set(sum((files(k)for k in('fp','fp-mutated','core')),[]))
 paths.update([SELF,'tools/cpu05-backlog5-fp-model.py','tools/cpu05-backlog5-core-source.py','tools/cpu04-07-backlog.py','cores/cpu05/tb/cpu05_ref_pkg.sv','cores/cpu05/verification/backlog3/cpu05_backlog3_core_tb.sv','cores/cpu05/rtl.f',rel(OUT/'FP_README.md'),rel(OUT/'fp-witnesses.json'),rel(OUT/'fp-witnesses.hex')])
 paths.update(rel(p)for p in(ROOT/'cores/cpu05/verification/vectors/fp').iterdir()if p.is_file())
 return{n:sha(ROOT/n)for n in sorted(paths)}
def validate_witnesses(record=None):
 r=read(OUT/'fp-witnesses.json')if record is None else record
 contract={f'{model.NAMES[op]}/{d}/{a}/{b}/{c}':sorted(model.allowed_flags(op,d,a,b,c))for op in range(29)for d in(0,1)for a,b,c in model.classes_for(op)}
 expected={f'{key}/{flag}'for key,flags in contract.items()for flag in flags}
 if r.get('schema_version')!=1 or r.get('missing')!=[] or r.get('contract')!=contract:raise ValueError('damaged analytic coverage contract')
 actual=set();lines=[]
 for w in r['witnesses']:
  op,d=w['op'],w['precision'];a,b,c,x=w['operands'];A,B,C=w['classes'];key=model.witness_key(op,d,A,B,C,w['flags'])
  if w['key']!=key or key in actual or key not in expected:raise ValueError('extra/duplicate/mismatched witness')
  if op in model.INT:
   if x!=model.integer_values()[A]or(B,C)!=(-1,-1):raise ValueError('integer boundary witness class differs')
  else:
   sd=not d if op==26 else d
   if model.dec(a,sd)['c']!=A:raise ValueError('operand A class differs')
   if B>=0 and model.dec(b,d)['c']!=B:raise ValueError('operand B class differs')
   if C>=0 and model.dec(c,d)['c']!=C:raise ValueError('operand C class differs')
  if w['instruction']!=model.encode(op,d,w['rounding']):raise ValueError('wrong encoded witness')
  answer=model.evaluate(op,d,w['rounding'],a,b,c,x)
  if list(answer)!=w['answer']or answer[1]!=w['flags']:raise ValueError('wrong exact rational witness answer')
  fields=[w['instruction'],*w['operands'],w['rounding'],*w['answer']]
  lines.append(w['key']+' '+' '.join(f'{f:x}'for f in fields));actual.add(key)
 if actual!=expected or len(actual)!=12302:raise ValueError('mandatory semantic product incomplete')
 if record is None and(OUT/'fp-witnesses.hex').read_text()!='\n'.join(lines)+'\n':raise ValueError('executed witness file differs from analytical manifest')
 if model.validate_corpus()!=17856:raise ValueError('independent external oracle qualification incomplete')
 return{w['key']:w for w in r['witnesses']}
def parse_positive(name,text):
 if re.search(r'%Fatal:|%Error:|Traceback|UVM_ERROR|UVM_FATAL',text):raise ValueError('positive contains failure')
 if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('normal finish absent or repeated')
 witnesses=validate_witnesses();observed={}
 if name.startswith('fp-'):
  for key,v,f in re.findall(r'^B5_FP_CELL key=(\S+) result=([0-9a-f]+) flags=([0-9a-f]+)$',text,re.M):
   if key in observed or key not in witnesses:raise ValueError('unexpected duplicate FP cell')
   if(int(v,16),int(f,16))!=tuple(witnesses[key]['answer'][:2]):raise ValueError('raw FP cell value/flags differs')
   observed[key]=1
  if set(observed)!=set(witnesses)or re.findall(r'^CPU05_B5_FP_PASS corpus=(\d+) matrix=(\d+) random=(\d+) total=(\d+)$',text,re.M)!=[('17856','12302','5000','35158')]:raise ValueError('numerical campaign incomplete')
  if re.findall(r'^B5_FP_EXTERNAL corpus=(\d+)$',text,re.M)!=['17856']:raise ValueError('external qualification missing')
 else:
  delay='17'if name.endswith('17')else'0';seed='42'if delay=='17'else'1'
  for key,d,dynamic in re.findall(r'^B5_CORE_FP_CELL key=(\S+) delay=(\d+) dynamic=([01])$',text,re.M):
   if key in observed or key not in witnesses or d!=delay:raise ValueError('unexpected core FP cell')
   if int(dynamic)!=len(observed)%2:raise ValueError('wrong static/dynamic exercise sequence')
   observed[key]=1
  stats=re.findall(r'^CPU05_B5_CORE_FP_PASS cells=(\d+) retirements=(\d+) bus_checks=(\d+) seed=(\d+) delay=(\d+)$',text,re.M)
  if set(observed)!=set(witnesses)or len(stats)!=1 or(stats[0][0],stats[0][3],stats[0][4])!=('12302',seed,delay)or int(stats[0][1])!=len(witnesses)*13 or int(stats[0][2])!=len(witnesses)*26:raise ValueError('actual-core FP campaign incomplete')
 return observed
PLAN=[('fp-positive','fp',['+MATRIX=cores/cpu05/verification/backlog5/fp-witnesses.hex'],None),('fp-negative','fp',['+CORRUPT_REFERENCE'],'CPU05_B5_FP_REFERENCE'),('fp-rtl-negative','fp-mutated',[],'CPU05_B5_FP_REFERENCE'),('fp-repaired','fp',['+MATRIX=cores/cpu05/verification/backlog5/fp-witnesses.hex'],None),('core-delay0','core',['+SEED=1','+MAX_DELAY=0'],None),('core-delay17','core',['+SEED=42','+MAX_DELAY=17'],None),('core-negative','core',['+SEED=1','+MAX_DELAY=0','+CORRUPT_CORE_FP'],'CPU05_B5_CORE_MODEL')]
def build(tier,verilator,jobs):
 receipt=OUT/(tier+'-build.json');current={n:sha(ROOT/n)for n in files(tier)}
 if receipt.exists():
  b=read(receipt);cmd=b['generation'];work=Path(cmd[cmd.index('--Mdir')+1]);binary=work/'sim'
  if b.get('source_hashes')==current and binary.exists()and sha(binary)==b['binary_sha256']and all(sha(ROOT/b[k])==b[k+'_sha256']for k in('build_log','link_log')):return binary,b
 top='cpu05_backlog5_core_tb'if tier=='core'else'cpu05_fp_reference_tb'
 binary,b=buildtool.build(5,'backlog5-'+tier,files(tier),top,verilator,jobs,OUT);b['source_hashes']=current;write(receipt,b);return binary,b
def result():
 before=inputs();witnesses=validate_witnesses();builds={k:read(OUT/(k+'-build.json'))for k in('fp','fp-mutated','core')};runs=[];cells={}
 for name,tier,args,negative in PLAN:
  b=builds[tier];cmd=b['generation'];binary=str(Path(cmd[cmd.index('--Mdir')+1])/'sim');log=OUT/(name+'.log')
  code=1 if negative else 0;text=log.read_text()
  if negative:buildtool.exact_rejection(text,code,negative)
  else:cells.update({name+'/'+k:v for k,v in parse_positive(name,text).items()})
  runs.append({'name':name,'tier':tier,'command':[binary,*args],'exit_code':code,'expected_fatal':negative,'log':rel(log),'log_sha256':sha(log),'binary_sha256':b['binary_sha256']})
 r={'schema_version':1,'cpu':5,'status':'pass','requirements':['CPU05-V006'],'base_revision':'6b68a6361edf2c9122401f149e591aa8a2ee30f5','source_hashes':before,'builds':builds,'runs':runs,'cells':dict(sorted(cells.items())),'defined':len(cells),'unhit':[],
    'independent_external_vectors':17856,'unrestricted_random_checks':5000,'class_flag_cells':12302,'active_oracle':'SystemVerilog sliding-significand, exact rational remainder and candidate-square arithmetic; no production helper or golden lookup','scope':'Finite mandatory semantic cross plus independent arithmetic algorithms accepting arbitrary F/D operands. No exhaustive all-bit-pattern FPU proof or physical implementation claim.'}
 return r

def validate_record(r):
 if r!=result():raise ValueError('FP archive differs from current raw evidence and source')
 for tier,b in r['builds'].items():
  if b.get('source_hashes')!={n:sha(ROOT/n)for n in files(tier)}:raise ValueError('stale build source')
  if b['generation'][b['generation'].index('--top-module')+2:b['generation'].index('--Mdir')]!=files(tier):raise ValueError('incorrect build inputs')
  for key in('build_log','link_log'):
   if sha(ROOT/b[key])!=b[key+'_sha256']:raise ValueError('changed compile log')
  if re.search(r'%Error:|^make: \*\*\*|error:',(ROOT/b['build_log']).read_text()+(ROOT/b['link_log']).read_text(),re.M):raise ValueError('failed compile accepted')
 for n,s in source.sources().items():
  if(OUT/n).read_text()!=s:raise ValueError('unreviewed test-only source adaptation')
 if(OUT/'cpu05_fp_pkg_mutated.sv').read_text()!=mutated():raise ValueError('unexpected production mutation')
 return r

def run(verilator,jobs):
 source.main();(OUT/'cpu05_fp_pkg_mutated.sv').write_text(mutated());builds={};binaries={}
 for tier in('fp','fp-mutated','core'):binaries[tier],builds[tier]=build(tier,verilator,jobs)
 before=inputs();runs=[]
 for name,tier,args,negative in PLAN:
  log=OUT/(name+'.log');code=buildtool.execute([str(binaries[tier]),*args],log,timeout=1800)
  if negative:buildtool.exact_rejection(log.read_text(),code,negative)
  else:
   if code!=0:raise ValueError('positive execution failed: '+name)
   parse_positive(name,log.read_text())
  print('PASS CPU05 fifth-batch '+name,flush=True)
  runs.append({'name':name,'command':[str(binaries[tier]),*args],'actual_exit_code':code})
 if before!=inputs():raise ValueError('source changed during execution')
 r=validate_record(result());r['execution_receipts']=runs
 write(OUT/'fp-execution-receipts.json',runs)
 r.pop('execution_receipts');write(OUT/'fp-results.json',r);check()
def check():
 r=validate_record(read(OUT/'fp-results.json'));receipts=read(OUT/'fp-execution-receipts.json')
 expected=[{'name':v['name'],'command':v['command'],'actual_exit_code':v['exit_code']}for v in r['runs']]
 if receipts!=expected:raise ValueError('actual execution status receipt differs')
 print('PASS CPU05 independent SV FP:12302 mandatory cells;17856 external oracle rows;5000 arbitrary operands;24604 full-core cases;3 precise negatives',flush=True)
 return r

def self_test():
 r=check();n=0;w=read(OUT/'fp-witnesses.json')
 for kind in('missing','duplicate','result','flag','class','rounding','contract'):
  bad=copy.deepcopy(w)
  if kind=='missing':bad['witnesses'].pop()
  elif kind=='duplicate':bad['witnesses'].append(bad['witnesses'][0])
  elif kind=='result':bad['witnesses'][0]['answer'][0]^=1
  elif kind=='flag':bad['witnesses'][0]['answer'][1]^=1
  elif kind=='class':bad['witnesses'][0]['classes'][0]=6
  elif kind=='rounding':bad['witnesses'][0]['rounding']=8
  else:bad['contract'][next(iter(bad['contract']))]=[]
  try:validate_witnesses(bad)
  except(ValueError,KeyError,TypeError):n+=1
  else:raise ValueError('damaged witness accepted: '+kind)
 for name in('fp-positive','core-delay0','core-delay17'):
  text=(OUT/(name+'.log')).read_text();prefix='B5_FP_CELL'if name.startswith('fp')else'B5_CORE_FP_CELL';line=next(l for l in text.splitlines()if l.startswith(prefix))
  for bad in(text.replace(line+'\n','',1),text+line+'\n',text.replace('CPU05_B5_', 'CPU05_WRONG_',1),text+'\n%Fatal: bogus\n'):
   try:parse_positive(name,bad)
   except ValueError:n+=1
   else:raise ValueError('damaged observed coverage accepted')
 for field in('source_hashes','builds','cells','runs','defined','unhit'):
  bad=copy.deepcopy(r);bad[field]=None
  try:validate_record(bad)
  except(ValueError,KeyError,TypeError):n+=1
  else:raise ValueError('damaged report accepted: '+field)
 print(f'PASS CPU05 FP damaged-archive controls={n}',flush=True)

def propose():
 r=check();document=read(ROOT/'cores/cpu05/verification/requirements.json');row=copy.deepcopy(next(v for v in document['requirements']if v['id']=='CPU05-V006'))
 keys=sorted(k for k in r['cells']if not k.startswith('fp-repaired/'));path=rel(OUT/'fp-results.json')
 row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'coverage','path':path,'detail':'Unrestricted independent bit-exact SV numerical algorithms qualified against17856 external SoftFloat rows and5000 arbitrary operands.12302 mathematically enumerated operation/precision/operand-class/flag cells execute at the FPU and through24604 actual-core programs at delays0 and17. Every retirement, FP register result, accrued flags and CSR read is independently checked. Three named negative controls include real RTL mutation and repaired replay; Python-only archive validator binds all sources and raw outcomes.'}],interaction_evidence=[{'interaction':i,'path':path,'required_cells':keys,'hit_cells':keys}for i in row['required_interactions']])
 write(OUT/'fp-proposed-rows.json',{'requirements':[row]})
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check','self-test','propose']);p.add_argument('--verilator',default='verilator');p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
 if a.action=='run':run(a.verilator,a.jobs)
 elif a.action=='check':check()
 elif a.action=='self-test':self_test()
 else:propose()
if __name__=='__main__':main()
