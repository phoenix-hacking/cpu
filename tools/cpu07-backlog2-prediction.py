#!/usr/bin/env python3
"""Archive the actual wrong-predictor full-core experiment without build-directory dependencies."""
import argparse,copy,gzip,hashlib,importlib.util,json,re,resource,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).relative_to(ROOT).as_posix()
OUT=ROOT/'cores/cpu07/verification/backlog2/prediction'
def module(name):
 s=importlib.util.spec_from_file_location(name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
base=module('check-cpu07-prediction');small=module('cpu04-07-backlog')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def rel(p):return p.relative_to(ROOT).as_posix()
def inputs():
 names=json.loads((ROOT/base.MANIFEST).read_text())['tiers']['fast']['sources']
 return {n:sha(ROOT/n) for n in sorted(set(names+[SELF,base.MANIFEST,'tools/check-cpu07-prediction.py','tools/cpu04-07-backlog.py','tools/cpu07-backlog-uvm.py']))}
def traces(prefix,cases):
 files={};events=[0]*36
 for suffix in base.TRACE_SUFFIXES:
  path=Path(str(prefix)+f'.{suffix}.trace.gz');raw=gzip.decompress(path.read_bytes());lines=raw.decode().splitlines();per_case=[]
  if suffix=='memory':
   if len(lines)!=36:raise ValueError('missing complete coherent-memory snapshots')
   for n,line in enumerate(lines):
    if not re.fullmatch(rf'MEMORY case={n} bytes=[0-9a-f]{{131072}}',line):raise ValueError('malformed memory trace')
    per_case.append(hashlib.sha256((line+'\n').encode()).hexdigest())
  else:
   group=[];n=0;count=0
   for line in lines:
    group.append(line)
    if re.fullmatch(rf'EVENT case={n} bits=[0-9a-f]+',line):count+=1
    elif re.fullmatch(rf'STATE case={n} events=\d+ pc=[0-9a-f]{{16}} csr=[0-9a-f]+ registers=[0-9a-f]{{512}}',line):
     if n>=36 or count==0 or count!=int(re.search(r' events=(\d+) ',line)[1]):raise ValueError('missing/mismatched hart events')
     events[n]+=count;per_case.append(hashlib.sha256(('\n'.join(group)+'\n').encode()).hexdigest());group=[];n+=1;count=0
    else:raise ValueError('malformed/reordered hart trace')
   if n!=36 or group:raise ValueError('missing hart state')
  files[suffix]={'path':rel(path),'sha256':sha(path),'raw_sha256':hashlib.sha256(raw).hexdigest(),'case_sha256':per_case}
 if events!=[r['events'] for r in cases]:raise ValueError('events differ from checked run observations')
 return files

def artifact_names(r):
 names=set()
 for row in r['variants']:
  names.update([row['compiled_predictor'],row['log'],rel(OUT/(row['id']+'-build.json'))])
  names.update(row['build'][k] for k in ('build_log','link_log'))
  names.update(row['traces'][k]['path'] for k in base.TRACE_SUFFIXES)
 return names
def check(report=None):
 r=json.loads((OUT/'results.json').read_text()) if report is None else report
 if r['source_hashes']!=inputs() or r['status']!='pass':raise ValueError('stale/incomplete wrong-predictor inputs')
 origin=Path(r['origin_root'])
 if not origin.is_absolute() or r['cells']!={'architectural_equality':72,'coherent_memory_equality':36,'additional_recovery':32} or r['defined']!=3 or r['unhit']:raise ValueError('wrong origin or incomplete experiment cells')
 if r.get('artifact_hashes')!={n:sha(ROOT/n) for n in sorted(artifact_names(r))}:raise ValueError('missing/changed exact artifact inventory')
 if [x['id'] for x in r['variants']]!=['baseline','wrong_predictor']:raise ValueError('missing exact variant inventory')
 original=(ROOT/base.PREDICTOR).read_text()
 for row in r['variants']:
  if row['compiled_predictor']!=rel(OUT/row['id']/'cpu07_predictor.sv') or row['log']!=rel(OUT/(row['id']+'.log')) or row['trace_prefix']!=rel(OUT/row['id']):raise ValueError('wrong named variant artifact paths')
  expected=original if row['id']=='baseline' else original.replace(base.ANCHOR,base.REPLACEMENT,1)
  p=ROOT/row['compiled_predictor']
  if original.count(base.ANCHOR)!=1 or p.read_text()!=expected or sha(p)!=row['compiled_predictor_sha256']:raise ValueError('wrong mutant transformation')
  built=row['build']; sources=json.loads((ROOT/base.MANIFEST).read_text())['tiers']['fast']['sources']
  expected_sources=[rel(p) if n==base.PREDICTOR else n for n in sources]
  if built['compiled_sources']!=expected_sources or built['source_hashes']!={n:sha(ROOT/n) for n in expected_sources}:raise ValueError('compiled input identity mismatch')
  cmd=built['generation'];mdir=cmd[cmd.index('--Mdir')+1]
  flags=['--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module','cpu07_tb']
  if cmd!=[cmd[0],*flags,*expected_sources,'--Mdir',mdir,'-o','sim'] or mdir!=str(origin/'build/cpu07/backlog'/('backlog2-predict-'+row['id'])):raise ValueError('complete build top/source/configuration mismatch')
  link=built['compilation'];jobs=link[link.index('-j')+1]
  if jobs not in ('1','2') or link!=['make','-C',mdir,'-f','Vcpu07_tb.mk','-j',jobs,'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']:raise ValueError('link configuration mismatch')
  if json.loads((OUT/(row['id']+'-build.json')).read_text())!=built:raise ValueError('missing or substituted build receipt')
  if not re.fullmatch('[a-f0-9]{64}',built.get('binary_sha256','')) or row.get('binary_sha256')!=built['binary_sha256']:raise ValueError('run binary does not match named build')
  if row['command']!=[str(Path(mdir)/'sim'),'+SEED=1','+NO_STALLS','+MAX_DELAY=0','+ARCH_TRACE='+str(origin/row['trace_prefix'])]:raise ValueError('exact run command mismatch')
  for k in ('build_log','link_log'):
   if built[k]!=rel(OUT/('backlog2-predict-'+row['id']+'-'+('build' if k=='build_log' else 'link')+'.log')):raise ValueError('wrong named compiler log path')
   if sha(ROOT/built[k])!=built[k+'_sha256']:raise ValueError('changed build artifact')
  log=ROOT/row['log']
  if sha(log)!=row['log_sha256']:raise ValueError('changed run log')
  header='COMMAND '+json.dumps(row['command'])+'\nBINARY_SHA256 '+row['binary_sha256']+'\n'
  if not log.read_text().startswith(header):raise ValueError('raw run identity header mismatch')
  summary,cases=base.campaign(log.read_text(),row['exit_code'])
  if summary!=row['summary'] or cases!=row['cases']:raise ValueError('run observations changed')
  if traces(ROOT/row['trace_prefix'],cases)!=row['traces']:raise ValueError('trace archive changed')
 clean,wrong=r['variants']
 for s in base.TRACE_SUFFIXES:
  if clean['traces'][s]['raw_sha256']!=wrong['traces'][s]['raw_sha256'] or clean['traces'][s]['case_sha256']!=wrong['traces'][s]['case_sha256']:raise ValueError('wrong prediction changed architecture')
 for c,w in zip(clean['cases'],wrong['cases']):
  if c['events']!=w['events'] or (w['prediction'] and (w['wrong_predictions']==0 or w['recoveries']<=c['recoveries'])):raise ValueError('no additional actual recovery or changed committed stream')
 module('cpu07-backlog-uvm').check()
 print('PASS CPU07 backlog2 wrong predictor: 72 identical hart streams,36 coherent snapshots,32 additional-recovery cases, exact saved-history UVM rejection')
 return r

def run(verilator,jobs):
 OUT.mkdir(parents=True,exist_ok=True);before=inputs();rows=[]
 sources=json.loads((ROOT/base.MANIFEST).read_text())['tiers']['fast']['sources'];original=(ROOT/base.PREDICTOR).read_text()
 for name in ('baseline','wrong_predictor'):
  p=OUT/name/'cpu07_predictor.sv';p.parent.mkdir(exist_ok=True);p.write_text(original if name=='baseline' else original.replace(base.ANCHOR,base.REPLACEMENT,1))
  selected=[rel(p) if n==base.PREDICTOR else n for n in sources]
  built_path=OUT/(name+'-build.json');binary=ROOT/'build/cpu07/backlog'/('backlog2-predict-'+name)/'sim'
  bound={n:sha(ROOT/n) for n in selected}
  if built_path.exists() and binary.exists():
   built=json.loads(built_path.read_text())
   if built.get('source_hashes')!=bound or built['binary_sha256']!=sha(binary):raise ValueError('reuse binary stale; remove its build receipt to rebuild')
  else:
   binary,built=small.build(7,'backlog2-predict-'+name,selected,'cpu07_tb',verilator,jobs,OUT)
   built.update(source_hashes=bound,compiled_sources=selected);built_path.write_text(json.dumps(built,indent=2)+'\n')
  prefix=OUT/name;log=OUT/(name+'.log');command=[str(binary),'+SEED=1','+NO_STALLS','+MAX_DELAY=0',f'+ARCH_TRACE={prefix}']
  actual_binary=sha(binary)
  if actual_binary!=built['binary_sha256']:raise ValueError('execution binary differs from built binary')
  def no_core():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
  with log.open('w') as stream:
   stream.write('COMMAND '+json.dumps(command)+'\nBINARY_SHA256 '+actual_binary+'\n');stream.flush()
   code=subprocess.run(command,cwd=ROOT,stdout=stream,stderr=subprocess.STDOUT,timeout=600,preexec_fn=no_core).returncode
  if sha(binary)!=actual_binary:raise ValueError('binary changed during run')
  summary,cases=base.campaign(log.read_text(),code)
  for suffix in base.TRACE_SUFFIXES:
   raw=Path(str(prefix)+f'.{suffix}.trace');Path(str(raw)+'.gz').write_bytes(gzip.compress(raw.read_bytes(),mtime=0));raw.unlink()
  rows.append(dict(id=name,binary_sha256=actual_binary,compiled_predictor=rel(p),compiled_predictor_sha256=sha(p),build=built,command=command,log=rel(log),log_sha256=sha(log),exit_code=code,summary=summary,cases=cases,trace_prefix=rel(prefix),traces=traces(prefix,cases)))
  for cache in binary.parent.glob('*.gch'):cache.unlink()
  print(f'PASS {name} events={summary["events"]} recoveries={summary["recoveries"]}',flush=True)
 if inputs()!=before:raise ValueError('sources changed during experiment')
 r=dict(schema_version=1,cpu=7,status='pass',origin_root=str(ROOT),source_hashes=before,variants=rows,verification_closure='not_claimed',cells={'architectural_equality':72,'coherent_memory_equality':36,'additional_recovery':32},defined=3,unhit=[])
 r['artifact_hashes']={n:sha(ROOT/n) for n in sorted(artifact_names(r))}
 (OUT/'results.json').write_text(json.dumps(r,indent=2)+'\n');check()
def self_test():
 r=check();count=0
 for mutation in ('build','top','source','binary','artifact','variant','trace'):
  b=copy.deepcopy(r);v=b['variants'][0]
  if mutation=='build':v['build']['compilation'].pop()
  elif mutation=='top':v['build']['generation'][v['build']['generation'].index('--top-module')+1]='other_top'
  elif mutation=='source':v['build']['compiled_sources'].pop()
  elif mutation=='binary':v['binary_sha256']='0'*64
  elif mutation=='artifact':b['artifact_hashes'].pop(next(iter(b['artifact_hashes'])))
  elif mutation=='variant':b['variants'].pop()
  else:v['traces']['hart0']['case_sha256'].pop()
  try:check(b)
  except (ValueError,KeyError,FileNotFoundError):count+=1
  else:raise ValueError('accepted damaged prediction '+mutation)
 print(f'PASS CPU07 wrong-predictor damaged-evidence controls={count}')
def refresh_validator():
 path=OUT/'results.json';r=json.loads(path.read_text());old=r['source_hashes'];current=inputs()
 if {k:v for k,v in old.items() if k!=SELF}!={k:v for k,v in current.items() if k!=SELF}:raise ValueError('refresh refuses changed executed inputs')
 if old[SELF]!=current[SELF]:r.setdefault('prior_validator_sha256',[]).append(old[SELF])
 cmd=r['variants'][0]['build']['generation'];r.setdefault('origin_root',str(Path(cmd[cmd.index('--Mdir')+1]).parents[3]))
 r['source_hashes']=current;check(r);path.write_text(json.dumps(r,indent=2)+'\n')
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','refresh-validator']);p.add_argument('--jobs',type=int,default=2);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='run':run(a.verilator,min(a.jobs,2))
 elif a.action=='self-test':self_test()
 elif a.action=='refresh-validator':refresh_validator()
 else:check()
