#!/usr/bin/env python3
"""Bind twelve unchanged CPU05 requirements to complete executed records."""
from __future__ import annotations
import argparse, copy, hashlib, importlib.util, json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog4';SELF='tools/cpu05-backlog4-qualify.py'
def module(n,p):
 s=importlib.util.spec_from_file_location(n,ROOT/p);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
matrix=module('cpu05_b4_qualify_matrix','tools/cpu05-backlog4.py')
regression=module('cpu05_b4_qualify_regression','tools/cpu05-backlog4-regression.py')
scope=module('cpu05_b4_qualify_scope','tools/cpu05-backlog4-scope.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return Path(p).relative_to(ROOT).as_posix()
def read(p):return json.loads(Path(p).read_text())
def write(p,v):p.write_text(json.dumps(v,indent=2,sort_keys=True)+'\n')
PATH=rel(OUT/'qualification.json')
def measurement():
 m=matrix.check();r=regression.check();scope.check();s=read(OUT/'scope-results.json');claims=read(OUT/'claims.json')
 rows={};cells={};kinds={};sources=dict(m['source_hashes']);sources.update(s['source_hashes'])
 sources[SELF]=sha(ROOT/SELF)
 sources.update({n:sha(ROOT/n) for n in ('tools/cpu05-backlog4-regression.py','cores/cpu05/verification/sources.json')})
 for b in r['builds'].values():sources.update(b['manifest']['inputs']['source_hashes'])
 old=read(ROOT/'cores/cpu05/verification/backlog/results.json');old_controls=read(ROOT/'cores/cpu05/verification/backlog3/controls/results.json')
 sources.update(old_controls['source_hashes']);sources.update(old['source_hashes'])
 bound=[OUT/'results.json',OUT/'regression/results.json',OUT/'scope-results.json',
        ROOT/'cores/cpu05/verification/backlog/results.json',ROOT/'cores/cpu05/verification/backlog3/controls/results.json']
 for claim in claims['requirements']:
  rid=claim['id'];wanted={}
  if rid=='CPU05-G002':
   for v in r['runs']:wanted['regression/'+v['contract']['name']]=1
   for v in m['runs']:wanted['new-regression/'+v['name']]=1
   wanted['new-regression/scope']=1
   kind='executed campaign completion; includes expected negative outcomes, not architectural functional coverage'
  elif rid=='CPU05-G005':
   for v in m['controls']:wanted['negative/new/'+v['name']]=1
   wanted['negative/new/scope']=1
   wanted.update({'negative/original/'+k:v for k,v in old_controls['cells'].items()})
   wanted['negative/original/l2_xor_to_or']=int(old['negative']['exit_code']==1)
   wanted['repair/original/fp_rounding']=int(old_controls['runs'][0]['exit_code']==0)
   for i,v in enumerate(old['runs']):wanted['repair/original/l2/'+str(i)]=int(v['exit_code']==0)
   kind='exact checker-rejection and repaired positive outcomes; excluded from architectural functional coverage'
  else:
   groups=set(claim['groups'])
   wanted={k:v for k,v in m['cells'].items() if k.split('/')[1] in groups}
   if rid=='CPU05-V013':wanted.update({k:1 for k in s['cells']})
   kind='post-oracle behavioral interaction cells'
  if not wanted or any(v<=0 for v in wanted.values()):raise ValueError('missing executed obligation '+rid)
  rows[rid]=sorted(wanted);cells.update(wanted);kinds[rid]=kind
 return {'schema_version':1,'cpu':5,'status':'pass','source_hashes':dict(sorted(sources.items())),
  'bound_records':{rel(p):sha(p) for p in bound},'claims':claims['requirements'],'requirements':rows,
  'cells':cells,'defined':len(cells),'unhit':[],'measurement_kinds':kinds,
  'functional_coverage_from_negatives':False,'publication_base_revision':claims['baseline_revision']}
def compare_ledger(record,document):
 rows={r['id']:r for r in document['requirements']}
 for c in record['claims']:
  row=rows[c['id']]
  for key in ('id','title','required_interactions'):
   if row[key]!=c[key]:raise ValueError('original CPU05 obligation changed: '+c['id'])
  if row['status']!='checked' or row['open'] or row.get('documentary') or row.get('inapplicability_reason'):raise ValueError('invalid closure status '+c['id'])
  keys=record['requirements'][c['id']]
  expected=[{'interaction':i,'path':PATH,'required_cells':keys,'hit_cells':keys} for i in c['required_interactions']]
  if row.get('interaction_evidence')!=expected:raise ValueError('missing/reduced/foreign requirement cells '+c['id'])
  if not any(e.get('kind')=='coverage' and e.get('path')==PATH for e in row['evidence']):raise ValueError('missing executable evidence binding')
  if any(e.get('kind')=='run' for e in row['evidence']):raise ValueError('closure still requires uncommitted local run products')
 original_open={'CPU05-V006','CPU05-V018','CPU05-G004','CPU05-G007','CPU05-G008','CPU05-G009'}
 if {r['id'] for r in rows.values() if r['status']=='open'}!=original_open:raise ValueError('unfinished CPU05 requirements were not preserved open')
def bind():
 record=measurement();write(OUT/'qualification.json',record)
 path=ROOT/'cores/cpu05/verification/requirements.json';d=read(path)
 for row in d['requirements']:
  if row['id'] not in record['requirements']:continue
  claim=next(c for c in record['claims'] if c['id']==row['id'])
  if any(row[k]!=claim[k] for k in ('id','title','required_interactions')):raise ValueError('original requirement identity changed')
  keys=record['requirements'][row['id']]
  row['status']='checked';row['open']=[];row['inapplicability_reason']=None
  # Original canonical runs are retained in the portable regression archive.
  # Their former build/ sidecars are historical context, not published inputs.
  row['evidence']=[e for e in row['evidence'] if e.get('kind')!='run' and e.get('path') not in {PATH,rel(OUT/'README.md')}]
  row['evidence'].append({'kind':'coverage','path':PATH,'detail':
   'Complete source-bound fourth-batch measurement for the original interaction. Exact observed cells, current RTL/bench/oracle source hashes, raw build/run logs and commands, binary hashes and named checker rejections are revalidated by python3 tools/cpu05-backlog4-qualify.py check. Canonical full six-tier regression and original failure/repair records are preserved. Reachable serialized-core exclusions are documented and asserted.'})
  row['evidence'].append({'kind':'source','path':rel(OUT/'README.md'),'detail':'Finite enumerators, independent architectural/byte/rounding/ordering oracles, controlled equal-work experiment and explicit supported-interface reachability.'})
  row['interaction_evidence']=[{'interaction':i,'path':PATH,'required_cells':keys,'hit_cells':keys} for i in row['required_interactions']]
 compare_ledger(record,d);write(path,d)
 print('PASS CPU05 requirement binding:12 newly checked;6 original requirements remain open',flush=True)
def check():
 record=read(OUT/'qualification.json');actual=measurement()
 if record!=actual:raise ValueError('qualification report differs from executed source-bound measurements')
 compare_ledger(record,read(ROOT/'cores/cpu05/verification/requirements.json'))
 print('PASS CPU05 qualification:12 unchanged original requirements;6 remain open',flush=True)
def self_test():
 check();r=read(OUT/'qualification.json');original=read(ROOT/'cores/cpu05/verification/requirements.json');count=0
 for kind in ('title','status','documentary','required_interactions','interaction_evidence'):
  d=copy.deepcopy(original);row=next(x for x in d['requirements'] if x['id']=='CPU05-V005');row[kind]=True if kind=='documentary' else None
  try:compare_ledger(r,d)
  except (ValueError,TypeError,KeyError):count+=1
  else:raise ValueError('weakened ledger accepted')
 d=copy.deepcopy(original);row=next(x for x in d['requirements'] if x['id']=='CPU05-V005')
 row['interaction_evidence'][0]['required_cells'].pop();row['interaction_evidence'][0]['hit_cells'].pop()
 try:compare_ledger(r,d)
 except ValueError:count+=1
 else:raise ValueError('reduced mandatory cross accepted')
 d=copy.deepcopy(original);row=next(x for x in d['requirements'] if x['id']=='CPU05-V005')
 row['evidence'].append({'kind':'run','path':'build/cpu05/results/fast-seed-1.log.run.json','detail':'unpublished local receipt'})
 try:compare_ledger(r,d)
 except ValueError:count+=1
 else:raise ValueError('local-only run reference accepted')
 print(f'PASS CPU05 qualification damaged-ledger controls={count}',flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('action',choices=['bind','check','self-test']);a=p.parse_args()
 try:{'bind':bind,'check':check,'self-test':self_test}[a.action]()
 except (OSError,ValueError,KeyError,TypeError) as e:raise SystemExit('FAIL CPU05 qualification: '+str(e)) from e
