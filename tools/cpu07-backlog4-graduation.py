#!/usr/bin/env python3
"""Replay the repaired CPU7 unit and review retained same-work width traces."""
from __future__ import annotations
import argparse,gzip,hashlib,importlib.util,json,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();SUPPORT='tools/cpu07-10-backlog4-support.py';BASE='cores/cpu07/verification/backlog4'
def module(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
a=module('support',SUPPORT);prior=module('prior','tools/cpu04-07-backlog2.py')
def snap():
 return a.snapshot(prior.sources(7,'unit')[0]+[a.rel(SELF),SUPPORT,'tools/cpu04-07-backlog2.py','tools/cpu04-07-backlog.py','cores/cpu07/verification/sources.json'])
def retained():
 prior.check(7)
 subprocess.run([sys.executable,'tools/cpu07-backlog2-prediction.py','check'],cwd=ROOT,check=True)
 path='cores/cpu07/verification/backlog2/results.json';old=json.loads((ROOT/path).read_text());unit=next(c for c in old['campaigns'] if c['stage']=='unit');failure=unit['controls'][0]
 pp='cores/cpu07/verification/backlog2/prediction/results.json';p=json.loads((ROOT/pp).read_text());variant=p['variants'][0]
 comparisons=[]
 for pair in [(0,1),(2,3)]:
  equal={}
  for label in ['hart0','hart1','memory']:
   text=gzip.decompress((ROOT/variant['traces'][label]['path']).read_bytes()).decode();groups={k:[] for k in pair}
   for line in text.splitlines():
    match=re.search(r'case=(\d+)',line)
    if match and int(match[1]) in groups:groups[int(match[1])].append(re.sub(r'case=\d+','case=CONTROL',line))
   if not groups[pair[0]] or groups[pair[0]]!=groups[pair[1]]:raise ValueError('width controls do not execute identical architectural work')
   equal[label]={'records':len(groups[pair[0]]),'sha256':hashlib.sha256(('\n'.join(groups[pair[0]])+'\n').encode()).hexdigest()}
  rows=[variant['cases'][k] for k in pair]
  if rows[0]['events']!=rows[1]['events'] or rows[0]['pairs']!=0 or rows[0]['cycles0']<=rows[1]['cycles0']:raise ValueError('invalid controlled width comparison')
  comparisons.append({'cases':pair,'events':rows[0]['events'],'one_cycle_count':rows[0]['cycles0'],'two_cycle_count':rows[1]['cycles0'],'pairs':rows[1]['pairs'],'equal_architecture':equal})
 if comparisons[0]['pairs']<60 or comparisons[1]['pairs']!=1:raise ValueError('independence and RAW-limited regimes not reached')
 return {'prior_unit_archive':{'path':path,'sha256':a.digest(ROOT/path)},'rtl_failure':{'log':failure['log'],'sha256':failure['log_sha256'],'command':failure['command'],'expected_fatal':failure['expected_fatal'],'mutation':failure['mutation']},'prior_prediction_archive':{'path':pp,'sha256':a.digest(ROOT/pp)},'width_experiments':comparisons},unit['runs'][0]['cells']
def run(args):
 out=ROOT/BASE/'graduation';out.mkdir(parents=True,exist_ok=True);evidence,cells=retained();sources,top=prior.sources(7,'unit');b=a.build(7,'repaired-unit',sources,top,'cores/cpu07/verification/backlog2',args.verilator,args.jobs,snap(),out)
 row,text=a.run_one(b,['+MAX_DELAY=0'],out,'repair-replay');a.positive(text,row['exit_code']);observed=prior.parse(7,'unit',text)
 if observed!=cells:raise ValueError('repaired implementation does not recover all prior finite unit cells')
 row['cells']=observed;r={'schema_version':1,'cpu':7,'build':b,'repair':row,'retained':evidence};a.write(out/'results.json',r);check()
def check():
 r=json.loads((ROOT/BASE/'graduation/results.json').read_text());evidence,cells=retained();b=r['build'];sources,top=prior.sources(7,'unit')
 if r['cpu']!=7 or r['retained']!=json.loads(json.dumps(evidence)) or b['sources']!=sources or b['top']!=top or b['name']!='repaired-unit' or b['include']!='cores/cpu07/verification/backlog2' or b['parameters']:raise ValueError('graduation source/evidence/command scope differs')
 a.check_build(b,snap());text=a.check_run(r['repair'],b,['+MAX_DELAY=0']);a.positive(text,r['repair']['exit_code']);observed=prior.parse(7,'unit',text)
 if observed!=cells or observed!=r['repair']['cells']:raise ValueError('repair coverage differs')
 print('PASS CPU7 graduation: actual saved-index RTL failure, current repaired-unit replay, exact same-work width/RAW-limit controls',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));args=p.parse_args();run(args) if args.action=='run' else check()
if __name__=='__main__':main()
