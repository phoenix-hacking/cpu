#!/usr/bin/env python3
"""Serial safety finite interface products and a real RTL failure/repair replay."""
from __future__ import annotations
import argparse,importlib.util,json,re,sys
from collections import Counter
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();SUPPORT='tools/cpu07-10-backlog4-support.py'
spec=importlib.util.spec_from_file_location('support',ROOT/SUPPORT);a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
def base(cpu):return f'cores/cpu{cpu:02d}/verification/backlog4'
def sources(cpu,mutant=False):
 s=f'cores/cpu{cpu:02d}';backend=f'{s}/rtl/cpu{cpu:02d}_backend.sv'
 return [s+'/rtl/cpu05_pkg.sv',s+'/rtl/cpu08_pkg.sv',(base(cpu)+'/mutant/cpu%02d_backend.sv'%cpu if mutant else backend),base(cpu)+f'/cpu{cpu:02d}_backlog4_tb.sv']
def mutation(cpu):
 original=(ROOT/f'cores/cpu{cpu:02d}/rtl/cpu{cpu:02d}_backend.sv').read_text()
 before='(port_id!=FU_SERIAL||age==0)' if cpu==10 else '(p!=FU_SERIAL||age==0)'
 if original.count(before)!=1:raise ValueError('mutation anchor changed')
 return original.replace(before,"1'b1 /* deliberate omitted serial-head authorization */")
def snap(cpu,mutant):
 names=sources(cpu,mutant)+[a.rel(SELF),SUPPORT,base(cpu)+'/backend_shared.svh',f'cores/cpu{cpu:02d}/verification/contract.md']
 if mutant:names += [f'cores/cpu{cpu:02d}/rtl/cpu{cpu:02d}_backend.sv']
 return a.snapshot(names)
def expected(cpu):
 if cpu==9:return {f'ready={r}:alias={alias}:mmio={m}:squash={s}:delay={d}' for r in range(4) for alias in range(2) for m in range(3) for s in range(2) for d in range(2)}
 return {f'memory={m}:older={o}:event={e}:arithmetic={v}:delay={d}' for m in range(4) for o in range(3) for e in range(3) for v in range(2) for d in range(2)}
def parse(cpu,text,code):
 a.positive(text,code);pattern=rf'^CPU{cpu:02d}_BACKLOG4_CELL id=CPU{cpu:02d}-V011 key=(\S+) checks=(\d+) cycles=(\d+) allocations=(\d+) issues=(\d+) completions=(\d+) retirements=(\d+)$'
 rows=re.findall(pattern,text,re.M);counts=Counter(r[0] for r in rows)
 if set(counts)!=expected(cpu) or any(n!=1 for n in counts.values()):raise ValueError('finite product cell mismatch')
 previous=[0]*6
 for row in rows:
  now=list(map(int,row[1:]));
  if any(x<=y for x,y in zip(now,previous)):raise ValueError('cell is not backed by additional checks/cycles/events')
  previous=now
 summ=re.findall(rf'^CPU{cpu:02d}_BACKLOG4_PASS (.+)$',text,re.M)
 if len(summ)!=1:raise ValueError('missing unique summary')
 fields={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',summ[0])}
 if fields['cells']!=len(expected(cpu)) or min(fields[k] for k in ['checks','cycles','allocations','issues','completions','retirements'])<=0:raise ValueError('vacuous summary')
 return {'cells':dict(sorted(counts.items())),'summary':fields}
def run(cpu,args):
 out=ROOT/base(cpu)/'backend';out.mkdir(parents=True,exist_ok=True);path=ROOT/base(cpu)/'mutant'/f'cpu{cpu:02d}_backend.sv';path.parent.mkdir(parents=True,exist_ok=True);path.write_text(mutation(cpu))
 records={'schema_version':1,'cpu':cpu,'builds':{},'runs':[]}
 for variant in ['baseline','mutant']:
  mut=variant=='mutant';b=a.build(cpu,'backend-'+variant,sources(cpu,mut),f'cpu{cpu:02d}_backlog4_tb',base(cpu),args.verilator,args.jobs,snap(cpu,mut),out);records['builds'][variant]=b
  r,text=a.run_one(b,[],out,variant)
  if mut:a.negative(text,r['exit_code'],'B4_SERIAL');r['expected_failure']='B4_SERIAL'
  else:r['observed']=parse(cpu,text,r['exit_code'])
  records['runs'].append(r);a.write(out/'results.json',records)
 b=records['builds']['baseline'];r,text=a.run_one(b,[],out,'repair-replay');r['observed']=parse(cpu,text,r['exit_code']);records['runs'].append(r)
 r,text=a.run_one(b,['+MUTATE=retire'],out,'oracle-negative');a.negative(text,r['exit_code'],'B4_RETIRE');r['expected_failure']='B4_RETIRE';records['runs'].append(r)
 a.write(out/'results.json',records);check(cpu)
def check(cpu):
 out=ROOT/base(cpu)/'backend';r=json.loads((out/'results.json').read_text())
 if r['cpu']!=cpu or set(r['builds'])!={'baseline','mutant'} or [v['name'] for v in r['runs']]!=['baseline','mutant','repair-replay','oracle-negative']:raise ValueError('incomplete failure/repair inventory')
 if (ROOT/base(cpu)/'mutant'/f'cpu{cpu:02d}_backend.sv').read_text()!=mutation(cpu):raise ValueError('unreviewed RTL mutation')
 for name,b in r['builds'].items():
  if b['sources']!=sources(cpu,name=='mutant') or b['name']!='backend-'+name or b['top']!=f'cpu{cpu:02d}_backlog4_tb' or b['include']!=base(cpu) or b['parameters']:raise ValueError('noncanonical compilation scope')
  a.check_build(b,snap(cpu,name=='mutant'))
 for row in r['runs']:
  b=r['builds']['mutant' if row['name']=='mutant' else 'baseline'];args=['+MUTATE=retire'] if row['name']=='oracle-negative' else [];text=a.check_run(row,b,args)
  if row['name'] in ['baseline','repair-replay']:
   if parse(cpu,text,row['exit_code'])!=row['observed']:raise ValueError('raw parsed cell evidence differs')
  else:a.negative(text,row['exit_code'],'B4_SERIAL' if row['name']=='mutant' else 'B4_RETIRE')
 if r['runs'][0]['observed']!=r['runs'][2]['observed']:raise ValueError('repaired source does not reproduce original pass')
 print(f'PASS CPU{cpu} backlog4 backend: {len(expected(cpu))} cells, exact serial-head RTL failure and identical repair replay',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--cpu',type=int,choices=[8,9,10],required=True);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));args=p.parse_args();run(args.cpu,args) if args.action=='run' else check(args.cpu)
if __name__=='__main__':main()
