#!/usr/bin/env python3
"""Validate ten closures from the remaining 28 CPU1-10 requirements.

Earlier closures are replayed against their exact historical sources and ledgers.
Only actually supported new transitions count; unfinished rows remain open.
"""
from __future__ import annotations
import argparse, copy, gzip, hashlib, importlib.util, json, os, subprocess, sys, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'verification/backlog5-ten'
BASE='6b68a6361edf2c9122401f149e591aa8a2ee30f5'
EXPECTED_CLOSURES = [
    'CPU01-G007', 'CPU03-G007', 'CPU03-G008', 'CPU04-G007', 'CPU04-G008',
    'CPU05-G008', 'CPU05-V006', 'CPU06-G008', 'CPU07-G007', 'CPU07-G008',
]

def required_commands():
    commands = []
    for cpu in (1, 3, 4):
        for action in ('check', 'self-test'):
            commands.append(['python3', 'tools/cpu01-04-backlog5.py', action, '--cpu', str(cpu)])
        if cpu > 1:
            commands.append(['python3', 'tools/cpu01-04-backlog5-formal.py', 'self-test', '--cpu', str(cpu)])
    for tool in ('cpu06-backlog5-formal.py', 'cpu07-backlog5-pairing.py',
                 'cpu07-backlog5-engine.py', 'cpu07-backlog5-metrics.py',
                 'cpu07-backlog5.py', 'cpu05-backlog5-fp.py', 'cpu05-backlog5-proof.py'):
        for action in ('check', 'self-test'):
            commands.append(['python3', 'tools/' + tool, action])
    return commands

def validate_plan(p):
    if p.get('baseline_commit') != BASE:
        raise ValueError('Wrong plan revision')
    if p.get('closed_ids') != EXPECTED_CLOSURES:
        raise ValueError('Plan must name exactly the ten reviewed original requirements')
    if p.get('commands') != required_commands():
        raise ValueError('Required source/evidence validators or negative controls omitted or changed')
    return p

def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path)
    obj=importlib.util.module_from_spec(spec);spec.loader.exec_module(obj);return obj
def baseline():
    b=json.loads((OUT/'baseline.json').read_text())
    if b['baseline_commit']!=BASE or b['before_open']!=28 or b['repository_before_open']!=45:
        raise ValueError('Incorrect final-28 baseline')
    if sum(s['before_open'] for s in b['stages'].values())!=28:raise ValueError('Original open inventory changed')
    return b
def projected(name,b):
    if Path(name).is_absolute() or '..' in Path(name).parts:raise ValueError('Unsafe historical path')
    if name in b['files']:
        e=b['files'][name];data=gzip.decompress((ROOT/e['archive']).read_bytes())
        if hashlib.sha256(data).hexdigest()!=e['sha256'] or blob(data)!=e['git_blob_sha1']:
            raise ValueError('Damaged baseline: '+name)
        return data
    p=ROOT/name
    return os.readlink(p).encode() if p.is_symlink() else p.read_bytes()
def history():
    b=baseline();inventory=json.loads((OUT/'historical-file-inventory.json').read_text())
    if inventory['baseline_commit']!=BASE or len(inventory['files'])!=13645:raise ValueError('Wrong historical inventory')
    with tempfile.TemporaryDirectory(prefix='cpu-backlog5-history-') as directory:
        dest=Path(directory)
        for name,entry in inventory['files'].items():
            data=projected(name,b)
            if blob(data)!=entry['git_blob_sha1']:raise ValueError('Historical source/evidence changed: '+name)
            p=dest/name;p.parent.mkdir(parents=True,exist_ok=True)
            if entry['mode']=='120000':p.symlink_to(data.decode())
            else:p.write_bytes(data);p.chmod(int(entry['mode'],8)&0o777)
        cmd=['python3','tools/early-backlog4.py','check']
        run=subprocess.run(cmd,cwd=dest,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=1800)
        if run.returncode:raise ValueError('Previous four batches failed:\n'+run.stdout[-16000:])
    return 'HISTORICAL_BASELINE '+BASE+'\nCOMMAND '+json.dumps(cmd)+'\n'+run.stdout
def original(cpu,b):
    return json.loads(projected(f'cores/cpu{cpu:02}/verification/requirements.json',b))['requirements']
def transitions(cpu,old,new):
    if [r['id'] for r in old]!=[r['id'] for r in new]:raise ValueError('Original requirement inventory changed')
    closed=[]
    for a,b in zip(old,new):
        if any(a[k]!=b[k] for k in ('id','title','required_interactions')):
            raise ValueError('Original obligation changed: '+a['id'])
        if a['status']=='open' and b['status']=='checked':
            if b.get('documentary') or b['open']:raise ValueError('Unsupported closure: '+a['id'])
            closed.append(b['id'])
        elif a!=b:raise ValueError('Unchanged obligation altered: '+a['id'])
    rows={r['id'].split('-')[1]:r for r in new}
    if f'CPU{cpu:02}-G004' in closed and any(r['status']=='open' for r in new if '-V' in r['id']):
        raise ValueError('Scenario graduation precedes mandatory scenarios')
    if f'CPU{cpu:02}-G007' in closed:
        required=[r for r in new if '-V' in r['id'] or r['id'].endswith(('-G002','-G003','-G004','-G005','-G006','-G008'))]
        if any(r['status']=='open' for r in required):raise ValueError('Stage graduation precedes its verification prerequisites')
    return closed
def plan():
    p=json.loads((OUT/'closure-plan.json').read_text())
    return validate_plan(p)
def snapshot():
    b=baseline();p=plan();audit=module('backlog5_audit','tools/coverage-audit.py')
    closed=[];stages=[];other=[]
    for cpu in range(1,29):
        ledger=f'cores/cpu{cpu:02}/'+('sync' if 24<=cpu<=26 else 'verification')+'/requirements.json'
        rows=json.loads((ROOT/ledger).read_text())['requirements']
        current=audit.audit(cpu,False);remaining=[r['id'] for r in rows if r['status']=='open']
        if remaining!=current['open_ids']:raise ValueError('Canonical ledger mismatch')
        if cpu<=10:
            before=original(cpu,b)
            if [r['id'] for r in before if r['status']=='open']!=b['stages'][str(cpu)]['open_ids']:
                raise ValueError('Original final-28 inventory mismatch')
            newly=transitions(cpu,before,rows)
            for row in rows:
                if row['id'] in newly:audit.validate_checked(row,cpu)
            closed+=newly
            stages.append({'cpu':cpu,'newly_checked':newly,'remaining_ids':remaining})
        elif remaining:other.append({'cpu':cpu,'ledger':ledger,'remaining_ids':remaining})
    if sorted(closed)!=sorted(p['closed_ids']) or len(closed)!=len(set(closed)):raise ValueError('Closure plan differs from actual transitions')
    remaining=sum(len(s['remaining_ids']) for s in stages)
    outside=sum(len(s['remaining_ids']) for s in other)
    if remaining!=28-len(closed) or outside!=17:raise ValueError('Incorrect remaining count')
    paths={Path(__file__).resolve(),ROOT/'Makefile',ROOT/'README.md',ROOT/'verification/standalone/README.md',ROOT/'.github/workflows/verify.yml'}
    paths.update(ROOT/f'cores/cpu{cpu:02}/verification/requirements.json' for cpu in range(1,29))
    paths.update(ROOT/f'cores/cpu{cpu:02}/sync/requirements.json' for cpu in range(24,27))
    paths.update(q for q in OUT.rglob('*') if q.is_file() and q.name not in ('results.json','checks.log') and '__pycache__' not in q.parts)
    paths.update((ROOT/'tools').glob('*backlog5*.py'))
    for cpu in range(1,11):
        for d in (ROOT/f'cores/cpu{cpu:02}/verification').glob('backlog5*'):
            paths.update(q for q in d.rglob('*') if q.is_file() and '__pycache__' not in q.parts)
    return {'schema_version':1,'status':'pass','baseline_commit':BASE,'before_open':28,'newly_checked':len(closed),
      'after_open':remaining,'repository_before_open':45,'repository_after_open':remaining+outside,'outside_batch_open':outside,
      'original_cpu1_10_open':195,'original_cpu1_10_closed':167+len(closed),'stages':stages,'outside_batch':other,
      'commands':p['commands'],'source_hashes':{str(q.relative_to(ROOT)):sha(q) for q in sorted(paths)}}
def controls():
    b=baseline();count=0
    p=plan()
    for key,value in [('baseline_commit','wrong'),('closed_ids',[]),
                      ('closed_ids',p['closed_ids'][:-1]),
                      ('closed_ids',p['closed_ids']+[p['closed_ids'][0]]),
                      ('commands',[]),('commands',p['commands'][:-1])]:
        damaged=copy.deepcopy(p);damaged[key]=value
        try:validate_plan(damaged)
        except (ValueError,KeyError,TypeError):count+=1
        else:raise ValueError('Incomplete/changed publication plan accepted')
    for cpu in range(1,11):
        old=original(cpu,b);rows=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/requirements.json').read_text())['requirements']
        transitions(cpu,old,rows);variants=[]
        for field,value in [('title','changed contract'),('required_interactions',[])]:
            x=copy.deepcopy(rows);x[0][field]=value;variants.append(x)
        variants.extend([rows[:-1],rows+[copy.deepcopy(rows[0])]])
        x=copy.deepcopy(rows);x[0]['status']='not_applicable';variants.append(x)
        for i,(a,r) in enumerate(zip(old,rows)):
            if a['status']=='open' and r['status']=='checked':
                for field,value in [('documentary',True),('open',['unfinished'])]:
                    x=copy.deepcopy(rows);x[i][field]=value;variants.append(x)
                break
        for x in variants:
            try:transitions(cpu,old,x)
            except (ValueError,KeyError,TypeError):count+=1
            else:raise ValueError('Damaged obligation accepted')
    return f'PASS ten-closure original-contract and publication-plan controls={count}'
def execute():
    output=[history()];print('PASS all167 earlier CPU1-10 closures and all13645 historical files',flush=True)
    for cmd in plan()['commands']:
        if not isinstance(cmd,list) or not cmd or any(not isinstance(s,str) for s in cmd):raise ValueError('Invalid check command')
        run=subprocess.run(cmd,cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=1800)
        output.append('COMMAND '+json.dumps(cmd)+'\n'+run.stdout)
        if run.returncode:raise ValueError('Final-28 evidence check failed: '+json.dumps(cmd)+'\n'+run.stdout[-16000:])
        print(run.stdout.strip(),flush=True)
    checked=controls();print(checked);output.append(checked);return '\n'.join(output)+'\n'
def main():
    parser=argparse.ArgumentParser();parser.add_argument('action',choices=['history','run','check','inventory','self-test']);a=parser.parse_args()
    if a.action=='history':print(history());return
    if a.action=='self-test':print(controls());return
    if a.action=='inventory':print(json.dumps(snapshot(),sort_keys=True,indent=2));return
    before=snapshot()
    if a.action=='check':
        recorded=json.loads((OUT/'results.json').read_text());expected={**before,'checks_log_sha256':sha(OUT/'checks.log')}
        if recorded!=expected:raise ValueError('Changed final-28 publication snapshot')
    log=execute()
    if snapshot()!=before:raise ValueError('Publication inputs changed during validation')
    if a.action=='run':
        (OUT/'checks.log').write_text(log);before['checks_log_sha256']=sha(OUT/'checks.log')
        (OUT/'results.json').write_text(json.dumps(before,sort_keys=True,indent=2)+'\n')
    print(f"PASS ten-closure batch: {before['newly_checked']} closed; {before['after_open']} CPU1-10 opens; {before['repository_after_open']} repository opens")
if __name__=='__main__':main()
