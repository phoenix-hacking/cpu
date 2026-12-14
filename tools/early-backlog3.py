#!/usr/bin/env python3
"""Validate the third CPU1-10 backlog batch and retain earlier execution evidence."""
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
OUT=ROOT/'verification/backlog3'
BASELINE='c65d31e5dd808f1744baeabf698baafdb55064f8'
NEW={
    1:['CPU01-V001','CPU01-V003','CPU01-V009','CPU01-G004','CPU01-G005','CPU01-G008'],
    2:['CPU02-V005','CPU02-V006','CPU02-V008','CPU02-V009','CPU02-V011','CPU02-G006'],
    3:['CPU03-V010','CPU03-G004'],
    4:['CPU04-V002','CPU04-V008','CPU04-V009','CPU04-V010','CPU04-V011','CPU04-V012','CPU04-G005','CPU04-G006'],
    5:['CPU05-V008','CPU05-V009','CPU05-G003'],
    6:['CPU06-V003','CPU06-V004','CPU06-V005','CPU06-V010','CPU06-V011','CPU06-G005','CPU06-G006'],
    7:['CPU07-V009','CPU07-V010'],
    8:['CPU08-V005','CPU08-V006','CPU08-V009','CPU08-V010','CPU08-V012'],
    9:['CPU09-V006','CPU09-V008','CPU09-V009','CPU09-V010','CPU09-V012'],
    10:['CPU10-V005','CPU10-V006','CPU10-V007','CPU10-V008','CPU10-V009','CPU10-V012'],
}
DOCUMENT_HISTORY={
    'README.md':'verification/backlog3/previous-root-README.txt',
    'verification/standalone/README.md':'verification/backlog3/previous-standalone-README.txt',
}


def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m


def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()


def commands():
    previous=module('backlog3_previous_commands','tools/early-backlog2.py')
    result=previous.commands()
    result += [[f'cores/cpu{cpu:02}/verification/backlog3/run.py','check'] for cpu in (1,2,3)]
    result += [[f'cores/cpu{cpu:02}/verification/backlog3/test_archive.py'] for cpu in (1,2,3)]
    result += [['cores/cpu02/verification/backlog3/timing/run.py','check'],
               ['cores/cpu02/verification/backlog3/timing/run.py','self-test']]
    result += [['tools/cpu01-backlog3-inherited.py','check'],['tools/cpu01-backlog3-inherited.py','self-test'],
               ['tools/cpu01-03-backlog3-mandatory.py','check'],['tools/cpu01-03-backlog3-mandatory.py','self-test']]
    result += [['tools/cpu04-06-backlog3.py','check','--cpu',str(cpu)] for cpu in (4,6)]
    result += [['tools/cpu04-06-backlog3.py','self-test']]
    result += [['tools/cpu06-backlog3-retry.py','check'],['tools/cpu06-backlog3-retry.py','self-test']]
    result += [['tools/cpu06-backlog3-responses.py','check'],['tools/cpu06-backlog3-responses.py','self-test']]
    for name in ('tools/cpu05-backlog3.py','tools/cpu05-backlog3-privilege.py','tools/cpu05-backlog3-controls.py'):
        result += [[name,'check'],[name,'self-test']]
    result += [['tools/cpu08-10-backlog3.py','check'],['tools/cpu08-10-test-backlog3.py'],
               ['tools/cpu08-10-backlog3-core.py','check'],['tools/cpu08-10-test-backlog3-core.py']]
    result += [['tools/cpu07-backlog3-predictor.py','check','--cpu','7'],['tools/cpu07-test-backlog3-predictor.py'],
               ['tools/cpu07-10-backlog3-review.py','check'],['tools/cpu07-10-test-backlog3-review.py'],
               ['tools/cpu07-10-backlog3-bind.py','check'],['tools/cpu07-10-backlog3-bind.py','negative-tests']]
    return result


def transitions(cpu,previous,rows):
    if [r['id'] for r in rows]!=[r['id'] for r in previous]:raise ValueError(f'CPU{cpu}: original inventory changed')
    newly=[]
    for old,row in zip(previous,rows):
        if any(row[k]!=old[k] for k in ('id','title','required_interactions')):
            raise ValueError(f'{row["id"]}: original contract changed')
        if old['status']=='open' and row['status']=='checked':
            if row.get('documentary'):raise ValueError('behavioral closure was reclassified as documentation')
            newly.append(row['id'])
        elif old['status']!=row['status']:raise ValueError('unapproved status transition')
    if sorted(newly)!=sorted(NEW[cpu]):raise ValueError(f'CPU{cpu}: expected {NEW[cpu]}, observed {newly}')
    return newly


def historical_records():
    records=[]
    for batch,field in (('backlog','inputs_sha256'),('backlog2','source_hashes')):
        report=ROOT/f'verification/{batch}/results.json';saved=json.loads(report.read_text())
        for name,digest in saved[field].items():
            if name.endswith('/verification/requirements.json'):continue
            path=ROOT/DOCUMENT_HISTORY.get(name,name)
            if sha(path)!=digest:raise ValueError(f'changed historical execution/validator input: {batch}/{name}')
        log=ROOT/f'verification/{batch}/checks.log'
        if sha(log)!=saved['checks_log_sha256']:raise ValueError('changed historical aggregate check log')
        records.append(dict(batch=batch,report_sha256=sha(report),check_log_sha256=sha(log),
                            original_newly_checked=saved['newly_checked']))
    return records


def snapshot():
    baseline=json.loads((OUT/'baseline.json').read_text())
    if baseline['baseline_commit']!=BASELINE or baseline['open']!=128 or sum(map(len,NEW.values()))!=50:
        raise ValueError('wrong original baseline or closure count')
    obligations=json.loads((OUT/'original-open-obligations.json').read_text())
    expected_ids=[name for names in NEW.values() for name in names]
    if (obligations['baseline_commit']!=BASELINE or
        [row['id'] for row in obligations['requirements']]!=expected_ids):
        raise ValueError('wrong original open-work inventory')
    for row in obligations['requirements']:
        cpu=int(row['id'][3:5])
        old=next(item for item in baseline['stages'][str(cpu)]['requirements'] if item['id']==row['id'])
        if (old['status']!='open' or any(row[key]!=old[key] for key in ('title','required_interactions'))
            or not row['original_open_work']):
            raise ValueError('missing or changed original open-work contract')
    first=module('backlog3_first','tools/early-backlog.py');second=module('backlog3_second','tools/early-backlog2.py')
    audit=module('backlog3_audit','tools/coverage-audit.py');stages=[]
    bound={OUT/'baseline.json',OUT/'original-open-obligations.json',OUT/'legacy-strict-audit.log',OUT/'README.md',Path(__file__).resolve(),ROOT/'Makefile',ROOT/'README.md',
           ROOT/'verification/standalone/README.md',ROOT/'tools/coverage-audit.py'}
    bound.update(ROOT/p for p in DOCUMENT_HISTORY.values());bound.update(ROOT/c[0] for c in commands())
    for cpu in range(1,11):
        ledger=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json'
        rows=json.loads(ledger.read_text())['requirements'];prior=baseline['stages'][str(cpu)]['requirements']
        new=transitions(cpu,prior,rows);by_id={row['id']:row for row in rows}
        for name in new+first.CLOSED[cpu]+first.REFRESHED.get(cpu,[])+second.NEW[cpu]:
            if by_id[name]['status']!='checked':raise ValueError('a prior closure reopened')
            audit.validate_checked(by_id[name],cpu)
        inventory=audit.audit(cpu,False);before=sum(row['status']=='open' for row in prior)
        if inventory['open']!=before-len(new):raise ValueError('wrong open-count transition')
        stages.append(dict(cpu=cpu,before_open=before,newly_checked=new,after_open=inventory['open']))
        bound.add(ledger)
        # Bind the current reports/readmes. Each invoked archive checker also
        # rechecks its raw logs, exact build/run identities, controls and sources.
        directory=ROOT/f'cores/cpu{cpu:02}/verification/backlog3'
        for pattern in ('*results.json','*coverage.json','README.md'):
            bound.update(directory.rglob(pattern))
    history=historical_records()
    for batch in ('backlog','backlog2'):
        bound.update((ROOT/f'verification/{batch}/results.json',ROOT/f'verification/{batch}/checks.log'))
    if sum(stage['after_open'] for stage in stages)!=78:raise ValueError('wrong final backlog inventory')
    return dict(schema_version=1,date='2026-12-13',baseline_commit=BASELINE,status='pass',
                before_open=128,after_open=78,newly_checked=50,original_open=195,total_original_closed=117,
                stages=stages,previous_batches=history,verification_closure='not_claimed',
                commands=[['python3',*command] for command in commands()],
                source_hashes={p.relative_to(ROOT).as_posix():sha(p) for p in sorted(bound)},
                scope='50 original verification requirements; no new IDs or weakened interaction contracts. '
                      'Historical archive checks are revalidation, not fresh simulation. '
                      'The 78 remaining requirements retain their original obligations.')


def execute():
    logs=[]
    for command in commands():
        result=subprocess.run([sys.executable,*command],cwd=ROOT,text=True,stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT,timeout=300)
        logs.append('COMMAND '+json.dumps(['python3',*command])+'\n'+result.stdout)
        if result.returncode:raise ValueError(f'archive check failed: {command}\n{result.stdout}')
        print(result.stdout.strip(),flush=True)
    return '\n'.join(logs)


def self_test():
    baseline=json.loads((OUT/'baseline.json').read_text());count=0
    for cpu in range(1,11):
        rows=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/requirements.json').read_text())['requirements']
        old=baseline['stages'][str(cpu)]['requirements'];transitions(cpu,old,rows)
        variants=[]
        r=copy.deepcopy(rows);r.pop();variants.append(r)
        r=copy.deepcopy(rows);r[0]['title']+=' weakened';variants.append(r)
        r=copy.deepcopy(rows);r[0]['required_interactions']=[];variants.append(r)
        r=copy.deepcopy(rows);next(x for x in r if x['id'] in NEW[cpu])['documentary']=True;variants.append(r)
        r=copy.deepcopy(rows);next(x for x in r if x['id'] in NEW[cpu])['status']='open';variants.append(r)
        for damaged in variants:
            try:transitions(cpu,old,damaged)
            except (ValueError,KeyError,TypeError):count+=1
            else:raise ValueError('damaged requirement transition accepted')
    print(f'PASS third-batch original-contract controls={count}')


def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['record','check','self-test']);args=p.parse_args()
    try:
        if args.action=='self-test':self_test();return
        output=execute();record=snapshot();self_test();path=OUT/'results.json';log=OUT/'checks.log'
        if args.action=='record':
            log.write_text(output);record['checks_log_sha256']=sha(log);path.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
        else:
            saved=json.loads(path.read_text());expected=saved.pop('checks_log_sha256')
            if saved!=record or sha(log)!=expected:raise ValueError('stale combined record/check log')
        print('PASS third CPU1-10 backlog batch: 50 new original requirements; 128 -> 78 open; 67 prior closures revalidated')
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as error:
        raise SystemExit('FAIL CPU1-10 backlog3: '+str(error)) from error


if __name__=='__main__':main()
