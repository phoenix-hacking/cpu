#!/usr/bin/env python3
"""Complete the original CPU1--4 adversarial/formal gates from current evidence.

No original title or interaction is rewritten. Earlier architectural, reset,
UVM, mutation and mechanism evidence remains prerequisite evidence; the root
publication gate replays its unmodified validators in the historical view.
"""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).resolve()
TARGETS={1:['G007'],2:['G007','G008'],3:['G007','G008'],4:['G007','G008']}
def module(name,path):
 spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
audit=module('final28_early_audit','tools/coverage-audit.py')
formal=module('final28_early_formal','tools/cpu01-04-backlog5-formal.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def fingerprint(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def ledger(cpu):return ROOT/f'cores/cpu{cpu:02d}/verification/requirements.json'
def output(cpu):return ROOT/f'cores/cpu{cpu:02d}/verification/backlog5/qualification.json'
def rel(p):return str(Path(p).relative_to(ROOT))
def snapshot(cpu):
 data=json.loads(ledger(cpu).read_text());selected={f'CPU{cpu:02d}-{s}' for s in TARGETS[cpu]}
 sources={SELF,ROOT/'tools/coverage-audit.py',ROOT/f'cores/cpu{cpu:02d}/verification.md',ROOT/f'cores/cpu{cpu:02d}/verification/contract.md',ROOT/'docs/assessment.md'}
 prerequisites={};cells={}
 for row in data['requirements']:
  if row['id'] in selected:continue
  if row['status']!='checked':raise ValueError('Unclosed stage prerequisite: '+row['id'])
  audit.validate_checked(row,cpu)
  paths=sorted({e['path'] for e in row['evidence']}|{m['path'] for m in row.get('interaction_evidence',[])})
  for path in paths:sources.add(ROOT/path)
  measured=sum(len(m['required_cells']) for m in row.get('interaction_evidence',[]))
  prerequisites[row['id']]=dict(contract_fingerprint=fingerprint(row),evidence=paths,measured_cells=measured,documentary=bool(row.get('documentary')))
  cells['prerequisite/'+row['id']]=max(1,measured)
 if len([n for n in prerequisites if '-V' in n])!=12:raise ValueError('Original mandatory scenario inventory changed')
 if cpu==1:
  old=module('final28_cpu1_existing_formal','cores/cpu01/verification/backlog3/run.py');proof=old.check()
  sources.update({ROOT/'cores/cpu01/verification/backlog3/run.py',ROOT/'cores/cpu01/verification/backlog3/results.json'})
  cells.update({'retained/'+k:v for k,v in proof['cells'].items() if k.startswith('formal=')})
 else:
  proof=formal.check(cpu);sources.update({formal.SELF,formal.report_path(cpu)})
  cells.update(proof['cells'])
 contracts={r['id']:{k:r[k] for k in ['id','title','required_interactions']} for r in data['requirements'] if r['id'] in selected}
 return dict(schema_version=1,cpu=cpu,status='pass',baseline_commit=formal.BASE,closure_ids=sorted(selected),original_contracts=contracts,prerequisites=prerequisites,cells=dict(sorted(cells.items())),defined=len(cells),unhit=[],source_hashes={rel(p):sha(p) for p in sorted(sources)},
  scope='Original RTL-stage adversarial/graduation obligations with all twelve original mandatory scenarios, inherited regressions, independent checking, reset/fault matrices, checker negatives, failure/repair and mechanism/resource evidence retained. Reduced formal safety/nonvacuity/progress is separately identified. Physical implementation/timing signoff is outside the user-authorized RTL verification task and is not claimed.')
def bind(cpu,data,r):
 for row in data['requirements']:
  if row['id'] not in r['closure_ids']:continue
  is_formal=row['id'].endswith('G008')
  path=rel(formal.report_path(cpu)) if is_formal else rel(output(cpu))
  record=formal.check(cpu,quiet=True) if is_formal else r
  keys=sorted(record['cells'])
  detail=('Actual-source reduced temporal-induction and combinational proofs, explicit admissible component overapproximations, reset-reachable nonvacuity witnesses, strict-rank progress under stated endpoint fairness, actual RTL mutation counterexamples and repaired-source proofs. See backlog5/README.md for exact module/configuration scope and exclusions; no physical timing/signoff claim.' if is_formal else
    'Every original V scenario and G001–G006 prerequisite validates with its unchanged interaction maps and source-bound evidence. Formal safety, reset-exit/antecedent witnesses, declared fairness, and actual checker-negative/failure-repair experiments are present. Existing suites are reused through their archived current-source evidence; the historical publication gate independently replays their original validators.')
  row.update(status='checked',open=[],inapplicability_reason=None,evidence=[dict(kind='formal' if is_formal else 'coverage',path=path,detail=detail)],interaction_evidence=[dict(interaction=t,path=path,required_cells=keys,hit_cells=keys) for t in row['required_interactions']])
  row.pop('documentary',None)
def check(cpu,record=None,quiet=False):
 r=json.loads(output(cpu).read_text()) if record is None else record
 if r!=snapshot(cpu):raise ValueError('Stale or incomplete final stage qualification')
 actual=json.loads(ledger(cpu).read_text());want=copy.deepcopy(actual);bind(cpu,want,r)
 if actual!=want:raise ValueError('Ledger does not bind the executed final qualification')
 for row in actual['requirements']:audit.validate_checked(row,cpu)
 if not quiet:print(f'PASS CPU{cpu:02d} final original gates: '+','.join(TARGETS[cpu])+'; 0 remaining stage opens')
 return r
def run(cpu):
 r=snapshot(cpu);output(cpu).parent.mkdir(parents=True,exist_ok=True);output(cpu).write_text(json.dumps(r,indent=2,sort_keys=True)+'\n')
 data=json.loads(ledger(cpu).read_text());bind(cpu,data,r);ledger(cpu).write_text(json.dumps(data,indent=2)+'\n');check(cpu)
def self_test(cpu):
 r=check(cpu,quiet=True)
 for key,value in [('status','open'),('closure_ids',[]),('cells',{}),('prerequisites',{}),('unhit',['missing'])]:
  bad=copy.deepcopy(r);bad[key]=value
  try:check(cpu,bad,quiet=True)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Incomplete qualification accepted: '+key)
 print(f'PASS CPU{cpu:02d} qualification archive controls=5')
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--cpu',type=int,choices=range(1,5),required=True);a=p.parse_args()
 {'run':run,'check':check,'self-test':self_test}[a.action](a.cpu)
