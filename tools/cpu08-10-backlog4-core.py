#!/usr/bin/env python3
"""CPU8--10 real ISA serial integration and controlled concurrency experiments."""
from __future__ import annotations
import argparse,importlib.util,json,re
from collections import Counter
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();SUPPORT='tools/cpu07-10-backlog4-support.py'
spec=importlib.util.spec_from_file_location('support',ROOT/SUPPORT);a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
def base(cpu):return f'cores/cpu{cpu:02d}/verification/backlog4'
def wrapper(cpu):
 s=(ROOT/f'cores/cpu{cpu:02d}/rtl/cpu{cpu:02d}_core.sv').read_text();s=s.replace(f'module cpu{cpu:02d}_core',f'module cpu{cpu:02d}_backlog4_controlled_core').replace('input logic clk_i,rst_ni,','input logic clk_i,rst_ni,\n  input logic serial_baseline_i,')
 s=s.replace('logic[1:0] dispatch_valid,dispatch_ready;','logic[1:0] dispatch_valid,dispatch_ready,front_valid,front_ready;\n  logic dispatch_gate;\n  assign dispatch_gate=!serial_baseline_i||empty;\n  assign dispatch_valid[0]=front_valid[0]&&dispatch_gate;\n  assign dispatch_valid[1]=front_valid[1]&&dispatch_gate&&!serial_baseline_i;\n  assign front_ready[0]=dispatch_ready[0]&&dispatch_gate;\n  assign front_ready[1]=dispatch_ready[1]&&dispatch_gate&&!serial_baseline_i;')
 return s.replace('.dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready)','.dispatch_valid_o(front_valid),.dispatch_ready_i(front_ready)')
def sources(cpu):
 stage=f'cores/cpu{cpu:02d}';d=json.loads((ROOT/stage/'verification/sources.json').read_text());return d['tiers']['inherited']['sources'][:-1]+[stage+'/tb/cpu08_program_pkg.sv',base(cpu)+f'/cpu{cpu:02d}_backlog4_controlled_core.sv',base(cpu)+f'/cpu{cpu:02d}_backlog4_core_tb.sv']
def snap(cpu):
 if (ROOT/base(cpu)/f'cpu{cpu:02d}_backlog4_controlled_core.sv').read_text()!=wrapper(cpu):raise ValueError('unreviewed controlled core transformation')
 names=sources(cpu)+[a.rel(SELF),SUPPORT,f'cores/cpu{cpu:02d}/verification/sources.json',f'cores/cpu{cpu:02d}/verification/contract.md']
 names += [a.rel(p) for p in sorted((ROOT/f'cores/cpu{cpu:02d}/verification/vectors/fp').glob('*')) if p.is_file()]
 return a.snapshot(names)
def expected(cpu):
 if cpu==9:return {f'ready={r}:alias={v}:mmio={m}:squash={s}:delay={d}' for r in range(4) for v in range(2) for m in range(3) for s in range(2) for d in range(2)}
 return {f'kind={k}:event={e}:padding={p}:delay={d}' for k in range(4) for e in range(3) for p in range(2) for d in range(2)}
def parse(cpu,text,code,case):
 a.positive(text,code);summary=re.findall(rf'^CPU{cpu:02d}_BACKLOG4_CORE_PASS cells=(\d+) performance=(\d+) checks=(\d+) events=(\d+)$',text,re.M)
 if len(summary)!=1:raise ValueError('missing unique core summary')
 summary=dict(zip(['cells','performance','checks','events'],map(int,summary[0])))
 if min(summary[k] for k in ['checks','events'])<=0:raise ValueError('vacuous ISA comparisons')
 if case=='memory':
  rows=re.findall(rf'^CPU{cpu:02d}_BACKLOG4_CORE_CELL key=(\S+) checks=(\d+) events=(\d+) memory=(\d+) serial=(\d+) arithmetic=(\d+) irq=(\d+)$',text,re.M);hits=Counter(r[0] for r in rows)
  if set(hits)!=expected(cpu) or any(n!=1 for n in hits.values()) or summary['cells']!=len(expected(cpu)) or summary['performance']!=0:raise ValueError('core finite product missing')
  prev=(0,0)
  for row in rows:
   now=(int(row[1]),int(row[2]))
   if any(x<=y for x,y in zip(now,prev)) or int(row[4])<=0:raise ValueError('unexecuted core cell')
   prev=now
  return {'cells':dict(hits),'summary':summary}
 rows=re.findall(rf'^CPU{cpu:02d}_BACKLOG4_PERFORMANCE workload=(\d+) baseline=(\d+) events=(\d+) cycles=(\d+) occupancy=(\d+) full_cycles=(\d+) physical_empty=(\d+) stalls=(\d+) trace=(\d+)$',text,re.M)
 values=[dict(zip(['workload','baseline','events','cycles','occupancy','full_cycles','physical_empty','stalls','trace'],map(int,row))) for row in rows]
 if [(v['workload'],v['baseline']) for v in values]!=[(w,b) for w in range(5) for b in range(2)] or summary['performance']!=10 or summary['cells']!=0:raise ValueError('controlled workload inventory differs')
 for normal,serial in zip(values[::2],values[1::2]):
  if normal['events']!=serial['events'] or normal['trace']!=normal['events'] or serial['trace']!=serial['events'] or normal['cycles']>=serial['cycles'] or serial['occupancy']>1:raise ValueError('controlled same-work/concurrency baseline failed')
 stress=values[2]
 if stress['stalls']<=0 or (cpu==10 and stress['physical_empty']<=0) or (cpu!=10 and (stress['occupancy']!=8 or stress['full_cycles']<=0)):raise ValueError('resource limit never reached')
 return {'experiments':values,'summary':summary}
def run(cpu,args):
 out=ROOT/base(cpu)/'core';out.mkdir(parents=True,exist_ok=True);b=a.build(cpu,'controlled-core',sources(cpu),f'cpu{cpu:02d}_backlog4_core_tb',base(cpu),args.verilator,args.jobs,snap(cpu),out)
 r={'schema_version':1,'cpu':cpu,'build':b,'runs':[]}
 for name,extra in [('memory',['+CASE=memory']),('performance',['+CASE=performance']),('oracle-negative',['+CASE=memory','+MUTATE'])]:
  row,text=a.run_one(b,extra,out,name)
  if name=='oracle-negative':a.negative(text,row['exit_code'],'B4_CORE_ISA');row['expected_failure']='B4_CORE_ISA'
  else:row['observed']=parse(cpu,text,row['exit_code'],name)
  r['runs'].append(row);a.write(out/'results.json',r)
 check(cpu)
def check(cpu):
 r=json.loads((ROOT/base(cpu)/'core/results.json').read_text());b=r['build']
 if r['cpu']!=cpu or b['sources']!=sources(cpu) or b['top']!=f'cpu{cpu:02d}_backlog4_core_tb' or b['name']!='controlled-core' or b['include']!=base(cpu) or b['parameters']:raise ValueError('noncanonical core compiler scope')
 a.check_build(b,snap(cpu))
 if [v['name'] for v in r['runs']]!=['memory','performance','oracle-negative']:raise ValueError('incomplete core evidence')
 for row in r['runs']:
  args=['+CASE=memory','+MUTATE'] if row['name']=='oracle-negative' else ['+CASE='+row['name']];text=a.check_run(row,b,args)
  if row['name']=='oracle-negative':a.negative(text,row['exit_code'],'B4_CORE_ISA')
  elif parse(cpu,text,row['exit_code'],row['name'])!=row['observed']:raise ValueError('recorded parsed results differ')
 print(f'PASS CPU{cpu} backlog4 core: {len(expected(cpu))} serial ISA cells,5 controlled equal-trace experiments, reached resource limit, exact checker failure',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--cpu',type=int,choices=[8,9,10],required=True);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));args=p.parse_args();run(args.cpu,args) if args.action=='run' else check(args.cpu)
if __name__=='__main__':main()
