#!/usr/bin/env python3
"""Corruption controls for durable CPU4-7 backlog2 source/build/run ownership."""
import copy,importlib.util,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def module(name):
 s=importlib.util.spec_from_file_location(name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
runner=module('cpu04-07-backlog2');prediction=module('cpu07-backlog2-prediction')
def rejects(call,label):
 try:call()
 except (ValueError,KeyError,FileNotFoundError,IndexError):return 1
 raise ValueError('damaged evidence accepted: '+label)
def missing(path,call,label):
 backup=path.with_name(path.name+'.archive-test-backup')
 if backup.exists():raise ValueError('unexpected prior backup')
 path.rename(backup)
 try:return rejects(call,label)
 finally:backup.rename(path)
def main():
 count=0
 for cpu in (4,5,6,7):
  r=runner.check(cpu);c=r['campaigns'][0];baseline=ROOT/f'cores/cpu{cpu:02}/verification/backlog2'/f'{c["stage"]}-build.json'
  count+=missing(baseline,lambda:runner.check(cpu),'missing named build receipt')
  count+=missing(ROOT/c['build']['input_receipt'],lambda:runner.check(cpu),'missing pre-build input receipt')
  controls=[x for c in r['campaigns'] for x in c['controls'] if x['mutation']]
  if controls:
   count+=missing(ROOT/controls[0]['mutation']['path'],lambda:runner.check(cpu),'missing actual compiled mutant')
   mutant_receipt=ROOT/f'cores/cpu{cpu:02}/verification/backlog2'/(controls[0]['build_name']+'-build.json')
   count+=missing(mutant_receipt,lambda:runner.check(cpu),'missing mutant build receipt')
  # Alter receipt and its hash coherently so failure requires semantic build
  # validation rather than only a fingerprint mismatch.
  for kind in ('top','extra_source','no_assert','link_jobs','binary'):
   changed=copy.deepcopy(r);b=changed['campaigns'][0]['build'];saved=baseline.read_bytes()
   if kind=='top':b['generation'][b['generation'].index('--top-module')+1]='wrong_top'
   elif kind=='extra_source':b['generation'].insert(b['generation'].index('--Mdir'),'cores/unexpected.sv')
   elif kind=='no_assert':b['generation'].remove('--assert')
   elif kind=='link_jobs':b['compilation'][b['compilation'].index('-j')+1]='8'
   else:b['binary_sha256']='0'*64
   baseline.write_text(json.dumps(b,indent=2)+'\n');changed['artifact_hashes'][runner.rel(baseline)]=runner.sha(baseline)
   try:count+=rejects(lambda:runner.check(cpu,changed),'semantic '+kind)
   finally:baseline.write_bytes(saved)
  for c in r['campaigns']:
   for x in c['controls']:
    raw=(ROOT/x['log']).read_text()
    count+=rejects(lambda:runner.negative(raw+'[123] %Error: unrelated.sv:1: WRONG\n',x['exit_code'],x['expected_fatal']),'extra timestamped error')
 p=prediction.check();count+=missing(ROOT/p['variants'][1]['compiled_predictor'],prediction.check,'missing wrong predictor RTL')
 count+=missing(prediction.OUT/'wrong_predictor-build.json',prediction.check,'missing wrong-predictor build receipt')
 print(f'PASS CPU4-7 additional archive corruption controls={count}')
if __name__=='__main__':main()
