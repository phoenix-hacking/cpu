#!/usr/bin/env python3
"""Compose validated backend and production-core evidence into exact ledger cells."""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]
SELF='tools/cpu07-10-backlog3-bind.py'
sys.path.insert(0,str(ROOT/'tools'))


def load(name):
    spec=importlib.util.spec_from_file_location('b3_bind_'+name.replace('-','_'),ROOT/'tools'/f'{name}.py')
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module


backend=load('cpu08-10-backlog3')
core=load('cpu08-10-backlog3-core')
predictor=load('cpu07-backlog3-predictor')
review=load('cpu07-10-backlog3-review')
audit=load('coverage-audit')


def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()


def derive(cpu):
    directory=f'cores/cpu{cpu:02}/verification/backlog3'
    campaigns=[(predictor if cpu==7 else backend,directory+'/results.json')]
    if cpu!=7:campaigns.append((core,directory+'/core/results.json'))
    cells={};sources={path:digest(ROOT/path) for path in (SELF,review.SELF,review.TESTS,review.DOC)};reports=[];requirements=set()
    for validator,name in campaigns:
        report=json.loads((ROOT/name).read_text());review.validate(cpu,validator,report)
        reports.append(name);requirements.update(report['requirements'])
        if set(cells)&set(report['cells']):raise ValueError('two campaigns claim the same measured cell')
        cells.update(report['cells'])
        for path,value in {**report['source_hashes'],**report['artifact_hashes'],name:digest(ROOT/name)}.items():
            if path in sources and sources[path]!=value:raise ValueError('conflicting evidence input identity')
            sources[path]=value
    if any(value!=1 for value in cells.values()):raise ValueError('nonunique or unhit observed cell')
    return dict(schema_version=1,cpu=cpu,status='pass',kind='validated_campaign_composition',
                canonical_reports=reports,requirements=sorted(requirements),
                derivation='Disjoint namespaced cells from fully revalidated raw backend/predictor and actual-core campaigns; independent publication review also rejects hidden diagnostics and out-of-order success markers. Original simulation records remain unchanged; no new simulation or invented coverage.',
                scope='Only the listed original V requirements; complete inherited regression, whole-stage graduation, ISA/OS/formal and physical signoff remain separate.',
                source_hashes=dict(sorted(sources.items())),cells=dict(sorted(cells.items())),
                defined=len(cells),hit=len(cells),unhit=[])


def selected(cpu):
    path=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json'
    data=json.loads(path.read_text());expected=set((predictor if cpu==7 else backend).expected_cells(cpu))
    rows=[row for row in data['requirements'] if row['id'] in expected]
    if {row['id'] for row in rows}!=expected or len(rows)!=len(expected):raise ValueError('missing or duplicate original row')
    return path,data,rows


def keys(index,identity):return sorted(key for key in index['cells'] if key.startswith(identity+'/'))


def validate_bindings(cpu,index,rows=None):
    if rows is None:_,_,rows=selected(cpu)
    name=f'cores/cpu{cpu:02}/verification/backlog3/coverage.json'
    for row in rows:
        wanted=keys(index,row['id'])
        if not wanted or row['status']!='checked' or row['open'] or row.get('documentary'):
            raise ValueError('behavioral row lacks completed explicit evidence')
        if [(item['kind'],item['path']) for item in row['evidence']]!=[('coverage',name)]:
            raise ValueError('row not bound exactly to the composed evidence')
        if len(row.get('interaction_evidence',[]))!=len(row['required_interactions']):
            raise ValueError('missing or extra interaction binding')
        for text,item in zip(row['required_interactions'],row['interaction_evidence']):
            if item!={'interaction':text,'path':name,'required_cells':wanted,'hit_cells':wanted}:
                raise ValueError('wrong, foreign, repeated or missing measured interaction cell')
        audit.validate_checked(row,cpu)
    return len(rows)


def bind(cpu):
    index=derive(cpu);name=f'cores/cpu{cpu:02}/verification/backlog3/coverage.json'
    path,data,rows=selected(cpu)
    audit.audit(cpu,False)  # preserves the original requirement-table contract
    for row in rows:
        if row['status'] not in ('open','checked'):raise ValueError('unexpected original row status')
        if row['status']=='checked' and not any(item['path']==name for item in row['evidence']):
            raise ValueError('refusing to replace another campaign closure')
        wanted=keys(index,row['id'])
        row['status']='checked';row['open']=[]
        row['evidence']=[dict(kind='coverage',path=name,detail='Exact independently checked interaction product with retained raw build/run provenance, targeted checker controls and adversarial archive validation; fault/reset rows additionally bind actual production core/L2 witnesses.')]
        row['interaction_evidence']=[dict(interaction=text,path=name,required_cells=wanted,hit_cells=wanted) for text in row['required_interactions']]
    (ROOT/name).write_text(json.dumps(index,indent=2,sort_keys=True)+'\n')
    path.write_text(json.dumps(data,indent=2)+'\n')
    print(f'PASS CPU{cpu} strict backlog3 bindings={validate_bindings(cpu,index,rows)} cells={index["defined"]}')


def check(cpu):
    expected=derive(cpu);path=ROOT/f'cores/cpu{cpu:02}/verification/backlog3/coverage.json'
    if json.loads(path.read_text())!=expected:raise ValueError('composed coverage differs from validated canonical inputs')
    audit.audit(cpu,False)
    print(f'PASS CPU{cpu} strict backlog3 bindings={validate_bindings(cpu,expected)} cells={expected["defined"]}')


def controls(cpu):
    expected=derive(cpu);_,_,rows=selected(cpu);count=0
    for field in ('required_cells','hit_cells'):
        modified=copy.deepcopy(rows);modified[0]['interaction_evidence'][0][field].pop()
        try:validate_bindings(cpu,expected,modified)
        except (ValueError,audit.EvidenceError):count+=1
        else:raise ValueError('missing-cell ledger corruption accepted')
    modified=copy.deepcopy(rows);modified[0]['interaction_evidence'][0]['required_cells'].append('foreign/cell')
    try:validate_bindings(cpu,expected,modified)
    except (ValueError,audit.EvidenceError):count+=1
    else:raise ValueError('foreign-cell ledger corruption accepted')
    modified=copy.deepcopy(rows);modified[0]['documentary']=True
    try:validate_bindings(cpu,expected,modified)
    except (ValueError,audit.EvidenceError):count+=1
    else:raise ValueError('documentary escape accepted')
    modified=copy.deepcopy(rows);modified[0]['evidence'][0]['path']='wrong.json'
    try:validate_bindings(cpu,expected,modified)
    except (ValueError,audit.EvidenceError):count+=1
    else:raise ValueError('unrelated evidence accepted')
    print(f'PASS CPU{cpu} backlog3 strict binding corruption controls={count}')


def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=('bind','check','negative-tests'))
    parser.add_argument('--cpu',type=int,choices=(7,8,9,10),action='append');args=parser.parse_args()
    for cpu in args.cpu or (7,8,9,10):
        if args.action=='bind':bind(cpu)
        elif args.action=='check':check(cpu)
        else:controls(cpu)


if __name__=='__main__':main()
