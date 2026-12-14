#!/usr/bin/env python3
"""Replay the checked predictor workload with separately counted miss denominators."""
from __future__ import annotations
import argparse,copy,gzip,importlib.util,json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu07/verification/backlog5/metrics'
ORIGINAL='cores/cpu07/verification/backlog2/cpu07_backlog2_unit_tb.sv';TB='cores/cpu07/verification/backlog5/metrics/cpu07_backlog5_metrics_tb.sv'
def load(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
support=load('metrics_support','tools/cpu07-10-backlog4-support.py');prior=load('metrics_prior','tools/cpu04-07-backlog2.py')
def bench():
 s=(ROOT/ORIGINAL).read_text().replace('module cpu07_backlog2_unit_tb;','module cpu07_backlog5_metrics_tb;')
 s=s.replace('  int unsigned pairing_checks = 0, predictor_checks = 0, hint_checks = 0;','  int unsigned total_branches=0,total_direction_misses=0,total_target_attempts=0,total_target_misses=0;\n  int unsigned pairing_checks = 0, predictor_checks = 0, hint_checks = 0;')
 anchor='        total_resolutions++;'
 if s.count(anchor)!=1:raise ValueError('Changed observation anchor')
 s=s.replace(anchor,anchor+'''\n        if(actual_kind==CF_BRANCH)begin total_branches++;if(saved_taken!=actual_taken)total_direction_misses++;end
        if(actual_taken&&saved_taken)begin total_target_attempts++;if(saved_next!=actual_target)total_target_misses++;end''')
 s=s.replace('    $finish;','''    $display("CPU07_BACKLOG5_METRICS branches=%0d direction_misses=%0d predicted_taken_actual_taken=%0d target_misses=%0d",total_branches,total_direction_misses,total_target_attempts,total_target_misses);
    $finish;''')
 return s

def sources():
 files,top=prior.sources(7,'unit');files=[TB if p==ORIGINAL else p for p in files]
 return files,'cpu07_backlog5_metrics_tb'
def snap():
 return support.snapshot(sources()[0]+[ORIGINAL,support.rel(SELF),'tools/cpu07-10-backlog4-support.py','tools/cpu04-07-backlog2.py','tools/cpu04-07-backlog.py',support.rel(OUT/'README.md')])
def metrics(text):
 matches=re.findall(r'^CPU07_BACKLOG5_METRICS branches=(\d+) direction_misses=(\d+) predicted_taken_actual_taken=(\d+) target_misses=(\d+)$',text,re.M)
 if len(matches)!=1:raise ValueError('Missing separate rate counters')
 b,d,t,m=map(int,matches[0])
 if not 0<d<=b or not 0<m<=t:raise ValueError('Miss predicates were not reached')
 return {'branches':b,'direction_misses':d,'predicted_taken_actual_taken':t,'target_misses':m,'direction_miss_rate':d/b,'target_miss_rate':m/t}
def width():
 path='cores/cpu07/verification/backlog2/prediction/results.json';d=json.loads((ROOT/path).read_text());v=d['variants'][0]
 traces=v['traces']['hart0'];p=ROOT/traces['path']
 if support.digest(p)!=traces['sha256']:raise ValueError('Changed prior architectural trace')
 text=gzip.decompress(p.read_bytes()).decode();out=[]
 for c in v['cases'][:4]:
  matches=re.findall(r'^STATE case='+str(c['case'])+r' events=(\d+) ',text,re.M)
  if len(matches)!=1:raise ValueError('No exact hart-zero event denominator')
  events=int(matches[0]);actual=sum(line.startswith('EVENT case='+str(c['case'])+' ') for line in text.splitlines())
  if events!=actual or events+1!=c['events']:raise ValueError('Wrong per-hart event attribution')
  groups=events-c['pairs'];cycles=c['cycles0']
  out.append({'case':c['case'],'scenario':'independent' if c['scenario']==0 else 'RAW-dependent','width':1+c['wide'],'hart0_events':events,'hart0_cycles':cycles,'hart0_ipc':events/cycles,'pairs':c['pairs'],'retirement_groups':groups,'lane0_events':groups,'lane1_events':c['pairs'],'lane0_per_cycle':groups/cycles,'lane1_per_cycle':c['pairs']/cycles,'lane1_fraction_of_retirement_groups':c['pairs']/groups})
 return {'prior_archive':{'path':path,'sha256':support.digest(ROOT/path)},'hart0_trace':traces,'comparisons':out}
def expected_cells():
 old=json.loads((ROOT/'cores/cpu07/verification/backlog2/results.json').read_text());return next(c for c in old['campaigns'] if c['stage']=='unit')['runs'][0]['cells']
def check(d=None):
 if d is None:d=json.loads((OUT/'results.json').read_text())
 if (ROOT/TB).read_text()!=bench() or d['status']!='pass':raise ValueError('Changed source-derived observation')
 b=d['build'];fs,top=sources()
 if b['sources']!=fs or b['top']!=top or b['name']!='backlog5-metrics' or b['include']!='cores/cpu07/verification/backlog2' or b['parameters']:raise ValueError('Wrong observation build')
 support.check_build(b,snap());text=support.check_run(d['run'],b,['+SEED=1','+MAX_DELAY=7']);support.positive(text,d['run']['exit_code'])
 if prior.parse(7,'unit',text)!=expected_cells() or d['predictor_metrics']!=metrics(text) or d['width_metrics']!=width():raise ValueError('Metrics differ from checked execution')
 if d['cells']!={'metrics/direction-miss-rate':1,'metrics/target-miss-rate':1,'metrics/per-hart-ipc':4,'metrics/retirement-lane-utilization':4}:raise ValueError('Wrong metrics cells')
 print('PASS CPU7 separately measured direction/target rates and trace-derived per-hart IPC/lane utilization')
 return d

def run(a):
 OUT.mkdir(parents=True,exist_ok=True);(ROOT/TB).write_text(bench());fs,top=sources();b=support.build(7,'backlog5-metrics',fs,top,'cores/cpu07/verification/backlog2',a.verilator,a.jobs,snap(),OUT)
 r,text=support.run_one(b,['+SEED=1','+MAX_DELAY=7'],OUT,'metrics');support.positive(text,r['exit_code'])
 d={'schema_version':1,'cpu':7,'status':'pass','build':b,'run':r,'predictor_metrics':metrics(text),'width_metrics':width(),'cells':{'metrics/direction-miss-rate':1,'metrics/target-miss-rate':1,'metrics/per-hart-ipc':4,'metrics/retirement-lane-utilization':4}}
 support.write(OUT/'results.json',d);check()
def self_test():
 d=check();tests=[]
 for k,v in [('exit_code',1),('args',[]),('build_fingerprint','0'*64)]:
  b=copy.deepcopy(d);b['run'][k]=v;tests.append(b)
 for field in ['predictor_metrics','width_metrics','cells']:
  b=copy.deepcopy(d);b[field]={};tests.append(b)
 for b in tests:
  try:check(b)
  except (ValueError,KeyError):pass
  else:raise ValueError('Damaged metrics accepted')
 print('PASS CPU7 metrics damaged-record controls='+str(len(tests)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
