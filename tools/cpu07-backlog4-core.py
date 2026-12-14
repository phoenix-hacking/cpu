#!/usr/bin/env python3
"""Real CPU7 serial control/fault, candidate position and cold-reset matrices."""
from __future__ import annotations
import argparse,importlib.util,json,re
from collections import Counter
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();SUPPORT='tools/cpu07-10-backlog4-support.py';BASE='cores/cpu07/verification/backlog4'
spec=importlib.util.spec_from_file_location('support',ROOT/SUPPORT);a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
def sources():
 d=json.loads((ROOT/'cores/cpu07/verification/sources.json').read_text());return d['tiers']['inherited']['sources'][:-1]+[BASE+'/cpu07_backlog4_core_tb.sv']
def snapshot():
 names=sources()+[a.rel(SELF),SUPPORT,'cores/cpu07/verification/sources.json','cores/cpu07/verification/contract.md']
 names += [a.rel(p) for p in sorted((ROOT/'cores/cpu07/verification/vectors/fp').glob('*')) if p.is_file()]
 return a.snapshot(names)
def expected():
 return {'CPU07-V011':{f'older={o}:younger={y}:mask={m}:delay={d}' for o in range(5) for y in range(5) for m in range(2) for d in range(2)},
 'CPU07-V005':{f'lane={l}:fault={f}:other={o}:irq={i}' for l in range(2) for f in range(5) for o in range(5) for i in range(2)},
 'CPU07-V004':{f'kind={k}:second={s}:outcome={o}:outcome2={q}:lane={l}:alignment={v}' for k in range(3) for s in range(4) for o in range(2) if k==0 or o==1 for q in range(2 if s==1 else 1) for l in range(2) for v in range(2)},
 'CPU07-V012':({f'response={r}:layout={m}:presented={p}' for r in range(3) for m in range(2) for p in range(2)} | {f'boundary={b}:layout={m}:after={e}' for b in range(2) for m in range(2) for e in range(2)} | {f'paired={p}:edge={e}' for p in range(2) for e in range(2)})}
def parse(text,code):
 a.positive(text,code);pattern=r'^CPU07_BACKLOG4_CORE_CELL id=(CPU07-V\d+) key=(\S+) checks=(\d+) events=(\d+) bus=(\d+) target=(\d+) other=(\d+) masks=(\d+) irq=(\d+)$'
 found={k:Counter() for k in expected()};prev=(0,0,0)
 for row in re.findall(pattern,text,re.M):
  if row[0] not in found:raise ValueError('unknown original requirement')
  found[row[0]][row[1]]+=1;now=tuple(map(int,row[2:5]))
  if any(x<=y for x,y in zip(now,prev)):raise ValueError('cell lacks measured new checking/events/bus activity')
  prev=now
 if {k:set(v) for k,v in found.items()}!=expected() or any(n!=1 for v in found.values() for n in v.values()):raise ValueError('missing/duplicated finite cells')
 summaries=re.findall(r'^CPU07_BACKLOG4_CORE_PASS (.+)$',text,re.M)
 if len(summaries)!=1:raise ValueError('missing summary')
 summary={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',summaries[0])}
 if summary['cells']!=304 or summary['resets']!=24 or min(summary[k] for k in ['checks','events','bus','holds','data','fetch'])<=0:raise ValueError('vacuous execution')
 serial=re.findall(r'^CPU07_BACKLOG4_SERIAL_STATE key=(\S+) prefix=(\d+) request_holds=(\d+) response_waits=(\d+) recoveries=(\d+)$',text,re.M)
 branch=re.findall(r'^CPU07_BACKLOG4_BRANCH_STATE key=(\S+) prefix=(\d+) request_holds=(\d+) response_waits=(\d+) recoveries=(\d+)$',text,re.M)
 reset=re.findall(r'^CPU07_BACKLOG4_RESET_STATE response=(\d+) layout=(\d+) presented=(\d+) prior_candidate=(\d+) current_candidate=(\d+) allocated=(\d+) pending=(\d+) physical=(\d+)$',text,re.M)
 if {v[0] for v in serial}!=expected()['CPU07-V011'] or len(serial)!=100 or {v[0] for v in branch}!=expected()['CPU07-V004'] or len(branch)!=80 or len(reset)!=12:raise ValueError('missing measured prefix/stall/reset witnesses')
 for row in serial+branch:
  key=dict((k,int(v)) for k,v in re.findall(r'(\w+)=(\d+)',row[0]));delayed=key.get('delay',key.get('alignment'))
  if delayed and min(int(row[2]),int(row[3]))<=0:raise ValueError('scheduled stalls not physically observed')
  if int(row[1]) not in (1,2):raise ValueError('invalid accepted prefix')
 for row in reset:
  kind,layout,presented,prior_mask,current_mask,allocated,pending,physical=map(int,row)
  if prior_mask!=(0 if kind==0 else (3 if layout==0 else 1)) or current_mask!=0 or allocated!=(0 if kind==0 else 1) or (kind==2 and pending!=1):raise ValueError('reset witness confuses prior/current candidate or allocated group')
 boundary=re.findall(r'^CPU07_BACKLOG4_BOUNDARY_STATE boundary=(\d+) layout=(\d+) after=(\d+) prior_candidate=(\d+) current_candidate=(\d+) allocated=(\d+) recovery=(\d+) cancel=(\d+) pending_response=(\d+)$',text,re.M)
 if len(boundary)!=8 or {(int(v[0]),int(v[1]),int(v[2])) for v in boundary}!={(b,l,e) for b in range(2) for l in range(2) for e in range(2)}:raise ValueError('missing reachable redirect/cancel reset cell')
 for row in boundary:
  b,l,e,prior_mask,current_mask,allocated,recovery,cancel,pending=map(int,row)
  if prior_mask!=(3 if l==0 else 1) or current_mask!=0 or allocated!=1 or recovery!=int(b==0) or cancel!=int(b==1) or pending!=0:raise ValueError('wrong redirect/cancel/reset witness')
 paired=re.findall(r'^CPU07_BACKLOG4_PAIR_RESET_STATE paired=(\d+) edge=(\d+) prior_candidate=(\d+) current_candidate=(\d+) allocated=(\d+) pending=(\d+) response=(\d+) presented=(\d+)$',text,re.M)
 if len(paired)!=4 or {(int(v[0]),int(v[1])) for v in paired}!={(p,e) for p in range(2) for e in range(2)}:raise ValueError('missing allocated-two-lane reset cell')
 for row in paired:
  p,e,prior_mask,current_mask,allocated,pending,response,presented=map(int,row)
  if prior_mask!=3 or current_mask!=0 or allocated!=3 or pending!=1 or response!=int(p==0) or (p==0 and presented!=e):raise ValueError('wrong paired allocation/response reset witness')
 return {'paired_reset_witnesses':[list(v) for v in paired],'boundary_witnesses':[list(v) for v in boundary],'cells':{k:dict(v) for k,v in found.items()},'summary':summary,'serial_witnesses':[list(v) for v in serial],'branch_witnesses':[list(v) for v in branch],'reset_witnesses':[list(v) for v in reset]}
def run(args):
 out=ROOT/BASE/'core';out.mkdir(parents=True,exist_ok=True)
 build=a.build(7,'core',sources(),'cpu07_backlog4_core_tb',BASE,args.verilator,args.jobs,snapshot(),out)
 results={'schema_version':1,'cpu':7,'build':build,'runs':[]}
 for name,extra in [('baseline',[]),('oracle-negative',['+MUTATE=retire'])]:
  row,text=a.run_one(build,extra,out,name)
  if name=='baseline':row['observed']=parse(text,row['exit_code'])
  else:a.negative(text,row['exit_code'],'CPU05_DIFF');row['expected_failure']='CPU05_DIFF'
  results['runs'].append(row);a.write(out/'results.json',results)
 check()
def check():
 r=json.loads((ROOT/BASE/'core/results.json').read_text());b=r['build']
 if r['cpu']!=7 or b['sources']!=sources() or b['top']!='cpu07_backlog4_core_tb' or b['name']!='core' or b['include']!=BASE or b['parameters']:raise ValueError('noncanonical compilation')
 a.check_build(b,snapshot())
 if [v['name'] for v in r['runs']]!=['baseline','oracle-negative']:raise ValueError('incomplete run inventory')
 for row in r['runs']:
  negative=row['name']=='oracle-negative';text=a.check_run(row,b,['+MUTATE=retire'] if negative else [])
  if negative:a.negative(text,row['exit_code'],'CPU05_DIFF')
  elif parse(text,row['exit_code'])!=row['observed']:raise ValueError('raw cells mismatch')
 print('PASS CPU7 backlog4 core: 304 finite control/fault/serial/reset cells and exact ISA checker rejection',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));args=p.parse_args();run(args) if args.action=='run' else check()
if __name__=='__main__':main()
