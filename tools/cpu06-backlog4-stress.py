#!/usr/bin/env python3
"""Exhaustive reachable CPU06 fabric pressure, grant and sharing product."""
from __future__ import annotations
import argparse, copy, importlib.util, json, re, subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('cpu06_b4_stress_support',ROOT/'tools/cpu06-backlog4.py');base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT;SELF='tools/cpu06-backlog4-stress.py';base.TOPS['stress']='cpu06_backlog4_stress_tb'
original_names=base.source_names
sources=['cores/cpu06/rtl/cpu05_pkg.sv','cores/cpu06/rtl/cpu05_l2.sv','cores/cpu06/rtl/cpu06_pkg.sv','cores/cpu06/rtl/cpu06_l1.sv','cores/cpu06/rtl/cpu06_fabric.sv','cores/cpu06/verification/backlog4/cpu06_backlog4_stress_tb.sv']
base.source_names=lambda name:sources if name=='stress' else original_names(name)
def expected_winner(mask,rr):return next((rr+i)%3 for i in range(3) if mask&(1<<((rr+i)%3)))
def expected():return {f'{m}/{r}/{p}/{s}':expected_winner(m,r) for m in range(1,8) for r in range(3) for p in range(6) if p not in (2,3) or expected_winner(m,r)<2 for s in range(4)}
def snapshot():return {**base.source_hashes('stress'),SELF:base.sha(ROOT/SELF),'tools/cpu06-backlog4.py':base.sha(ROOT/'tools/cpu06-backlog4.py'),'tools/cpu04-07-backlog.py':base.sha(ROOT/'tools/cpu04-07-backlog.py')}
def parse(text):
 if re.search(r'%Fatal:|%Error:',text):raise ValueError('stress positive contains simulator error')
 observed={}
 for line in text.splitlines():
  if not line.startswith('CPU06_B4_STRESS_CELL'):continue
  m=re.fullmatch(r'CPU06_B4_STRESS_CELL mask=(\d+) rr=(\d+) phase=(\d+) sharing=(\d+) winner=(\d+)',line)
  if not m:raise ValueError('malformed stress observation')
  key='/'.join(m.groups()[:4]);winner=int(m[5])
  if key in observed or expected().get(key)!=winner:raise ValueError('duplicate/unexpected/wrong independently predicted RR winner')
  observed[key]=1
 if set(observed)!=set(expected()):raise ValueError('incomplete reachable stress product')
 match=re.findall(r'^CPU06_B4_STRESS_PASS cells=448 checks=(\d+) transactions=(\d+) external=(\d+) interventions=(\d+)$',text,re.M)
 if len(match)!=1 or any(int(v)==0 for v in match[0]) or int(match[0][1])<2000:raise ValueError('missing substantial checked fabric work')
 if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('missing unique normal finish')
 return {'fabric/'+k:v for k,v in observed.items()}
CONTROL=[('grant','+CORRUPT_STRESS_GRANT','CPU06_B4_STRESS_ORACLE CPU06_B4_STRESS_GRANT independent RR winner'),
 ('owner','+CORRUPT_STRESS_OWNER','CPU06_B4_STRESS_ORACLE CPU06_B4_STRESS_OWNER no younger grant while resource full'),
 ('stability','+CORRUPT_STRESS_STABILITY','CPU06_B4_STRESS_ORACLE CPU06_B4_STRESS_STABILITY held client payload')]
small_spec=importlib.util.spec_from_file_location('cpu06_stress_rejections',ROOT/'tools/cpu04-07-backlog.py');small=importlib.util.module_from_spec(small_spec);small_spec.loader.exec_module(small)
REACHABILITY={'global_accepted_capacity':1,'dma_dirty_writeback':'excluded: DMA firewall restricts to uncached DMA_BASE..DMA_LIMIT',
 'boot_stage':'not fabricated as a unit input; bind actual production-hart boot-stage observations in the separate stress-boot report',
 'independent_fifo_full_combinations':'not implemented: one owner blocks new grants through response drain'}
def run(tool,jobs):
 before=snapshot();binary,b=base.build('stress',tool,jobs);metadata={'source_hashes':before,'binary_sha256':b['binary_sha256']};rows=[]
 for name,args,signature in [('positive',[],None),*[(n,[a],s) for n,a,s in CONTROL]]:
  command=[str(binary),*args];log=OUT/('stress-'+name+'.log');code=base.execute(command,log,metadata)
  body=base.body(log.read_text(),command,metadata)
  if signature:small.exact_rejection(body,code,signature)
  elif code:raise ValueError('stress positive executable failed: '+body[-2500:])
  else:parse(body)
  rows.append({'name':name,'command':command,'exit_code':code,'log':base.rel(log),'log_sha256':base.sha(log),'expected_fatal':signature})
 if snapshot()!=before:raise ValueError('stress source changed during execution')
 report={'schema_version':1,'cpu':6,'status':'pass','source_hashes':before,'build':b,'run_metadata':metadata,'runs':rows,
  'cells':parse(base.body((OUT/'stress-positive.log').read_text(),rows[0]['command'],metadata)),'defined':448,'unhit':[],
  'reachability':REACHABILITY,'functional_coverage_from_negatives':False}
 base.dump(OUT/'stress-results.json',report);check(report)
def check(report=None):
 r=json.loads((OUT/'stress-results.json').read_text()) if report is None else report
 if r['schema_version']!=1 or r['cpu']!=6 or r['status']!='pass' or r['source_hashes']!=snapshot():raise ValueError('stale/wrong stress binding')
 base.check_build('stress',r['build']);directory=r['build']['directory'];binary=str(Path(directory)/'sim')
 metadata={'source_hashes':snapshot(),'binary_sha256':r['build']['binary_sha256']}
 if r['run_metadata']!=metadata or len(r['runs'])!=4:raise ValueError('stress metadata/run inventory changed')
 for v,(name,args,signature) in zip(r['runs'],[('positive',[],None),*[(n,[a],s) for n,a,s in CONTROL]]):
  path=OUT/('stress-'+name+'.log');command=[binary,*args]
  if v['name']!=name or v['command']!=command or v['log']!=base.rel(path) or v['log_sha256']!=base.sha(path) or v['expected_fatal']!=signature:raise ValueError('stress command/log/diagnostic mismatch')
  text=base.body(path.read_text(),command,metadata)
  if signature:small.exact_rejection(text,v['exit_code'],signature)
  elif v['exit_code']!=0 or r['cells']!=parse(text):raise ValueError('fabric stress raw observations changed')
 if r['defined']!=448 or r['unhit']!=[] or r['functional_coverage_from_negatives'] is not False or r['reachability']!=REACHABILITY:raise ValueError('wrong measured product summary')
 print('PASS CPU06 exhaustive fabric stress:448 reachable pressure/grant/sharing cells;3 exact controls',flush=True);return r
def self_test():
 original=check();count=0
 for field in ('source_hashes','cells','defined','unhit','runs','run_metadata','reachability'):
  bad=copy.deepcopy(original);bad[field]=None
  try:check(bad)
  except (ValueError,KeyError,TypeError):count+=1
  else:raise ValueError('damaged stress archive accepted')
 raw=base.body((OUT/'stress-positive.log').read_text(),original['runs'][0]['command'],original['run_metadata'])
 marker=next(l for l in raw.splitlines() if l.startswith('CPU06_B4_STRESS_CELL'))
 for bad in (raw.replace(marker+'\n','',1),raw+marker+'\n',raw.replace('winner=0','winner=2',1),raw+'%Fatal: unrelated\n'):
  try:parse(bad)
  except ValueError:count+=1
  else:raise ValueError('wrong pressure product or grant accepted')
 for v in original['runs'][1:]:
  negative=base.body((ROOT/v['log']).read_text(),v['command'],original['run_metadata'])
  try:small.exact_rejection(negative.replace(v['expected_fatal'],'UNRELATED_CHECKER',1),v['exit_code'],v['expected_fatal'])
  except ValueError:count+=1
  else:raise ValueError('unrelated pressure negative accepted')
 print(f'PASS CPU06 fabric stress damaged-evidence controls={count}',flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
 try:
  if a.action=='run':run(a.verilator,a.jobs)
  elif a.action=='self-test':self_test()
  else:check()
 except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as e:raise SystemExit('FAIL CPU06 stress: '+str(e))
