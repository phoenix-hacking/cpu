#!/usr/bin/env python3
"""Execute/revalidate the previously missing CPU8 G007 store/full-redirect products."""
from __future__ import annotations
import argparse,copy,importlib.util,itertools,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
OUT=ROOT/'cores/cpu08/verification/backlog7/adversarial'
BENCH=ROOT/'cores/cpu08/verification/backlog7/adversarial_trace.sv'
CASES=ROOT/'cores/cpu08/verification/backlog7/adversarial_cases.svh'
SCAFFOLD=ROOT/'cores/cpu08/verification/backlog4/backend_shared.svh'
TOP='cpu08_backlog7_adversarial';INCLUDE='cores/cpu08/verification/backlog7'
spec=importlib.util.spec_from_file_location('cpu08_adversarial_support',ROOT/'tools/cpu07-10-backlog4-support.py');s=importlib.util.module_from_spec(spec);spec.loader.exec_module(s)
SCOPE='Executed production CPU8 backend with four and default eight circular entries. Independently varied committed/pending store address and data, both release orders when both are pending, 0/1/7 wait cycles, and successful/killed stores; every physical head and branch age crossed with all other-entry completion masks, 0/1/2 dispatch offers and stalled/enabled retirement at an observed full-queue branch-redirect edge. Independent accepted-program ledger checks all architectural registers, source versions/values, serial head authorization, exact surviving prefix, suppressed redirect-edge allocation, and full slot/name reuse with late killed responses. Synthetic tagged execution responses isolate backend ownership, not ISA arithmetic or physical unit throughput. Checker-negative runs contribute no coverage.'
def generated():
 text=SCAFFOLD.read_text().split('  task automatic serial_matrix;',1)[0]
 for old,new in [('module `BACKLOG_MODULE;','module '+TOP+' #(parameter int ENTRIES=4);'),('localparam int CPU=`BACKLOG_CPU, ENTRIES=8, REGS=36;','localparam int CPU=8, REGS=36;'),('`BACKLOG_BACKEND','cpu08_backend'),('B4_','B7_ADV_'),('BACKLOG4','B7_ADV')]:
  if old not in text:raise ValueError('Independent observer generation anchor changed: '+old)
  text=text.replace(old,new)
 anchor='      require(redirect==expect_redirect,"B7_ADV_RECOVERY","branch redirect presence matches accepted result");'
 if text.count(anchor)!=1:raise ValueError('Redirect observer anchor changed')
 text=text.replace(anchor,'      if(mutation=="redirect"&&!mutation_used&&expect_redirect)begin\n        mutation_used=1;require(!redirect,"B7_ADV_RECOVERY","deliberately corrupted redirect observation");\n      end\n'+anchor)
 return '`timescale 1ns/1ps\n// Generated exact independent observer scaffold; see cpu08-backlog7-adversarial.py.\n'+text+'\n`include "adversarial_cases.svh"\n'
def sources():return ['cores/cpu08/rtl/cpu05_pkg.sv','cores/cpu08/rtl/cpu08_pkg.sv','cores/cpu08/rtl/cpu08_backend.sv',s.rel(BENCH)]
def snapshot():return s.snapshot(sources()+[s.rel(SELF),s.rel(CASES),s.rel(SCAFFOLD),'tools/cpu07-10-backlog4-support.py',s.rel(OUT/'README.md')])
def expected(entries,suite='all'):
 cells=set()
 if suite in ['all','store']:
  for pending in range(4):
   for first,wait,squash in itertools.product(range(2 if pending==3 else 1),range(3),range(2)):
    cells.add(f'store/pending={pending}:first={first}:wait={wait}:squash={squash}')
 if suite in ['all','full']:
  for head,branch,done,offers,commit in itertools.product(range(entries),range(entries),range(1<<(entries-1)),range(3),range(2)):
   cells.add(f'full/head={head}:branch={branch}:done={done}:offers={offers}:commit={commit}')
 return cells
def parse(text,code,entries):
 s.positive(text,code)
 rows=re.findall(r'^CPU08_B7_ADV_CELL id=(store|full) key=(\S+) checks=(\d+) cycles=(\d+) allocations=(\d+) issues=(\d+) completions=(\d+) retirements=(\d+)$',text,re.M)
 keys=[group+'/'+key for group,key,*_ in rows]
 if len(keys)!=len(set(keys)) or set(keys)!=expected(entries):raise ValueError('Missing/duplicate/foreign CPU8 adversarial product cell')
 if len(re.findall(r'^CPU08_B7_ADV_CELL ',text,re.M))!=len(keys):raise ValueError('Malformed adversarial marker')
 previous=[0]*6
 for group,key,*counts in rows:
  current=list(map(int,counts))
  if any(n<=0 or n<=p for n,p in zip(current,previous)):raise ValueError('Cell did not advance all independent execution checks')
  previous=current
 summaries=re.findall(r'^CPU08_B7_ADV_PASS (.+)$',text,re.M)
 if len(summaries)!=1:raise ValueError('Missing unique adversarial completion')
 summary={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',summaries[0])}
 if set(summary)!={'entries','cells','checks','cycles','allocations','issues','completions','retirements','redirects','stale'} or summary['entries']!=entries or summary['cells']!=len(keys) or any(summary[k]<=0 for k in summary):raise ValueError('Wrong adversarial summary')
 if [summary[k] for k in ['cycles','allocations','issues','completions','retirements']]!=previous[1:] or summary['checks']<=previous[0]:raise ValueError('Final summary is not the observed execution')
 groups={group:{'cells':sum(k.startswith(group+'/') for k in keys),'inventory_sha256':s.fingerprint(sorted(k for k in keys if k.startswith(group+'/')))} for group in ['store','full']}
 return {'groups':groups,'summary':summary}
def negative(text,code,diagnostic):
 s.negative(text,code,diagnostic)
 if re.search(r'CPU08_B7_ADV_(?:CELL|PASS)',text):raise ValueError('Negative contributes positive coverage')
def parameters(entries):return ['-Wno-WIDTH',f'-GENTRIES={entries}']
def cells():return {f'entries={e}/{g}':len([k for k in expected(e) if k.startswith(g+'/')]) for e in [4,8] for g in ['store','full']}
def check(data=None,quiet=False):
 d=json.loads((OUT/'results.json').read_text()) if data is None else data
 if BENCH.read_text()!=generated():raise ValueError('Independent observer derivative changed')
 if d['cpu']!=8 or d['status']!='pass' or d['scope']!=SCOPE or d['source_hashes']!=snapshot() or set(d['builds'])!={'4','8'} or len(d['runs'])!=4:raise ValueError('Wrong CPU8 adversarial scope/inventory')
 for entries in [4,8]:
  b=d['builds'][str(entries)]
  if b['cpu']!=8 or b['name']!=f'backlog7-adversarial-{entries}' or b['sources']!=sources() or b['top']!=TOP or b['include']!=INCLUDE or b['parameters']!=parameters(entries):raise ValueError('Wrong production RTL build/configuration')
  s.check_build(b,snapshot());r=d['runs'][0 if entries==4 else 1]
  text=s.check_run(r,b,['+SUITE=all'])
  if r['name']!=f'positive-{entries}' or r['observed']!=parse(text,r['exit_code'],entries):raise ValueError('Changed adversarial observation')
 for index,suite,mutation,diagnostic in [(2,'store','readiness','B7_ADV_STORE_CAPTURE'),(3,'full','redirect','B7_ADV_RECOVERY')]:
  r=d['runs'][index];text=s.check_run(r,d['builds']['4'],[f'+SUITE={suite}',f'+MUTATE={mutation}']);negative(text,r['exit_code'],diagnostic)
  if r['name']!=f'negative-{mutation}' or r['expected_fatal']!=diagnostic or 'observed' in r:raise ValueError('Wrong exact checker-negative binding')
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']!=[]:raise ValueError('Missing measured adversarial groups')
 if not quiet:print('PASS CPU8 G007 adversarial:60 independent store-readiness cells,49920 simultaneous full/redirect cells,2 exact checker negatives')
 return d
def run(a):
 OUT.mkdir(parents=True,exist_ok=True);BENCH.write_text(generated());before=snapshot();builds={};runs=[]
 for entries in [4,8]:
  b=s.build(8,f'backlog7-adversarial-{entries}',sources(),TOP,INCLUDE,a.verilator,a.jobs,before,OUT,parameters(entries));builds[str(entries)]=b
  r,text=s.run_one(b,['+SUITE=all'],OUT,f'positive-{entries}');r['observed']=parse(text,r['exit_code'],entries);runs.append(r)
 for suite,mutation,diagnostic in [('store','readiness','B7_ADV_STORE_CAPTURE'),('full','redirect','B7_ADV_RECOVERY')]:
  r,text=s.run_one(builds['4'],[f'+SUITE={suite}',f'+MUTATE={mutation}'],OUT,f'negative-{mutation}');negative(text,r['exit_code'],diagnostic);r['expected_fatal']=diagnostic;runs.append(r)
 if snapshot()!=before:raise ValueError('Sources changed during actual adversarial execution')
 s.write(OUT/'results.json',{'schema_version':1,'cpu':8,'status':'pass','source_hashes':before,'builds':builds,'runs':runs,'cells':cells(),'defined':len(cells()),'unhit':[],'scope':SCOPE});check()
def self_test():
 d=check(quiet=True);rejected=0
 def reject(fn):
  nonlocal rejected
  try:fn()
  except (ValueError,KeyError,TypeError):rejected+=1
  else:raise ValueError('Damaged adversarial evidence accepted')
 for key,value in [('status','open'),('scope','different'),('source_hashes',{}),('cells',{}),('defined',0),('unhit',['missing'])]:
  bad=copy.deepcopy(d);bad[key]=value;reject(lambda:check(bad,quiet=True))
 b=copy.deepcopy(d);b['builds']['4']['parameters']=['-GENTRIES=2'];reject(lambda:check(b,quiet=True))
 b=copy.deepcopy(d);b['runs'][0]['command']=['foreign'];reject(lambda:check(b,quiet=True))
 b=copy.deepcopy(d);b['runs'][0]['observed']={};reject(lambda:check(b,quiet=True))
 text=s.raw(d['runs'][0]['log']);line=next(v for v in text.splitlines() if v.startswith('CPU08_B7_ADV_CELL '))
 reject(lambda:parse(text.replace(line+'\n','',1),0,4));reject(lambda:parse(text+'\n'+line+'\n',0,4));reject(lambda:parse(text+'\n%Error: hidden failure\n',0,4))
 for r in d['runs'][2:]:
  raw=s.raw(r['log']);reject(lambda:negative(raw.replace(r['expected_fatal'],'WRONG_CHECKER'),r['exit_code'],r['expected_fatal']));reject(lambda:negative(raw+'\nCPU08_B7_ADV_PASS forged\n',r['exit_code'],r['expected_fatal']))
 print('PASS CPU8 adversarial damaged-record controls='+str(rejected))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
