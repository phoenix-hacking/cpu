#!/usr/bin/env python3
"""CPU4/6 original backlog contracts: observed matrices and durable archives."""
import argparse,copy,hashlib,importlib.util,json,re,resource,subprocess,shutil
from pathlib import Path
from itertools import product
ROOT=Path(__file__).resolve().parents[1]
SELF='tools/cpu04-06-backlog3.py'
def load_module(name):
 s=importlib.util.spec_from_file_location(name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
small=load_module('cpu04-07-backlog')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def rel(p):return p.relative_to(ROOT).as_posix()
def out(cpu):return ROOT/f'cores/cpu{cpu:02}/verification/backlog3'
def sources(cpu,stage):
 root=f'cores/cpu{cpu:02}';top=f'cpu{cpu:02}_backlog3_{stage}_tb';bench=f'{root}/verification/backlog3/{top}.sv'
 if cpu==4:
  tier='fast' if stage=='core' else 'unit' if stage=='device' else 'soc'
  names=[root+'/'+n for n in (ROOT/root/(tier+'.f')).read_text().splitlines()][:-1]
 else:
  if stage=='l1':names=[root+'/rtl/cpu05_pkg.sv',root+'/rtl/cpu06_pkg.sv',root+'/rtl/cpu06_l1.sv']
  else:
   tier='unit' if stage in ('fabric','resource') else 'fast'
   names=json.loads((ROOT/root/'verification/sources.json').read_text())['tiers'][tier]['sources'][:-1]
 return names+[bench],top

def expected(cpu,stage):
 dims={(4,'core'):{'trap':[8,2,2,3],'protection':[3,2,2,2,2,2],'halt':[4,2,2],'step':[6,2],'reset':[5,2,2]},
       (4,'device'):{'uart':[2,3,3,2,2],'gpio':[4,2,3,2,4],'dma':[2,4,4,3],'master':[3,5,2,3],'cold':[3,3,2,2],'resource':[2]},(4,'soc'):{'soc':[4,2]},(6,'fabric'):{'contend':[6,5,2,3],'retry':[6,5,2,2,3],'dma':[2,2,3,4,3],'idwrap':[3,3,3,4],'idreuse':[3,3,3,4],'quiesce':[2,3,3,3],'cold':[2,3,2]},(6,'l1'):{'probe':[3,4,2,2,3]},(6,'core'):{'warm':[2,2]},(6,'resource'):{'cache_resource':[2],'saturation':[2]}}
 return {g+'/'+('/'.join(map(str,k))) for g,d in dims[(cpu,stage)].items() for k in product(*(range(n) for n in d))}

def parse(cpu,stage,text):
 if re.search(r'%(?:Error|Fatal):|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('positive contains failure')
 cells={}
 for line in text.splitlines():
  if line.startswith('B3_CELL '):
   m=re.fullmatch(r'B3_CELL group=([a-z_]+) key=(\d+(?:/\d+)*)',line)
   if not m:raise ValueError('malformed cell')
   key=m[1]+'/'+m[2]
   if key in cells:raise ValueError('duplicate cell')
   cells[key]=1
 want=expected(cpu,stage)
 if set(cells)!=want:raise ValueError(f'incomplete cells {len(cells)}/{len(want)} missing {sorted(want-set(cells))[:4]} extra {sorted(set(cells)-want)[:4]}')
 if len(re.findall(rf'^B3_PASS cells={len(cells)} checks=\d+$',text,re.M))!=1 or len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$',text,re.M))!=1:raise ValueError('missing complete success')
 return dict(sorted(cells.items()))


def mutation(cpu,stage):
 if (cpu,stage)==(4,'device'):
  return dict(name='txcount',source='cores/cpu04/rtl/cpu04_peripherals.sv',old="tx_count_q <= tx_count_q+3'd1;",new="tx_count_q <= tx_count_q+3'd2;",fatal='CPU04 UNIT: UART exact accepted byte count')
 if (cpu,stage)==(6,'l1'):
  return dict(name='early_ack',source='cores/cpu06/rtl/cpu06_l1.sv',old='if(rsp_valid_o&&rsp_ready_i) begin',new='if(rsp_valid_o) begin',fatal='CPU06_B3_L1 acknowledged entries equal independent command ledger')
 return None

def controls(cpu,stage):
 result=[]
 if (cpu,stage)==(4,'core'):result.append(('trace',['+MUTATE_TRACE'],'CPU04_DIFF',False))
 if (cpu,stage)==(4,'device'):result.append(('uart',['+MUTATE_UART'],'CPU04 UNIT: UART ordered byte payload',False))
 if (cpu,stage)==(6,'fabric'):
  result.append(('dirty',['+MUTATE_DIRTY_DATA'],'CPU06_CHECK CPU06_DIRTY_VALUE authoritative data',False))
  result.extend((f'response{x}',[f'+BAD_RESPONSE={x}'],'CPU05_L2_RESPONSE_ID_OR_TYPE',False) for x in range(1,5))
 m=mutation(cpu,stage)
 if m:result.append((m['name'],[],m['fatal'],True))
 return result

def selected(cpu,stage,mutant=False):
 names,top=sources(cpu,stage);m=mutation(cpu,stage)
 if mutant:
  assert m
  destination=out(cpu)/'mutants'/m['name']/Path(m['source']).name
  names=[rel(destination) if n==m['source'] else n for n in names]
 return names,top

def build(cpu,stage,verilator,jobs,mutant=False):
 directory=out(cpu);directory.mkdir(parents=True,exist_ok=True)
 m=mutation(cpu,stage);name=stage+'-'+m['name'] if mutant else stage
 if mutant:
  original=(ROOT/m['source']).read_text()
  if original.count(m['old'])!=1:raise ValueError('ambiguous mutation anchor')
  destination=directory/'mutants'/m['name']/Path(m['source']).name;destination.parent.mkdir(parents=True,exist_ok=True)
  destination.write_text(original.replace(m['old'],m['new']))
 names,top=selected(cpu,stage,mutant);hashes={n:sha(ROOT/n) for n in names}
 work=ROOT/f'build/cpu{cpu:02}/backlog'/('backlog3-'+name);binary=work/'sim';receipt=directory/(name+'-build.json')
 if receipt.exists() and binary.exists():
  old=json.loads(receipt.read_text())
  if old['sources']==hashes and old['binary_sha256']==sha(binary):
   validate_build(cpu,stage,old,mutant);return binary,old
 if work.exists():shutil.rmtree(work)
 inputs=directory/(name+'-inputs.json');inputs.write_text(json.dumps(dict(sources=names,source_hashes=hashes),indent=2)+'\n')
 binary,b=small.build(cpu,'backlog3-'+name,names,top,verilator,jobs,directory)
 if hashes!={n:sha(ROOT/n) for n in names}:raise ValueError('sources changed during build')
 b.update(sources=hashes,compiled_sources=names,top=top,input_receipt=rel(inputs),input_receipt_sha256=sha(inputs),generation_exit_code=0,compilation_exit_code=0)
 receipt.write_text(json.dumps(b,indent=2)+'\n');return binary,b

def execute(command,log,b):
 binary_sha=sha(Path(command[0]))
 if binary_sha!=b['binary_sha256']:raise ValueError('wrong executable before run')
 def no_core():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
 with log.open('w') as f:
  f.write('COMMAND '+json.dumps(command)+'\nBINARY_SHA256 '+binary_sha+'\n');f.flush()
  code=subprocess.run(command,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT,timeout=1200,preexec_fn=no_core).returncode
 if sha(Path(command[0]))!=binary_sha:raise ValueError('binary changed during execution')
 return dict(command=command,exit_code=code,binary_sha256=binary_sha,log=rel(log),log_sha256=sha(log))

def rejection(text,code,fatal):
 small.exact_rejection(text,code,fatal)
 if not re.search(r'^\[[0-9]+\] %Fatal: [^:\n]+:\d+: Assertion failed in [^:\n]+: '+re.escape(fatal)+r'(?=$|\s)',text,re.M):raise ValueError('expected fatal is not the actual rejecting assertion')
 if re.search(r'^B3_PASS',text,re.M):raise ValueError('negative run contains positive completion')

def run(cpu,stage,verilator,jobs):
 fingerprint=sha(ROOT/SELF);binary,b=build(cpu,stage,verilator,jobs);runs=[]
 for delay,seed in [(0,1),(7,42)]:
  row=execute([str(binary),f'+MAX_DELAY={delay}',f'+SEED={seed}'],out(cpu)/f'{stage}-{delay}.log',b)
  if row['exit_code']:raise ValueError((ROOT/row['log']).read_text()[-4000:])
  row['cells']=parse(cpu,stage,(ROOT/row['log']).read_text());runs.append(row)
  print(f'PASS CPU{cpu} {stage} delay={delay} cells={len(row["cells"])}',flush=True)
 negative=[]
 for name,args,fatal,mutant in controls(cpu,stage):
  if mutant:negative_binary,negative_build=build(cpu,stage,verilator,jobs,True)
  else:negative_binary,negative_build=binary,b
  row=execute([str(negative_binary),*args],out(cpu)/f'{stage}-negative-{name}.log',negative_build)
  rejection((ROOT/row['log']).read_text(),row['exit_code'],fatal)
  row.update(name=name,fatal=fatal,mutation=mutation(cpu,stage) if mutant else None,build=negative_build);negative.append(row)
  print(f'PASS CPU{cpu} {stage} expected rejection {name}',flush=True)
 if sha(ROOT/SELF)!=fingerprint:raise ValueError('runner changed during execution; repeat against final runner')
 record=dict(cpu=cpu,stage=stage,build=b,runs=runs,controls=negative,runner_sha256=fingerprint)
 (out(cpu)/(stage+'-results.json')).write_text(json.dumps(record,indent=2)+'\n')
 for p in binary.parent.glob('*.gch'):p.unlink()
 return record

def validate_build(cpu,stage,b,mutant=False):
 names,top=selected(cpu,stage,mutant);m=mutation(cpu,stage)
 name=stage+'-'+m['name'] if mutant else stage
 if mutant:
  original=(ROOT/m['source']).read_text();destination=out(cpu)/'mutants'/m['name']/Path(m['source']).name
  if original.count(m['old'])!=1 or destination.read_text()!=original.replace(m['old'],m['new']):raise ValueError('mutation is not exact named change')
 if b.get('sources')!={n:sha(ROOT/n) for n in names} or b.get('compiled_sources')!=names or b.get('top')!=top:raise ValueError('stale or substituted build sources/top')
 receipt=out(cpu)/(name+'-inputs.json')
 if b.get('input_receipt')!=rel(receipt) or b.get('input_receipt_sha256')!=sha(receipt) or json.loads(receipt.read_text())!=dict(sources=names,source_hashes=b['sources']):raise ValueError('pre-build source receipt mismatch')
 cmd=b['generation'];mdir=cmd[cmd.index('--Mdir')+1]
 prefix=[cmd[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module',top]
 if cmd!=prefix+names+['--Mdir',mdir,'-o','sim'] or not Path(mdir).is_absolute() or not mdir.endswith(f'/build/cpu{cpu:02}/backlog/backlog3-'+name):raise ValueError('compiler invocation differs from planned source/top/options')
 link=b['compilation'];jobs=link[link.index('-j')+1]
 if jobs not in ['1','2'] or link!=['make','-C',mdir,'-f',f'V{top}.mk','-j',jobs,'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']:raise ValueError('link invocation differs from plan')
 if b.get('generation_exit_code')!=0 or b.get('compilation_exit_code')!=0 or not re.fullmatch(r'[a-f0-9]{64}',b.get('binary_sha256','')):raise ValueError('missing successful build/binary identity')
 for kind,suffix in [('build_log','build'),('link_log','link')]:
  path=out(cpu)/f'backlog3-{name}-{suffix}.log'
  if b.get(kind)!=rel(path) or b.get(kind+'_sha256')!=sha(path):raise ValueError('build log owner or hash changed')
 if json.loads((out(cpu)/(name+'-build.json')).read_text())!=b:raise ValueError('campaign disagrees with independent build receipt')
 return str(Path(mdir)/'sim')

def run_identity(row,command,b):
 if row.get('command')!=command or row.get('binary_sha256')!=b['binary_sha256']:raise ValueError('run command/executable identity changed')
 text=(ROOT/row['log']).read_text()
 if sha(ROOT/row['log'])!=row['log_sha256'] or not text.startswith('COMMAND '+json.dumps(command)+'\nBINARY_SHA256 '+b['binary_sha256']+'\n'):raise ValueError('raw log fingerprint/provenance header mismatch')
 return text

def validate_stage(cpu,stage,r):
 if r.get('cpu')!=cpu or r.get('stage')!=stage or r.get('runner_sha256')!=sha(ROOT/SELF):raise ValueError('wrong stage or stale executed runner')
 binary=validate_build(cpu,stage,r['build']);cells={}
 if len(r['runs'])!=2:raise ValueError('missing or extra timing run')
 for row,(delay,seed) in zip(r['runs'],[(0,1),(7,42)]):
  if row.get('log')!=rel(out(cpu)/f'{stage}-{delay}.log') or row['exit_code']!=0:raise ValueError('positive owner/exit mismatch')
  text=run_identity(row,[binary,f'+MAX_DELAY={delay}',f'+SEED={seed}'],r['build']);observed=parse(cpu,stage,text)
  if row.get('cells')!=observed:raise ValueError('declared cells differ from raw checked observations')
  cells.update({f'{stage}/delay{delay}/{k}':v for k,v in observed.items()})
  if cpu==6 and stage=='fabric':
   phases=re.findall(r'^B3_PHASE initial=(\d+) pair=(\d+) first=(\d+) blocked=(\d+) phase=(\d+) hits=(\d+)$',text,re.M)
   if not phases or any(int(p[-1])<=0 for p in phases):raise ValueError('missing coherence phase nonvacuity')
   phase_keys=[tuple(map(int,p[:-1])) for p in phases]
   if len(phase_keys)!=len(set(phase_keys)):raise ValueError('duplicate phase witness')
   if set(k[:4] for k in phase_keys)!=set(product(range(6),range(5),range(2),range(3))):raise ValueError('missing request-pair transient observations')
   for k in phase_keys:
    if not 0<=k[-1]<=17:raise ValueError('unexpected active coherence phase')
 if len(r['controls'])!=len(controls(cpu,stage)):raise ValueError('missing or extra negative control')
 for row,(name,args,fatal,mutant) in zip(r['controls'],controls(cpu,stage)):
  if row.get('name')!=name or row.get('fatal')!=fatal or row.get('mutation')!=(mutation(cpu,stage) if mutant else None):raise ValueError('negative control identity changed')
  nb=validate_build(cpu,stage,row['build'],mutant)
  if not mutant and row['build']!=r['build']:raise ValueError('observer control differs from baseline binary')
  if row.get('log')!=rel(out(cpu)/f'{stage}-negative-{name}.log'):raise ValueError('wrong negative artifact owner')
  text=run_identity(row,[nb,*args],row['build']);rejection(text,row['exit_code'],fatal)
  if 'cells' in row:raise ValueError('negative run contributed coverage')
  cells[f'{stage}/negative/{name}']=1
 return cells

STAGES={4:['core','device','soc'],6:['fabric','l1','core','resource']}
CLOSED={4:['CPU04-V002','CPU04-V008','CPU04-V009','CPU04-V010','CPU04-V011','CPU04-V012','CPU04-G005','CPU04-G006'],
        6:['CPU06-V003','CPU06-V004','CPU06-V005','CPU06-V010','CPU06-V011','CPU06-G005','CPU06-G006']}
GROUPS={4:{'V002':['core:trap'],'V008':['device:uart','device:gpio','soc:soc'],'V009':['device:dma','soc:soc'],
           'V010':['core:protection','device:master','soc:soc'],'V011':['core:halt','core:step','soc:soc'],
           'V012':['core:reset','device:cold','soc:soc'],'G005':['device:uart','device:negative/txcount'],'G006':['device:resource']},
        6:{'V003':['fabric:contend','fabric:retry'],'V004':['l1:probe','fabric:contend'],'V005':['fabric:idwrap','fabric:idreuse','fabric:negative/response'],
           'V010':['fabric:dma'],'V011':['fabric:quiesce','fabric:cold','core:warm'],'G005':['l1:probe','l1:negative/early_ack'],
           'G006':['resource:cache_resource','resource:saturation']}}

def relevant(cpu,key,cells):
 selected=[]
 for name in cells:
  for spec in GROUPS[cpu][key]:
   stage,group=spec.split(':')
   if name.startswith(stage+'/') and ('/'+group+'/' in name or '/'+group==name[len(stage):] or name.startswith(stage+'/'+group)):
    selected.append(name);break
 # Prefix matching admits all four independently executed replay/type variants.
 if key=='V005':selected.extend(n for n in cells if n.startswith('fabric/negative/response') and n not in selected)
 return sorted(selected)

def snapshot(cpu):
 cells={};names={SELF,'tools/cpu04-07-backlog.py',rel(out(cpu)/'README.md')}
 for stage in STAGES[cpu]:
  path=out(cpu)/(stage+'-results.json');r=json.loads(path.read_text());cells.update(validate_stage(cpu,stage,r));names.add(rel(path))
  names.update(sources(cpu,stage)[0])
  for b in [r['build']]+[v['build'] for v in r['controls']]:
   names.update(b['sources']);names.update([b['input_receipt'],b['build_log'],b['link_log']])
   name=Path(b['input_receipt']).name.removesuffix('-inputs.json');names.add(rel(out(cpu)/(name+'-build.json')))
  names.update(v['log'] for v in r['runs']+r['controls'])
 if cpu==4:
  names.update(f'cores/cpu04/{x}.f' for x in ['fast','unit','soc'])
  names.update(['cores/cpu04/firmware/protected_demo.hex','cores/cpu04/firmware/build_image.py'])
 else:names.add('cores/cpu06/verification/sources.json')
 record=dict(schema_version=1,cpu=cpu,status='pass',scope='finite original requirement interactions; no full-stage or formal graduation claim',base_commit='c65d31e5dd808f1744baeabf698baafdb55064f8',
             closed=CLOSED[cpu],cells=dict(sorted(cells.items())),defined=len(cells),unhit=[],
             source_hashes={n:sha(ROOT/n) for n in sorted(names)})
 record['requirements']={f'CPU{cpu:02}-{k}':relevant(cpu,k,cells) for k in GROUPS[cpu]}
 if any(not v for v in record['requirements'].values()):raise ValueError('empty requirement mapping')
 return record

def bind(cpu,r):
 p=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json';data=json.loads(p.read_text());target=rel(out(cpu)/'results.json')
 for row in data['requirements']:
  if row['id'] not in CLOSED[cpu]:continue
  row['status']='checked';row['open']=[]
  row['evidence']=[dict(kind='coverage',path=target,detail='Current-source production modules, independent SV ledgers, exact reachable interaction cells, retained complete build/run artifacts and negative controls. See backlog3/README.md for supported-contract exclusions and qualification scope.')]
  keys=r['requirements'][row['id']]
  row['interaction_evidence']=[dict(interaction=x,path=target,required_cells=keys,hit_cells=keys) for x in row['required_interactions']]
 p.write_text(json.dumps(data,indent=2)+'\n')

def check(cpu):
 expected=snapshot(cpu);saved=json.loads((out(cpu)/'results.json').read_text())
 if saved!=expected:raise ValueError('aggregate record differs from validated raw evidence')
 ledger=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/requirements.json').read_text())
 audit=load_module('coverage-audit')
 for rid in CLOSED[cpu]:
  row=next(v for v in ledger['requirements'] if v['id']==rid)
  if row['status']!='checked':raise ValueError('named row not checked')
  audit.validate_checked(row,cpu)
  if any(v.get('required_cells')!=saved['requirements'][rid] or v.get('hit_cells')!=saved['requirements'][rid] for v in row.get('interaction_evidence',[])):raise ValueError('ledger no longer requires complete measured product')
 print(f'PASS CPU{cpu:02} backlog3: {len(CLOSED[cpu])} original rows; {len(expected["cells"])} measured cells/controls')
 return expected

def self_test():
 count=0
 def reject(fn):
  nonlocal count
  try:fn()
  except (ValueError,KeyError,TypeError,AssertionError):count+=1
  else:raise ValueError('damaged evidence was accepted')
 for cpu in [4,6]:
  for stage in STAGES[cpu]:
   r=json.loads((out(cpu)/(stage+'-results.json')).read_text());base=(ROOT/r['runs'][0]['log']).read_text()
   cell=next(l for l in base.splitlines() if l.startswith('B3_CELL '))
   reject(lambda:parse(cpu,stage,base.replace(cell+'\n','',1)))
   reject(lambda:parse(cpu,stage,base+cell+'\n'))
   reject(lambda:parse(cpu,stage,base.replace('B3_PASS','MISSING_PASS')))
   reject(lambda:parse(cpu,stage,base+'\n%Error: hidden failure\n'))
   for field,value in [('runner_sha256','0'*64),('cpu',0),('runs',r['runs'][:1]),('controls',r['controls']+[{}])]:
    damaged=copy.deepcopy(r);damaged[field]=value;reject(lambda:validate_stage(cpu,stage,damaged))
   damaged=copy.deepcopy(r);damaged['runs'][0]['cells'].pop(next(iter(damaged['runs'][0]['cells'])));reject(lambda:validate_stage(cpu,stage,damaged))
   damaged=copy.deepcopy(r);damaged['runs'][0]['binary_sha256']='0'*64;reject(lambda:validate_stage(cpu,stage,damaged))
   damaged=copy.deepcopy(r);damaged['build']['generation']=damaged['build']['generation'][:-2];reject(lambda:validate_stage(cpu,stage,damaged))
   for n in r['controls']:
    text=(ROOT/n['log']).read_text()
    reject(lambda:rejection(text,0,n['fatal']))
    reject(lambda:rejection(text.replace(n['fatal'],'UNRELATED_FAILURE'),1,n['fatal']))
    reject(lambda:rejection(text+'\nB3_PASS cells=1 checks=1\n',1,n['fatal']))
 print(f'PASS CPU4/6 backlog3 damaged-evidence controls={count}')

def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','record','check','self-test']);p.add_argument('--cpu',type=int,choices=[4,6]);p.add_argument('--stage');p.add_argument('--verilator',default='verilator');p.add_argument('--jobs',type=int,choices=[1,2],default=1);a=p.parse_args()
 if a.action=='self-test':self_test();return
 if a.cpu is None:p.error('--cpu required')
 if a.action=='run':
  for stage in [a.stage] if a.stage else STAGES[a.cpu]:run(a.cpu,stage,a.verilator,a.jobs)
 elif a.action=='record':
  r=snapshot(a.cpu);(out(a.cpu)/'results.json').write_text(json.dumps(r,indent=2)+'\n');bind(a.cpu,r);check(a.cpu)
 else:check(a.cpu)
if __name__=='__main__':main()
