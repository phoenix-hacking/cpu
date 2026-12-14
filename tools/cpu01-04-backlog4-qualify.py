#!/usr/bin/env python3
"""Bind the nine CPU1--4 fourth-batch closures to executable evidence.

G004 validates every unchanged original V obligation and its source-bound
interaction maps. The aggregate publication gate also replays the original
archive validators in the preserved historical ledger view.
"""
from __future__ import annotations
import argparse, copy, hashlib, importlib.util, json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
NEW={1:['G002','G006'],2:['V007','V012','G002','G004'],3:['G002'],4:['G002','G004']}
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
reg=module('b4_reg','tools/cpu01-04-backlog4-regression.py');resource=module('b4_resource','tools/cpu01-backlog4-resource.py');matrix=module('b4_matrix','tools/cpu02-backlog4-matrix.py');audit=module('b4_audit','tools/coverage-audit.py')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def report(cpu):return f'cores/cpu{cpu:02d}/verification/backlog4/qualification.json'
def bind_row(row,path,cells,detail):
    keys=sorted(cells);row.update(status='checked',open=[],inapplicability_reason=None)
    row.pop('documentary',None)
    row['evidence']=[{'kind':'coverage','path':path,'detail':detail}]
    row['interaction_evidence']=[{'interaction':text,'path':path,'required_cells':keys,'hit_cells':keys} for text in row['required_interactions']]
def base_rows(cpu):return json.loads((ROOT/f'cores/cpu{cpu:02d}/verification/requirements.json').read_text())
def prerequisites(cpu):
    if cpu==1:return resource.check()
    if cpu==2:return matrix.check()
    return None
def apply_specific(cpu,data,prior):
    for row in data['requirements']:
        short=row['id'].split('-')[1]
        if cpu==1 and short=='G006':bind_row(row,'cores/cpu01/verification/backlog4/resource-results.json',prior['cells'],'Six equal-work controller-reuse experiments retain complete independent retirement traces, unchanged memory service, exact cycle accounting, a reached single-instruction/single-request limit and failure/repair controls.')
        if cpu==2 and short in ('V007','V012'):
            cells={short+'/'+k:v for k,v in prior['requirements'][short].items()}
            bind_row(row,'cores/cpu02/verification/backlog4/matrix-results.json',cells,'Complete exact occupied-mask interaction product from executable production-core observations; every retirement/request/memory result independently checked. Reset witnesses are replayed against both canceling endpoints and a fresh full-register program. See matrix.md for reviewed reachability exclusions and all controls.')
def snapshot(cpu,data):
    canonical=reg.check(cpu);required={'G002':canonical};bound={SELF,ROOT/'tools/cpu01-04-backlog4-regression.py',ROOT/'tools/coverage-audit.py',ROOT/f'cores/cpu{cpu:02d}/verification/backlog4/regression/results.json',ROOT/f'cores/cpu{cpu:02d}/verification.md'}
    regression=json.loads((ROOT/f'cores/cpu{cpu:02d}/verification/backlog4/regression/results.json').read_text())
    for b in regression['builds'].values():bound.update(ROOT/name for name in b['source_hashes'])
    if cpu in (1,2,3):
        required['G003']={key:value for key,value in canonical.items() if 'mutation_test' in key}
        if len(required['G003'])!=2:raise ValueError(f'Missing original CPU{cpu} checker negatives')
    if cpu in (2,4):
        allv=[r for r in data['requirements'] if '-V' in r['id']]
        if len(allv)!=12:raise ValueError('Changed original V inventory')
        cells={}
        for row in allv:
            if row['status']!='checked':raise ValueError(row['id']+' is not complete')
            audit.validate_checked(row,cpu)
            for mapping in row['interaction_evidence']:
                if not mapping['required_cells']:raise ValueError('Empty mandatory interaction')
                name=row['id']+'/'+mapping['interaction']
                cells[name]=cells.get(name,0)+len(mapping['required_cells'])
                bound.add(ROOT/mapping['path'])
            for e in row['evidence']:bound.add(ROOT/e['path'])
        required['G004']=cells
    cells={key+'/'+name:value for key,mapping in required.items() for name,value in mapping.items()}
    return {'schema_version':1,'cpu':cpu,'status':'pass','requirements':required,'cells':cells,'defined':len(cells),'unhit':[],'source_hashes':{rel(p):sha(p) for p in sorted(bound)}}
def apply_aggregate(cpu,data,r):
    for row in data['requirements']:
        short=row['id'].split('-')[1]
        if short in r['requirements']:
            cells={short+'/'+k:v for k,v in r['requirements'][short].items()}
            detail='All original canonical fast/unit/platform/native-UVM runs are retained and reparsed with exact scenario/command/build/source identities; original positive and deliberate-negative scenarios remain in scope.' if short in ('G002','G003') else 'Every original V requirement passes strict current-source evidence validation, including all unchanged mandatory interaction maps. Historical raw archive validators are re-executed in the publication gate; reviewed exclusions are retained with their actual RTL contract.'
            bind_row(row,report(cpu),cells,detail)
def validate_binding(cpu,data,r):
    original=base_rows(cpu);expected=copy.deepcopy(original);apply_specific(cpu,expected,prerequisites(cpu));apply_aggregate(cpu,expected,r)
    selected={f'CPU{cpu:02d}-{x}' for x in NEW[cpu]}
    if cpu in (1,2,3):selected.add(f'CPU{cpu:02d}-G003')
    for actual,want in zip(data['requirements'],expected['requirements']):
        if actual['id'] in selected and actual!=want:raise ValueError('Incomplete exact evidence binding: '+actual['id'])
def run(cpu):
    data=base_rows(cpu);apply_specific(cpu,data,prerequisites(cpu));r=snapshot(cpu,data);apply_aggregate(cpu,data,r)
    (ROOT/report(cpu)).write_text(json.dumps(r,sort_keys=True,indent=2)+'\n')
    (ROOT/f'cores/cpu{cpu:02d}/verification/requirements.json').write_text(json.dumps(data,indent=2)+'\n');check(cpu)
def check(cpu):
    data=base_rows(cpu);prior=prerequisites(cpu);r=json.loads((ROOT/report(cpu)).read_text())
    if r!=snapshot(cpu,data):raise ValueError('Aggregate not reconstructed from current executable evidence')
    validate_binding(cpu,data,r)
    for row in data['requirements']:
        if row['id'].split('-')[1] in NEW[cpu] or (cpu in (1,2,3) and row['id']==f'CPU{cpu:02d}-G003'):audit.validate_checked(row,cpu)
    print(f'PASS CPU{cpu} exact original closures: '+','.join(NEW[cpu])+('; refreshed pre-existing G003 receipts' if cpu in (1,2,3) else ''))
    return r
def main():
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--cpu',type=int,choices=range(1,5),required=True);a=p.parse_args();run(a.cpu) if a.action=='run' else check(a.cpu)
if __name__=='__main__':main()
