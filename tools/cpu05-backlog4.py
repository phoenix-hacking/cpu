#!/usr/bin/env python3
"""Execute and portably check CPU05's fourth-batch behavioral matrices."""
from __future__ import annotations
import argparse, copy, hashlib, importlib.util, json, re, subprocess, sys
from itertools import product
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu05/verification/backlog4'
SELF='tools/cpu05-backlog4.py'
RTL=['cores/cpu05/'+n for n in (ROOT/'cores/cpu05/rtl.f').read_text().splitlines()]
BENCH={k:f'cores/cpu05/verification/backlog4/cpu05_backlog4_{k}_tb.sv' for k in ('fp','mmu','l2','core')}
SOURCES={
 'fp':['cores/cpu05/rtl/cpu05_fp_pkg.sv','cores/cpu05/rtl/cpu05_fp_execute.sv',BENCH['fp']],
 'mmu':['cores/cpu05/rtl/cpu05_pkg.sv','cores/cpu05/rtl/cpu05_pmp.sv','cores/cpu05/rtl/cpu05_mmu.sv',BENCH['mmu']],
 'l2':['cores/cpu05/rtl/cpu05_pkg.sv','cores/cpu05/rtl/cpu05_l2.sv',BENCH['l2']],
 'core':RTL+['cores/cpu05/tb/cpu05_ref_pkg.sv','cores/cpu05/tb/cpu05_program_pkg.sv',BENCH['core']]}
RUNS=[('fp','fp',[]),('mmu','mmu',[]),('l2','l2',[]),
      ('core-delay0','core',['+SEED=1','+MAX_DELAY=0']),('core-delay17','core',['+SEED=42','+MAX_DELAY=17'])]
CONTROLS=[('fp','fp',['+CORRUPT_FP'],'CPU05_B4_FP_ORACLE'),
          ('mmu','mmu',['+CORRUPT_MMU'],'CPU05_B4_MMU_ORACLE'),
          ('l2','l2',['+CORRUPT_L2'],'CPU05_B4_L2_ORACLE old value returned exactly'),
          ('core','core',['+GROUP=0','+CORRUPT_CORE'],'CPU05_B4_CORE_MODEL integer'),
          ('order','core',['+GROUP=0','+CORRUPT_ORDER'],'CPU05_B4_ORDER_GRAPH observed SC relation is cyclic or incomplete')]
def module(name,file):
 s=importlib.util.spec_from_file_location(name,ROOT/file);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
small=module('cpu05_b4_build','tools/cpu04-07-backlog.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return Path(p).relative_to(ROOT).as_posix()
def write(p,r):p.write_text(json.dumps(r,sort_keys=True,indent=2)+'\n')
def inputs():
 names=set(sum(SOURCES.values(),[])+[SELF,'tools/cpu04-07-backlog.py','cores/cpu05/rtl.f',
  'cores/cpu05/verification/contract.md',rel(OUT/'README.md'),rel(OUT/'claims.json')])
 names.update(rel(p) for p in (ROOT/'cores/cpu05/verification/vectors/fp').iterdir() if p.is_file())
 return {n:sha(ROOT/n) for n in sorted(names)}
def keyed(group,rows):return {group+'/'+ '/'.join(map(str,c)) for c in rows}
def expected(tier):
 if tier=='fp':return keyed('rounding',((p,s,c,r,d,b) for p,s,c,r,d in product(range(2),range(2),range(7),range(5),range(2)) for b in range(2 if p==0 else 1)))
 if tier=='mmu':return (keyed('fence',product(range(4),range(8),range(2),range(3),range(2)))|
  keyed('page',product(range(3),range(2),range(2),range(2),range(2)))|keyed('ptw_delay',product(range(2),range(3),range(4))))
 if tier=='l2':return (keyed('cache',((s,v,h,e,b) for s,v,h,e,b in product(range(3),range(3),range(2),range(5),range(3))
   if(h!=0 and v!=0 and e==0)or(h==0 and(e<=2 or v==2))))|
   keyed('cache_reset',product(range(2,6),range(2),range(2)))|{'resource/0'})
 if tier!='core':raise ValueError('unknown tier')
 return (keyed('ordering',product(range(4),range(4),range(4),range(16),range(16)))|
  keyed('busy_interrupt',((u,k,f,m,p) for u,k,f,m,p in product(range(5),range(2),range(2),(0,1,3),range(2)) if u!=0 or f==0))|
  keyed('fetch_boundary',((l,b,n,m) for l in range(3) for b in range(3) for n in (2,4) if b<2 or n==4 for m in range(1 if l==0 else 2)))|
  keyed('selfmod',product(range(2),repeat=4))|keyed('sfence_encoding',product(range(4),(1,3)))|
  keyed('core_reset',((s,p,d,r) for s in range(4) for p in range((2,6,3,2)[s]) for d,r in product(range(2),repeat=2)))|
  keyed('ptw_cache',product(range(2),range(3),range(4)))|
  keyed('dynamic_frm',((p,s,o,n,b) for p,s,o,n in product(range(2),range(2),range(5),range(5)) for b in range(2 if p==0 else 1))))
def order_graph(text):
 """Reconstruct required PO, FENCE and acquire/release edges from observations.

 Values are accepted/completed/retired cycle triples, not expected bins. No
 DUT result or operation decoder is imported here. SC is the supported model.
 """
 observed={}
 for line in text.splitlines():
  if not line.startswith('B4_ORDER'):continue
  m=re.fullmatch(r'B4_ORDER key=([0-9/]+) times=([0-9]+),([0-9]+),([0-9]+);([0-9]+),([0-9]+),([0-9]+);([0-9]+),([0-9]+),([0-9]+)',line)
  if not m:raise ValueError('malformed memory order observation')
  key='ordering/'+m[1];p,s,aq,pm,sm=map(int,m[1].split('/'))
  if key in observed or key not in expected_order:raise ValueError('duplicate/unexpected memory order graph')
  numbers=list(map(int,m.groups()[1:]));nodes=[numbers[i:i+3] for i in (0,3,6)]
  if any(not(0<a<=c<=r) for a,c,r in nodes):raise ValueError('memory event internal chronology')
  edges={(0,1,'SC'),(1,2,'SC')};kind=(2,1,8,4)
  if pm&kind[p]:
   if sm&3:edges.add((0,1,'FENCE'))
   if sm&kind[s]:edges.add((0,2,'FENCE'))
  if aq&1:edges.add((0,1,'release'))
  if aq&2:edges.add((1,2,'acquire'))
  # Every architectural relation must be respected by the observed physical
  # completion and retirement order. The graph must also be acyclic.
  successors={i:set() for i in range(3)}
  for a,b,reason in edges:
   if nodes[a][2]>=nodes[b][0]:raise ValueError('memory relation violated: '+reason)
   successors[a].add(b)
  indegree={i:0 for i in range(3)}
  for targets in successors.values():
   for v in targets:indegree[v]+=1
  queue=[i for i in range(3) if indegree[i]==0];seen=[]
  while queue:
   u=queue.pop();seen.append(u)
   for v in successors[u]:
    indegree[v]-=1
    if indegree[v]==0:queue.append(v)
  if len(seen)!=3:raise ValueError('cyclic required memory order graph')
  observed[key]=len(edges)
 if set(observed)!=expected_order:raise ValueError('incomplete independent order graph set')
 return observed
expected_order=keyed('ordering',product(range(4),range(4),range(4),range(16),range(16)))
def parse(tier,text):
 if re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('positive output contains error')
 cells={}
 for line in text.splitlines():
  if not line.startswith('B4_CELL'):continue
  m=re.fullmatch(r'B4_CELL group=([a-z_]+) key=([0-9/]+)',line)
  if not m:raise ValueError('malformed post-check cell')
  key=m[1]+'/'+m[2]
  if key in cells:raise ValueError('duplicate observed cell')
  cells[key]=1
 if set(cells)!=expected(tier):raise ValueError(f'{tier}: observed {len(cells)} expected {len(expected(tier))}; missing {sorted(expected(tier)-set(cells))[:3]}')
 if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('missing unique normal finish')
 if tier=='fp':pattern=r'CPU05_B4_FP_PASS checks=420'
 elif tier=='mmu':pattern=r'CPU05_B4_MMU_PASS cells=456 checks=6516 requests=2214'
 elif tier=='l2':
  pattern=r'CPU05_B4_L2_PASS cached_cycles=616 bypass_cycles=1152'
  experiment=re.findall(r'^B4_EXPERIMENT bypass=([01]) work=([0-9]+) cycles=([0-9]+) external=([0-9]+) hits=([0-9]+) misses=([0-9]+)$',text,re.M)
  if sorted(experiment)!=[('0','64','616','4','62','2'),('1','64','1152','64','0','0')]:raise ValueError('controlled equal-work experiment changed')
 else:
  pattern=r'CPU05_B4_CORE_PASS cases=16767 retirements=([0-9]+) bus_checks=([0-9]+)'
  matches=re.findall('^'+pattern+'$',text,re.M)
  if len(matches)!=1 or int(matches[0][0])<150000 or int(matches[0][1])<200000:raise ValueError('core work incomplete')
  graphs=order_graph(text)
  if set(graphs)!={k for k in cells if k.startswith('ordering/')}:raise ValueError('graph/cell inventory mismatch')
  pressure=re.findall(r'^B4_PTW requester=([01]) pressure=([012]) error=([0123]) walks=([0-9]+) writebacks=([0-9]+)$',text,re.M)
  if len(pressure)!=24 or any(int(w)==0 or(p=='2' and int(b)==0) for _,p,_,w,b in pressure):raise ValueError('PTW pressure did not exercise real walk/dirty eviction')
 if len(re.findall('^'+pattern+'$',text,re.M))!=1:raise ValueError('missing unique success record')
 return cells

def build(tier,verilator,jobs):
 receipt=OUT/(tier+'-build.json');current={n:sha(ROOT/n) for n in SOURCES[tier]}
 if receipt.exists():
  b=json.loads(receipt.read_text());origin=Path(b['generation'][b['generation'].index('--Mdir')+1]);binary=origin/'sim'
  if b.get('source_hashes')==current and binary.exists() and sha(binary)==b['binary_sha256'] and all(sha(ROOT/b[k])==b[k+'_sha256'] for k in ('build_log','link_log')):return binary,b
 binary,b=small.build(5,'backlog4-'+tier,SOURCES[tier],'cpu05_backlog4_'+tier+'_tb',verilator,jobs,OUT)
 b['source_hashes']=current;b['verilator_version']=subprocess.check_output([verilator,'--version'],text=True).strip();write(receipt,b)
 return binary,b

def reused():
 result=[]
 for script,args,path in [
  ('tools/cpu04-07-backlog.py',['--cpu','5'],'cores/cpu05/verification/backlog/results.json'),
  ('tools/cpu04-07-backlog2.py',['--cpu','5'],'cores/cpu05/verification/backlog2/results.json'),
  ('tools/cpu05-backlog3.py',[],'cores/cpu05/verification/backlog3/results.json'),
  ('tools/cpu05-backlog3-privilege.py',[],'cores/cpu05/verification/backlog3/privilege/results.json'),
  ('tools/cpu05-backlog3-controls.py',[],'cores/cpu05/verification/backlog3/controls/results.json')]:
  command=[sys.executable,script,'check',*args];subprocess.run(command,cwd=ROOT,check=True,stdout=subprocess.DEVNULL)
  result.append({'script':script,'script_sha256':sha(ROOT/script),'path':path,'sha256':sha(ROOT/path)})
 return result

def run(verilator,jobs):
 before=inputs();builds={};binaries={}
 for tier in SOURCES:binaries[tier],builds[tier]=build(tier,verilator,jobs)
 r={'schema_version':1,'cpu':5,'status':'pass','base_revision':subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),
    'source_hashes':before,'builds':builds,'runs':[],'controls':[],'reused':reused(),'cells':{},'unhit':[]}
 for name,tier,args in RUNS:
  command=[str(binaries[tier]),*args];log=OUT/(name+'.log');code=small.execute(command,log,timeout=3600)
  if code:raise ValueError(f'{name} exited {code}: '+log.read_text()[-3000:])
  cells=parse(tier,log.read_text());r['cells'].update({name+'/'+k:v for k,v in cells.items()})
  r['runs'].append({'name':name,'tier':tier,'command':command,'exit_code':code,'binary_sha256':builds[tier]['binary_sha256'],'log':rel(log),'log_sha256':sha(log),'cells':cells})
  print(f'PASS CPU05 backlog4 {name}: {len(cells)} cells',flush=True)
 for name,tier,args,signature in CONTROLS:
  command=[str(binaries[tier]),*args];log=OUT/('negative-'+name+'.log');code=small.execute(command,log,timeout=600)
  small.exact_rejection(log.read_text(),code,signature)
  r['controls'].append({'name':name,'tier':tier,'command':command,'exit_code':code,'binary_sha256':builds[tier]['binary_sha256'],'log':rel(log),'log_sha256':sha(log),'expected_fatal':signature})
  print(f'PASS CPU05 backlog4 exact negative {name}',flush=True)
 if inputs()!=before:raise ValueError('source changed during campaign')
 r['defined']=len(r['cells']);r['artifact_hashes']=artifacts(r);write(OUT/'results.json',r);check(r)

def artifacts(r):
 names={rel(OUT/(t+'-build.json')) for t in SOURCES}
 names.update(b[k] for b in r['builds'].values() for k in ('build_log','link_log'))
 names.update(v['log'] for v in r['runs']+r['controls'])
 return {n:sha(ROOT/n) for n in sorted(names)}
def check(r=None):
 if r is None:r=json.loads((OUT/'results.json').read_text())
 if r['schema_version']!=1 or r['cpu']!=5 or r['status']!='pass' or r['source_hashes']!=inputs():raise ValueError('wrong CPU/source/status')
 if set(r['builds'])!=set(SOURCES):raise ValueError('missing build tier')
 binaries={}
 for tier,b in r['builds'].items():
  generation=b['generation'];origin=Path(generation[generation.index('--Mdir')+1]);binaries[tier]=str(origin/'sim');top='cpu05_backlog4_'+tier+'_tb'
  exp=[generation[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
       '--output-split-cfuncs','500','--output-groups','16','--top-module',top,*SOURCES[tier],'--Mdir',str(origin),'-o','sim']
  if not origin.is_absolute() or not str(origin).endswith('/build/cpu05/backlog/backlog4-'+tier) or generation!=exp:raise ValueError('wrong complete generation command')
  link=b['compilation']
  if link!=['make','-C',str(origin),'-f','V'+top+'.mk','-j',link[6],'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(link[6])<1:raise ValueError('wrong link command')
  if b['source_hashes']!={n:sha(ROOT/n) for n in SOURCES[tier]} or not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']):raise ValueError('stale build/binary binding')
  if json.loads((OUT/(tier+'-build.json')).read_text())!=b:raise ValueError('changed build receipt')
  for k in ('build_log','link_log'):
   if sha(ROOT/b[k])!=b[k+'_sha256']:raise ValueError('changed raw build log')
 if r['artifact_hashes']!=artifacts(r):raise ValueError('changed retained artifacts')
 if len(r['runs'])!=len(RUNS) or len(r['controls'])!=len(CONTROLS):raise ValueError('incomplete run inventory')
 cells={}
 for v,(name,tier,args) in zip(r['runs'],RUNS):
  log=OUT/(name+'.log')
  if (v['name'],v['tier'],v['command'],v['exit_code'],v['binary_sha256'],v['log'],v['log_sha256'])!=(name,tier,[binaries[tier],*args],0,r['builds'][tier]['binary_sha256'],rel(log),sha(log)):raise ValueError('positive command/build/log provenance mismatch')
  observed=parse(tier,log.read_text())
  if observed!=v['cells']:raise ValueError('invented positive cells')
  cells.update({name+'/'+k:count for k,count in observed.items()})
 for v,(name,tier,args,signature) in zip(r['controls'],CONTROLS):
  log=OUT/('negative-'+name+'.log')
  if (v['name'],v['tier'],v['command'],v['binary_sha256'],v['log'],v['log_sha256'],v['expected_fatal'])!=(name,tier,[binaries[tier],*args],r['builds'][tier]['binary_sha256'],rel(log),sha(log),signature):raise ValueError('negative command/build/log provenance mismatch')
  small.exact_rejection(log.read_text(),v['exit_code'],signature)
 if r['cells']!=cells or r['defined']!=34544 or r['unhit']!=[]:raise ValueError('wrong combined coverage')
 if r['reused']!=reused():raise ValueError('prior source-bound campaigns changed')
 print('PASS CPU05 backlog4 archive: 34544 checked cells;5 exact rejections;original archives preserved',flush=True);return r

def self_test():
 original=check();count=0
 def reject(r):
  nonlocal count
  try:check(r)
  except (ValueError,KeyError,TypeError,IndexError):count+=1;return
  raise ValueError('corrupted receipt accepted')
 for field in ('source_hashes','cells','defined','unhit','artifact_hashes','runs','controls','builds'):
  r=copy.deepcopy(original);r[field]=None;reject(r)
 for name,field,value in [('positive','binary_sha256','0'*64),('positive','command',[]),('negative','exit_code',0),('negative','expected_fatal','unrelated')]:
  r=copy.deepcopy(original);r['runs' if name=='positive' else 'controls'][0][field]=value;reject(r)
 for tier in SOURCES:
  row=next(v for v in original['runs'] if v['tier']==tier);text=(ROOT/row['log']).read_text();marker=next(l for l in text.splitlines() if l.startswith('B4_CELL'))
  for bad in (text.replace(marker+'\n','',1),text+marker+'\n',text+'%Fatal: unrelated\n'):
   try:parse(tier,bad)
   except ValueError:count+=1
   else:raise ValueError('damaged raw coverage accepted')
 text=(OUT/'core-delay0.log').read_text();m=re.search(r'^(B4_ORDER key=[0-9/]+ times=)([0-9]+),([0-9]+),([0-9]+);',text,re.M)
 bad=text[:m.start()]+m[1]+f'{m[4]},{m[3]},{m[2]};'+text[m.end():]
 try:order_graph(bad)
 except ValueError:count+=1
 else:raise ValueError('reversed memory chronology accepted')
 for v in original['controls']:
  bad=(ROOT/v['log']).read_text().replace(v['expected_fatal'],'UNRELATED_FAILURE',1)
  try:small.exact_rejection(bad,v['exit_code'],v['expected_fatal'])
  except ValueError:count+=1
  else:raise ValueError('unrelated negative signature accepted')
 print(f'PASS CPU05 backlog4 damaged-evidence controls={count}',flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
 try:
  if a.action=='run':run(a.verilator,a.jobs)
  elif a.action=='check':check()
  else:self_test()
 except (OSError,ValueError,KeyError,TypeError,IndexError,subprocess.SubprocessError) as e:raise SystemExit('FAIL CPU05 backlog4: '+str(e)) from e
