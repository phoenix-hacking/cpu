#!/usr/bin/env python3
"""Re-execute CPU8 controlled ISA workloads with independent stall counters."""
from __future__ import annotations
import argparse,copy,importlib.util,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog5/metrics'
ORIGINAL='cores/cpu08/verification/backlog4/cpu08_backlog4_core_tb.sv';TB='cores/cpu08/verification/backlog5/metrics/cpu08_backlog5_metrics_tb.sv'
def load(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
support=load('cpu08_metrics_support','tools/cpu07-10-backlog4-support.py');prior=load('cpu08_metrics_prior','tools/cpu08-10-backlog4-core.py')
def bench():
 s=(ROOT/ORIGINAL).read_text().replace('module cpu08_backlog4_core_tb;','module cpu08_backlog5_metrics_tb;')
 anchor=';performance_cells++;'
 if s.count(anchor)!=1:raise ValueError('Changed observation anchor')
 return s.replace(anchor,''';
        $display("CPU08_BACKLOG5_STALLS workload=%0d baseline=%0d raw_wait_cycles=%0d waw_blocked_lanes=%0d queue_full_blocked_lanes=%0d head_incomplete_cycles=%0d out_of_order_completions=%0d",workload,mode,dbg.raw_waits,dbg.waw_stalls,dbg.queue_full_stalls,dbg.head_waits,dbg.out_of_order_completions);performance_cells++;''')
def sources():return [TB if p==ORIGINAL else p for p in prior.sources(8)]
def snap():return support.snapshot(sources()+[ORIGINAL,support.rel(SELF),'tools/cpu07-10-backlog4-support.py','tools/cpu08-10-backlog4-core.py',support.rel(OUT/'README.md')])
def metrics(text):
 matches=re.findall(r'^CPU08_BACKLOG5_STALLS workload=(\d+) baseline=(\d+) raw_wait_cycles=(\d+) waw_blocked_lanes=(\d+) queue_full_blocked_lanes=(\d+) head_incomplete_cycles=(\d+) out_of_order_completions=(\d+)$',text,re.M)
 rows=[dict(zip(['workload','baseline','raw_wait_cycles','waw_blocked_lanes','queue_full_blocked_lanes','head_incomplete_cycles','out_of_order_completions'],map(int,v))) for v in matches]
 if [(v['workload'],v['baseline']) for v in rows]!=[(w,b) for w in range(5) for b in range(2)]:raise ValueError('Incomplete stall counter experiment product')
 for field in ['raw_wait_cycles','waw_blocked_lanes','queue_full_blocked_lanes','head_incomplete_cycles','out_of_order_completions']:
  if not any(v[field]>0 for v in rows):raise ValueError('Unreached observed counter '+field)
 return rows
def prior_results():
 p=ROOT/'cores/cpu08/verification/backlog4/core/results.json';d=json.loads(p.read_text())
 return {'path':support.rel(p),'sha256':support.digest(p),'observed':next(v['observed'] for v in d['runs'] if v['name']=='performance')}
def check(d=None):
 if d is None:d=json.loads((OUT/'results.json').read_text())
 if (ROOT/TB).read_text()!=bench() or d['status']!='pass' or d['cpu']!=8:raise ValueError('Changed source-derived observation')
 b=d['build']
 if b['sources']!=sources() or b['top']!='cpu08_backlog5_metrics_tb' or b['name']!='backlog5-metrics' or b['include']!='cores/cpu08/verification/backlog4' or b['parameters']:raise ValueError('Wrong observation build')
 support.check_build(b,snap());text=support.check_run(d['run'],b,['+CASE=performance']);support.positive(text,d['run']['exit_code'])
 parsed=prior.parse(8,text,d['run']['exit_code'],'performance')
 if parsed!=prior_results()['observed'] or d['prior_results']!=prior_results() or d['metrics']!=metrics(text):raise ValueError('Observation changed original execution or measured values')
 expected={'metrics/'+kind:10 for kind in ['raw-wait-cycles','waw-blocked-lanes','queue-full-blocked-lanes','head-incomplete-cycles','out-of-order-completions']}
 if d['cells']!=expected:raise ValueError('Wrong metric coverage cells')
 print('PASS CPU8: five equal-trace concurrency experiments, separate RAW/WAW/full stalls and completion-head blocking')
 return d
def run(a):
 OUT.mkdir(parents=True,exist_ok=True);(ROOT/TB).write_text(bench())
 b=support.build(8,'backlog5-metrics',sources(),'cpu08_backlog5_metrics_tb','cores/cpu08/verification/backlog4',a.verilator,a.jobs,snap(),OUT)
 r,text=support.run_one(b,['+CASE=performance'],OUT,'metrics');support.positive(text,r['exit_code'])
 d={'schema_version':1,'cpu':8,'status':'pass','build':b,'run':r,'prior_results':prior_results(),'metrics':metrics(text),'cells':{'metrics/'+kind:10 for kind in ['raw-wait-cycles','waw-blocked-lanes','queue-full-blocked-lanes','head-incomplete-cycles','out-of-order-completions']}}
 support.write(OUT/'results.json',d);check()
def self_test():
 d=check();tests=[]
 for k,v in [('exit_code',1),('args',[]),('build_fingerprint','0'*64)]:
  b=copy.deepcopy(d);b['run'][k]=v;tests.append(b)
 for field in ['prior_results','metrics','cells']:
  b=copy.deepcopy(d);b[field]={};tests.append(b)
 for b in tests:
  try:check(b)
  except (ValueError,KeyError):pass
  else:raise ValueError('Damaged metric record accepted')
 print('PASS CPU8 metric damaged-record controls='+str(len(tests)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
