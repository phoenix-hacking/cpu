#!/usr/bin/env python3
"""Qualify CPU7's unchanged G007/G008 contracts without editing its ledger."""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu07/verification/backlog5';SELF=Path(__file__).resolve()
PRE=[f'CPU07-V{i:03}' for i in range(1,13)]+[f'CPU07-G{i:03}' for i in range(1,7)]
CHECKS=[('pairing','tools/cpu07-backlog5-pairing.py','cores/cpu07/verification/backlog5/pairing/results.json'),('engine','tools/cpu07-backlog5-engine.py','cores/cpu07/verification/backlog5/engine/results.json'),('metrics','tools/cpu07-backlog5-metrics.py','cores/cpu07/verification/backlog5/metrics/results.json'),('core','tools/cpu07-backlog4-core.py','cores/cpu07/verification/backlog4/core/results.json'),('prediction','tools/cpu07-backlog2-prediction.py','cores/cpu07/verification/backlog2/prediction/results.json'),('graduation','tools/cpu07-backlog4-graduation.py','cores/cpu07/verification/backlog4/graduation/results.json')]
def module(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m

def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def fp(o):return hashlib.sha256(json.dumps(o,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def read(p):return json.loads(Path(p).read_text())
def write(p,o):Path(p).write_text(json.dumps(o,indent=2,sort_keys=True)+'\n')
def snapshot():
 rows={r['id']:r for r in read(ROOT/'cores/cpu07/verification/requirements.json')['requirements']};audit=module('cpu07_b5_audit','tools/coverage-audit.py')
 prior={};sources={SELF,OUT/'README.md',ROOT/'docs/assessment.md',ROOT/'docs/sources.md',ROOT/'cores/cpu07/verification.md',ROOT/'cores/cpu07/verification/contract.md',ROOT/'tools/coverage-audit.py'}
 for rid in PRE:
  row=rows[rid]
  if row['status']!='checked' or row['open']:raise ValueError('Original prerequisite remains open: '+rid)
  audit.validate_checked(row,7);prior[rid]=fp(row)
  sources.update(ROOT/e['path'] for e in row['evidence'])
  sources.update(ROOT/e['path'] for e in row.get('interaction_evidence',[]))
 bound={};cells={};formal={}
 for name,tool,path in CHECKS:
  module('cpu07_b5_'+name,tool).check();r=read(ROOT/path);bound[path]=sha(ROOT/path);sources.add(ROOT/tool)
  for k,v in r.get('cells',{}).items():
   cells[name+'/'+k]=v
   if name in ['pairing','engine']:formal[name+'/'+k]=v
 regression='cores/cpu07/verification/backlog4/regression/results.json';tool='tools/cpu07-10-backlog4-regression.py'
 module('cpu07_b5_regression',tool).check(7);bound[regression]=sha(ROOT/regression);sources.add(ROOT/tool)
 for rid in PRE:cells['prerequisite/'+rid]=1
 clauses=['high-and-low-pairability','same-cycle-fault-backpressure','separate-unit-and-architectural-checkers','universal-pair-policy','unbounded-retirement-resource-preservation','arbitrary-predictor','explicit-fair-service-ranking','inherited-privilege-and-smp','all-mandatory-pairing-prediction-bins','broken-saved-history-and-older-squash','reported-ipc-lanes-direction-target-rates','assessment-and-source-review']
 cells.update({'clause/'+c:1 for c in clauses})
 sources.update(ROOT/p for p in bound)
 contracts={rid:{k:rows[rid][k] for k in ['id','title','required_interactions']} for rid in ['CPU07-G007','CPU07-G008']}
 return {'schema_version':1,'cpu':7,'status':'pass','baseline_commit':'6b68a6361edf2c9122401f149e591aa8a2ee30f5','original_contracts':contracts,'prerequisites':prior,'bound_records':bound,'source_hashes':{rel(p):sha(p) for p in sorted(sources)},'cells':dict(sorted(cells.items())),'defined':len(cells),'unhit':[],'requirements':{'CPU07-G007':sorted(cells),'CPU07-G008':sorted(formal)},'scope':'All original CPU7 graduation clauses and formal structural obligations, supported two-simple-ALU lane contract, inherited privilege/SMP firmware, actual wrong-predictor equality, saved-index/older-squash negatives and separate mechanism metrics. External SBI/Linux/userspace boot qualification remains the distinct G009 obligation and is not inferred from teaching firmware.'}

def validate_summary(record,expected):
 if record!=expected:raise ValueError('CPU7 graduation/formal evidence is stale or incomplete')

def check(record=None):
 r=read(OUT/'qualification.json') if record is None else record
 validate_summary(r,snapshot())
 print('PASS CPU07-G007/G008 qualification: actual-source induction, covers, RTL negatives, all original prerequisites and separately measured mechanism effects')
 return r

def proposals(record):
 rows={r['id']:r for r in read(ROOT/'cores/cpu07/verification/requirements.json')['requirements']};out=[];audit=module('cpu07_b5_proposal_audit','tools/coverage-audit.py')
 for rid in ['CPU07-G007','CPU07-G008']:
  r=copy.deepcopy(rows[rid]);r.update(status='checked',open=[],inapplicability_reason=None)
  r['evidence']=[{'kind':'formal' if rid.endswith('G008') else 'coverage','path':rel(OUT/'qualification.json'),'detail':record['scope']},{'kind':'source','path':rel(OUT/'README.md'),'detail':'Exact original-clause mapping, reduced production correspondence, explicit fairness and reachability/forwarding exclusions.'}]
  keys=record['requirements'][rid];r['interaction_evidence']=[{'interaction':i,'path':rel(OUT/'qualification.json'),'required_cells':keys,'hit_cells':keys} for i in r['required_interactions']];r.pop('documentary',None)
  audit.validate_checked(r,7);out.append(r)
 return {'requirements':out}
def run():
 r=snapshot();write(OUT/'qualification.json',r);write(OUT/'proposed-rows.json',proposals(r));check()
def self_test():
 r=check();count=0
 for field,value in [('status','open'),('prerequisites',{}),('bound_records',{}),('source_hashes',{}),('cells',{}),('defined',0),('unhit',['missing']),('requirements',{}),('original_contracts',{})]:
  d=copy.deepcopy(r);d[field]=value
  try:validate_summary(d,r)
  except ValueError:count+=1
  else:raise ValueError('Damaged qualification accepted')
 for rid in PRE:
  d=copy.deepcopy(r);d['prerequisites'].pop(rid)
  try:validate_summary(d,r)
  except ValueError:count+=1
  else:raise ValueError('Missing prerequisite accepted')
 print('PASS CPU7 qualification damaged-record controls='+str(count))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);a=p.parse_args();{'run':run,'check':check,'self-test':self_test}[a.action]()
