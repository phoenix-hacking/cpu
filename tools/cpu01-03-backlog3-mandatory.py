#!/usr/bin/env python3
"""Revalidate all twelve original mandatory scenario rows for CPU1 and CPU3."""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
SELF='tools/cpu01-03-backlog3-mandatory.py'
sys.path.insert(0,str(ROOT/'tools'))


def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m


audit=module('mandatory_common_audit','tools/coverage-audit.py')
def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def fingerprint(value):return hashlib.sha256(json.dumps(value,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def out(cpu):return ROOT/f'cores/cpu{cpu:02}/verification/backlog3/mandatory'


def commands(cpu):
    commands=[[f'cores/cpu{cpu:02}/verification/{batch}/run.py','check'] for batch in ('backlog','backlog2','backlog3')]
    if cpu==1:commands.append(['tools/cpu01-backlog3-inherited.py','check'])
    return commands


def validate_rows(cpu,rows):
    expected=[f'CPU{cpu:02}-V{i:03}' for i in range(1,13)]
    scenarios=[r for r in rows if '-V' in r['id']]
    if [r['id'] for r in scenarios]!=expected:raise ValueError('original mandatory inventory changed')
    for row in scenarios:
        if row['status']!='checked' or row.get('documentary'):raise ValueError(row['id']+' is not behaviorally checked')
        audit.validate_checked(row,cpu)
    return scenarios


def snapshot(cpu):
    ledger=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json'
    rows=validate_rows(cpu,json.loads(ledger.read_text())['requirements'])
    baseline=json.loads((ROOT/'verification/backlog3/baseline.json').read_text())
    original={r['id']:r for r in baseline['stages'][str(cpu)]['requirements']}
    bound={ROOT/SELF,ROOT/'tools/coverage-audit.py',ROOT/'tools/evidence.py',out(cpu)/'README.md',
           ROOT/f'cores/cpu{cpu:02}/verification.md',ROOT/'verification/backlog3/baseline.json'}
    for row in rows:
        if any(row[k]!=original[row['id']][k] for k in ('id','title','required_interactions')):raise ValueError('original mandatory contract changed')
        bound.update(ROOT/e['path'] for e in row['evidence']);bound.update(ROOT/e['path'] for e in row['interaction_evidence'])
    bound.update(ROOT/command[0] for command in commands(cpu))
    # Only V rows are fingerprinted here. The G004 row points to this report;
    # hashing the entire ledger would create a circular reference.
    return dict(schema_version=1,cpu=cpu,status='pass',defined=12,cells={r['id']:1 for r in rows},unhit=[],
                mandatory_rows_sha256=fingerprint(rows),source_hashes={p.relative_to(ROOT).as_posix():sha(p) for p in sorted(bound)},
                requirements=[dict(id=r['id'],interactions=[dict(interaction=i['interaction'],path=i['path'],
                                 required_cells=len(i['required_cells']),hit_cells=len(i['hit_cells'])) for i in r['interaction_evidence']]) for r in rows],
                commands=[['python3',*c] for c in commands(cpu)],
                scope='All twelve original mandatory scenarios are source-bound, executable and interaction-complete under their finite supported contracts. '
                      'G004 does not imply all separate graduation, performance, formal or firmware gates are closed.',
                verification_closure='not_claimed')


def execute(cpu):
    logs=[]
    for cmd in commands(cpu):
        p=subprocess.run([sys.executable,*cmd],cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=300)
        if p.returncode:raise ValueError(f'CPU{cpu} mandatory evidence failed: {cmd}\n{p.stdout}')
        logs.append('COMMAND '+json.dumps(['python3',*cmd])+'\n'+p.stdout)
    return '\n'.join(logs)


def bind(cpu,r):
    path=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json';data=json.loads(path.read_text())
    row=next(r for r in data['requirements'] if r['id']==f'CPU{cpu:02}-G004')
    report=(out(cpu)/'results.json').relative_to(ROOT).as_posix();cells=sorted(r['cells'])
    row.update(status='checked',open=[],inapplicability_reason=None,
        evidence=[dict(kind='coverage',path=report,detail='All twelve unchanged mandatory V rows pass their exact portable raw-evidence validators and the common strict interaction audit. No open V row or documentary substitute is accepted. All other stage gates retain their independent status.'),
                  dict(kind='source',path=(out(cpu)/'README.md').relative_to(ROOT).as_posix(),detail='Original contract inventory, complete interaction binding, finite exclusions and reproduction commands.')],
        interaction_evidence=[dict(interaction=i,path=report,required_cells=cells,hit_cells=cells) for i in row['required_interactions']])
    path.write_text(json.dumps(data,indent=2)+'\n');audit.validate_checked(row,cpu)


def check(cpu,record=False):
    output=execute(cpu);r=snapshot(cpu);report=out(cpu)/'results.json';log=out(cpu)/'checks.log'
    if record:
        log.write_text(output);r['checks_log_sha256']=sha(log);report.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');bind(cpu,r)
    else:
        saved=json.loads(report.read_text());digest=saved.pop('checks_log_sha256')
        if saved!=r or digest!=sha(log):raise ValueError('stale mandatory-scenario report')
    print(f'PASS CPU{cpu} mandatory gate: all 12 original scenarios with independently checked interactions')


def self_test(cpu):
    rows=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/requirements.json').read_text())['requirements'];validate_rows(cpu,rows);count=0
    for name in [f'CPU{cpu:02}-V{i:03}' for i in range(1,13)]:
        for field,value in [('status','open'),('documentary',True),('interaction_evidence',[])]:
            damaged=copy.deepcopy(rows);next(r for r in damaged if r['id']==name)[field]=value
            try:validate_rows(cpu,damaged)
            except (ValueError,KeyError,TypeError,audit.EvidenceError):count+=1
            else:raise ValueError('accepted missing/waived mandatory scenario')
    print(f'PASS CPU{cpu} mandatory gate damaged-evidence controls={count}')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['record','check','self-test']);p.add_argument('--cpu',type=int,choices=[1,3],action='append');a=p.parse_args()
    try:
        for cpu in a.cpu or [1,3]:
            if a.action=='self-test':self_test(cpu)
            else:check(cpu,a.action=='record')
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError,audit.EvidenceError) as error:raise SystemExit('FAIL mandatory scenario gate: '+str(error)) from error
