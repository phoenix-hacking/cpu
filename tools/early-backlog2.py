#!/usr/bin/env python3
"""Check both CPU1-10 backlog batches and the second batch's exact new rows."""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
OUTPUT=ROOT/'verification/backlog2'
BASELINE=OUTPUT/'baseline.json'
NEW={
    1:['CPU01-V002','CPU01-V010'],
    2:['CPU02-V001','CPU02-V003','CPU02-V004','CPU02-V010','CPU02-G005'],
    3:['CPU03-V004','CPU03-V005','CPU03-V006','CPU03-V007','CPU03-V008','CPU03-V009','CPU03-V011','CPU03-V012','CPU03-G005','CPU03-G006'],
    4:['CPU04-V001','CPU04-V003','CPU04-V006','CPU04-V007'],
    5:['CPU05-V001','CPU05-V002','CPU05-V003','CPU05-V010','CPU05-V011'],
    6:['CPU06-V001','CPU06-V002','CPU06-V006'],
    7:['CPU07-V001','CPU07-V002','CPU07-V003','CPU07-V008','CPU07-G003'],
    8:['CPU08-V001','CPU08-V002','CPU08-V004','CPU08-V007','CPU08-V008'],
    9:['CPU09-V001','CPU09-V002','CPU09-V004','CPU09-V005','CPU09-V007'],
    10:['CPU10-V001','CPU10-V002','CPU10-V003','CPU10-V004','CPU10-V010','CPU10-V011'],
}


def module(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    value=importlib.util.module_from_spec(spec);spec.loader.exec_module(value)
    return value


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def commands():
    first=module('backlog_first_commands',ROOT/'tools/early-backlog.py')
    result=first.commands()
    result += [[f'cores/cpu{cpu:02}/verification/backlog2/run.py','check'] for cpu in (1,2,3)]
    result += [['tools/cpu04-07-backlog2.py','check','--cpu',str(cpu)] for cpu in (4,5,6,7)]
    result += [['tools/cpu07-backlog2-prediction.py','check']]
    result += [['tools/cpu08-10-backlog2.py','check','--cpu',str(cpu)] for cpu in (8,9,10)]
    result += [[f'cores/cpu{cpu:02}/verification/backlog2/test_archive.py'] for cpu in (1,2,3)]
    result += [['tools/cpu04-07-backlog2.py','self-test'],
               ['tools/cpu07-backlog2-prediction.py','self-test'],
               ['tools/cpu04-07-backlog2-test-archives.py'],
               ['tools/cpu08-10-test-backlog2.py'],
               ['tools/cpu08-10-backlog2-coverage.py','check'],
               ['tools/cpu08-10-backlog2-coverage.py','negative-tests']]
    return result


def execute():
    lines=[]
    for args in commands():
        invocation=[sys.executable,*args]
        result=subprocess.run(invocation,cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=240)
        lines.append('COMMAND '+json.dumps(['python3',*args])+'\n'+result.stdout)
        if result.returncode:
            raise ValueError(f'archive check failed: {args}\n{result.stdout}')
        print(result.stdout.strip(),flush=True)
    return '\n'.join(lines)


def snapshot():
    baseline=json.loads(BASELINE.read_text())
    if baseline['baseline_commit']!='4790e0c19ef02f79e20de240bcedcbd4bb2b96d8' or baseline['open']!=178:
        raise ValueError('incorrect second-batch baseline')
    audit=module('backlog2_requirement_audit',ROOT/'tools/coverage-audit.py')
    first=module('backlog2_first_batch',ROOT/'tools/early-backlog.py')
    stages=[]
    bound={BASELINE,Path(__file__).resolve(),ROOT/'tools/coverage-audit.py',ROOT/'tools/early-backlog.py',
           ROOT/'README.md',ROOT/'verification/standalone/README.md',OUTPUT/'README.md'}
    bound.update(ROOT/args[0] for args in commands())
    for cpu in range(1,11):
        path=ROOT/f'cores/cpu{cpu:02}/verification/requirements.json'
        rows=json.loads(path.read_text())['requirements']
        previous=baseline['stages'][str(cpu)]['requirements']
        if [r['id'] for r in rows]!=[r['id'] for r in previous]:
            raise ValueError(f'CPU{cpu}: original requirement inventory changed')
        newly=[]
        for old,row in zip(previous,rows):
            if row['title']!=old['title'] or row['required_interactions']!=old['required_interactions']:
                raise ValueError(f'{row["id"]}: original contract text changed')
            if old['status']=='open' and row['status']=='checked':
                if row.get('documentary'):
                    raise ValueError('new behavioral closure was converted to documentation')
                newly.append(row['id']);audit.validate_checked(row,cpu)
            elif row['status']!=old['status']:
                raise ValueError(f'{row["id"]}: unexpected status transition')
            if row['id'] in first.CLOSED[cpu]+first.REFRESHED.get(cpu,[]):
                audit.validate_checked(row,cpu)
        if sorted(newly)!=sorted(NEW[cpu]):
            raise ValueError(f'CPU{cpu}: expected {NEW[cpu]}, found {newly}')
        result=audit.audit(cpu,False)
        before=sum(r['status']=='open' for r in previous)
        if result['open']!=before-len(newly):
            raise ValueError('open-count transition mismatch')
        stages.append(dict(cpu=cpu,before_open=before,after_open=result['open'],newly_checked=newly))
        bound.add(path)
        bound.add(ROOT/f'cores/cpu{cpu:02}/verification/backlog2/results.json')
        if cpu >= 8:
            bound.add(ROOT/f'cores/cpu{cpu:02}/verification/backlog2/coverage.json')
        bound.add(ROOT/f'cores/cpu{cpu:02}/verification/backlog2/README.md')
        bound.add(ROOT/f'cores/cpu{cpu:02}/verification.md')
        bound.add(ROOT/f'cores/cpu{cpu:02}/verification/contract.md')
    # The first ledger snapshot is historical. Revalidate its execution inputs
    # and raw archives while allowing only the explicit later ledger closures.
    first_report=ROOT/'verification/backlog/results.json'
    first_record=json.loads(first_report.read_text())
    for name,expected in first_record['inputs_sha256'].items():
        if name.endswith('/verification/requirements.json'):
            continue
        if digest(ROOT/name)!=expected:
            raise ValueError(f'first-batch execution/validator input changed: {name}')
    first_log=ROOT/'verification/backlog/checks.log'
    if digest(first_log)!=first_record['checks_log_sha256']:
        raise ValueError('first-batch validation log changed')
    bound.update((first_report,first_log))
    for path in (ROOT/'cores/cpu07/verification/backlog2').rglob('results.json'):
        bound.add(path)
    return dict(schema_version=1,date='2026-12-13',baseline_commit=baseline['baseline_commit'],status='pass',
                before_open=178,after_open=sum(s['after_open'] for s in stages),
                newly_checked=sum(len(v) for v in NEW.values()),stages=stages,
                first_batch_revalidated=True,verification_closure='not_claimed',
                commands=[['python3',*args] for args in commands()],
                source_hashes={p.relative_to(ROOT).as_posix():digest(p) for p in sorted(bound)},
                scope='50 newly checked existing requirements plus first-batch evidence revalidation. '
                      'Requirement closures are not a count of discovered production defects; remaining obligations retain their original scope.')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['record','check'])
    args=parser.parse_args()
    try:
        output=execute();record=snapshot()
        path=OUTPUT/'results.json';log=OUTPUT/'checks.log'
        if args.action=='record':
            log.write_text(output);record['checks_log_sha256']=digest(log)
            path.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
        else:
            saved=json.loads(path.read_text());log_hash=saved.pop('checks_log_sha256')
            if saved!=record or digest(log)!=log_hash:
                raise ValueError('second-batch record or retained check log is stale')
        print(f"PASS CPU1-10 second backlog batch: {record['newly_checked']} new requirements; {record['before_open']} -> {record['after_open']} open; first batch revalidated")
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as error:
        raise SystemExit(f'FAIL CPU1-10 backlog2: {error}') from error


if __name__=='__main__':main()
