#!/usr/bin/env python3
"""Qualify CPU5's unchanged mandatory-scenario and stage-graduation gates."""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog5'
sys.path.insert(0,str(ROOT/'tools'))
def module(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def digest(x):return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def read(p):return json.loads(Path(p).read_text())
def rel(p):return str(Path(p).relative_to(ROOT))
def write(p,x):Path(p).write_text(json.dumps(x,indent=2,sort_keys=True)+'\n')
PRE=[f'CPU05-V{k:03}'for k in range(1,20)]+[f'CPU05-G{k:03}'for k in [1,2,3,5,6,8,9]]
CHECKS=[('core','tools/cpu05-backlog3.py','cores/cpu05/verification/backlog3/results.json'),
 ('privilege','tools/cpu05-backlog3-privilege.py','cores/cpu05/verification/backlog3/privilege/results.json'),
 ('matrix','tools/cpu05-backlog4.py','cores/cpu05/verification/backlog4/results.json'),
 ('scope','tools/cpu05-backlog4-scope.py','cores/cpu05/verification/backlog4/scope-results.json'),
 ('regression','tools/cpu05-backlog4-regression.py','cores/cpu05/verification/backlog4/regression/results.json'),
 ('floating_point','tools/cpu05-backlog5-fp.py','cores/cpu05/verification/backlog5/fp-results.json'),
 ('formal','tools/cpu05-backlog5-proof.py','cores/cpu05/verification/backlog5/formal-results.json'),
 ('handoff','tools/cpu05-backlog5-handoff.py','cores/cpu05/verification/backlog5-handoff/results.json')]
CLAUSES={
 'milestone/integer':['CPU05-V001','CPU05-V002'],
 'milestone/atomics_order':['CPU05-V003','CPU05-V004','CPU05-V005','CPU05-G008'],
 'milestone/floating_point':['CPU05-V006','CPU05-V007','CPU05-V008'],
 'milestone/privilege_translation':[f'CPU05-V{k:03}'for k in range(9,16)]+['CPU05-V017','CPU05-G008'],
 'milestone/platform':['CPU05-V016','CPU05-V018','CPU05-V019','CPU05-G009'],
 'adversarial/translation_fault_hit_and_walk':['CPU05-V010','CPU05-V011','CPU05-V012','CPU05-V014'],
 'adversarial/architectural_pte_writes_and_synchronization':['CPU05-V013','CPU05-V015'],
 'adversarial/precise_alignment_traps':['CPU05-V002','CPU05-V012'],
 'adversarial/numerical_boundaries':['CPU05-V006','CPU05-V007'],
 'adversarial/reduced_formal_and_fairness':['CPU05-G008'],
 'adversarial/sign_permission_rounding_checker_controls':['CPU05-G005','CPU05-G008'],
 'assessment/inherited_and_stage_regression':['CPU05-G002'],
 'assessment/trace_and_design_review':['CPU05-G003'],
 'assessment/reproducible_failure_and_repair':['CPU05-G005'],
 'assessment/controlled_mechanism_measurement':['CPU05-G006'],
}
def prerequisites(rows=None):
 if rows is None:rows=read(ROOT/'cores/cpu05/verification/requirements.json')['requirements']
 rows={r['id']:r for r in rows};audit=module('cpu05_graduation_audit','tools/coverage-audit.py');out={}
 for rid in PRE:
  r=rows[rid]
  if r['status']!='checked' or r['open']:raise ValueError('CPU5 prerequisite remains open: '+rid)
  if any(e['kind']not in audit.KINDS for e in r['evidence']):raise ValueError('unsupported ledger evidence kind')
  audit.validate_checked(r,5);out[rid]=digest(r)
 return out

def measurement():
 rows=prerequisites();bound={};sources={}
 for name,tool,path in CHECKS:
  m=module('cpu05_grad_'+name,tool);m.check()
  record=read(ROOT/path);bound[path]=sha(ROOT/path)
  for p,h in record.get('source_hashes',{}).items():
   if p in sources and sources[p]!=h:raise ValueError('incompatible prerequisite source revisions')
   sources[p]=h
  sources[tool]=sha(ROOT/tool)
 for p in ['tools/cpu05-backlog5-graduation.py','tools/coverage-audit.py','cores/cpu05/verification/backlog5/GRADUATION.md','cores/cpu05/verification.md','cores/cpu05/README.md','cores/cpu05/verification/contract.md','cores/cpu05/verification/backlog4/README.md','cores/cpu05/verification/backlog5/FP_README.md','cores/cpu05/verification/backlog5/FORMAL_README.md','docs/assessment.md']:
  sources[p]=sha(ROOT/p)
 cells={**{'scenario/'+r:1 for r in PRE if '-V'in r},**{n:1 for n in CLAUSES},**{'prerequisite/'+r:1 for r in PRE if '-G'in r},'review/exclusions':1}
 groups={'CPU05-G004':sorted(k for k in cells if k.startswith('scenario/')or k=='review/exclusions'),'CPU05-G007':sorted(cells)}
 return dict(schema_version=1,cpu=5,status='pass',source_hashes=dict(sorted(sources.items())),bound_records=bound,prerequisite_rows=rows,
  clauses=CLAUSES,reviewer='CPU5 verification agent (ChatGPT), 2026-12-14',review_path=rel(OUT/'GRADUATION.md'),
  cells=cells,defined=len(cells),unhit=[],requirements=groups,measurement_kind='Successful executable prerequisite/obligation qualification; expected negatives are not functional bins')

def validate_summary(record,expected):
 if record!=expected:raise ValueError('CPU5 graduation differs from checked prerequisites/review')

def check(record=None):
 r=read(OUT/'graduation-results.json')if record is None else record
 validate_summary(r,measurement())
 print('PASS CPU5 G004/G007 qualification:19 mandatory scenarios,5 milestones,all original adversarial and assessment clauses')
 return r

def propose():
 r=check();rows={x['id']:x for x in read(ROOT/'cores/cpu05/verification/requirements.json')['requirements']};out=[]
 for rid in ['CPU05-G004','CPU05-G007']:
  row=copy.deepcopy(rows[rid]);row['status']='checked';row['open']=[];row['inapplicability_reason']=None
  row['evidence']=[e for e in row['evidence']if e['kind']!='run'and e['path']not in[rel(OUT/'graduation-results.json'),rel(OUT/'GRADUATION.md')]]
  row['evidence']+=[dict(kind='coverage',path=rel(OUT/'graduation-results.json'),detail='Executable aggregation of every unchanged mandatory scenario and original stage/assessment clause; source/record/prerequisite-row digests and exact required qualification cells are revalidated. All five milestones, kernel/userspace handoff, original checker controls and formal fair progress pass.'),dict(kind='source',path=rel(OUT/'GRADUATION.md'),detail='Named coverage-exclusion review with contract reasons, original five-milestone mapping, legal PTE synchronization and independent semantic/formal/platform evidence boundaries.')]
  keys=r['requirements'][rid];row['interaction_evidence']=[dict(interaction=i,path=rel(OUT/'graduation-results.json'),required_cells=keys,hit_cells=keys)for i in row['required_interactions']]
  module('cpu05_grad_proposal_audit','tools/coverage-audit.py').validate_checked(row,5);out.append(row)
 write(OUT/'graduation-proposed-rows.json',{'requirements':out});print('PROPOSE CPU05-G004 CPU05-G007 checked')

def self_test():
 r=check();n=0
 # Fast exact projection checks reject weakened prerequisite rows before any
 # expensive archived campaign is replayed.
 rows=read(ROOT/'cores/cpu05/verification/requirements.json')['requirements']
 for rid in PRE:
  d=copy.deepcopy(rows);row=next(x for x in d if x['id']==rid);row['status']='open';row['open']=['deliberate missing prerequisite']
  try:prerequisites(d)
  except(ValueError,KeyError,TypeError):n+=1
  else:raise ValueError('graduation accepted missing prerequisite '+rid)
 for key in ['cells','clauses','reviewer','bound_records','prerequisite_rows','requirements','source_hashes','defined','unhit']:
  d=copy.deepcopy(r);d[key]=None
  try:validate_summary(d,r)
  except ValueError:n+=1
  else:raise ValueError('damaged qualification accepted')
 print('PASS CPU5 graduation missing-prerequisite/metadata controls='+str(n))

def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['assemble','check','self-test','propose']);a=p.parse_args()
 if a.action=='assemble':write(OUT/'graduation-results.json',measurement());print('PASS CPU5 graduation assembled')
 elif a.action=='check':check()
 elif a.action=='self-test':self_test()
 else:propose()
if __name__=='__main__':main()
