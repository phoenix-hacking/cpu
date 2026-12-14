#!/usr/bin/env python3
"""Validate the nine requested CPU2/5/6/7 requirement closures.

Earlier closures are replayed against their exact historical sources and ledgers.
Only actually supported new transitions count; unfinished rows remain open.
"""
from __future__ import annotations
import argparse, copy, gzip, hashlib, importlib.util, json, os, subprocess, sys, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'verification/backlog6-nine'
BASE='a0ab21965a275f0f7c52c412d30eff3dbf0d109b'
EXPECTED_CLOSURES = [
    'CPU02-G007', 'CPU02-G008', 'CPU05-V018', 'CPU05-G004', 'CPU05-G007',
    'CPU05-G009', 'CPU06-G007', 'CPU06-G009', 'CPU07-G009',
]

def required_commands():
    commands = []
    for tool in ('cpu02-backlog6-physical.py', 'cpu02-backlog6-qualification.py',
                 'cpu05-backlog5-handoff.py', 'cpu05-backlog5-graduation.py',
                 'cpu06-backlog6.py'):
        for action in ('check', 'self-test'):
            commands.append(['python3', 'tools/' + tool, action])
    for action in ('check', 'self-test'):
        commands.append(['python3', 'tools/cpu01-04-backlog5-formal.py', action, '--cpu', '2'])
        commands.append(['python3', 'tools/cpu05-10-backlog5-boot-archive.py', action, '--cpu', '5'])
        for cpu in (6, 7):
            commands.append(['python3', 'tools/cpu05-10-backlog6-boot.py', action, '--cpu', str(cpu)])
    return commands

def validate_plan(p):
    if p.get('baseline_commit') != BASE:
        raise ValueError('Wrong plan revision')
    if p.get('closed_ids') != EXPECTED_CLOSURES:
        raise ValueError('Plan must name exactly the nine requested original requirements')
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
    if b['baseline_commit']!=BASE or b['before_open']!=18 or b['repository_before_open']!=35:
        raise ValueError('Incorrect nine-item baseline')
    if sum(s['before_open'] for s in b['stages'].values())!=18:raise ValueError('Original open inventory changed')
    allowed={'README.md','Makefile','verification/standalone/README.md'}
    allowed.update(f'cores/cpu{cpu:02}/verification/requirements.json' for cpu in (2,5,6,7))
    if set(b['files'])!=allowed:raise ValueError('Unexpected historical file substitution')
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
    if inventory['baseline_commit']!=BASE or len(inventory['files'])!=14074:raise ValueError('Wrong historical inventory')
    with tempfile.TemporaryDirectory(prefix='cpu-backlog6-history-') as directory:
        dest=Path(directory)
        for name,entry in inventory['files'].items():
            data=projected(name,b)
            if blob(data)!=entry['git_blob_sha1']:raise ValueError('Historical source/evidence changed: '+name)
            p=dest/name;p.parent.mkdir(parents=True,exist_ok=True)
            if entry['mode']=='120000':p.symlink_to(data.decode())
            else:
                mode=int(entry['mode'],8)&0o777
                source=ROOT/name
                # Historical check/self-test commands only read tracked inputs.
                # Link their verified unchanged files to bound temporary space;
                # restored baseline files remain independent writable copies.
                if name not in b['files'] and (source.stat().st_mode & 0o777)==mode:
                    try:os.link(source,p)
                    except OSError:p.write_bytes(data);p.chmod(mode)
                else:p.write_bytes(data);p.chmod(mode)
        cmd=['python3','tools/early-backlog5-ten.py','check']
        run=subprocess.run(cmd,cwd=dest,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=1800)
        if run.returncode:raise ValueError('Previous five batches failed:\n'+run.stdout[-16000:])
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
        if cpu in (5,6) and rows['G009']['status']!='checked':
            raise ValueError('CPU5/6 graduation requires external OS qualification')
    return closed
def plan():
    p=json.loads((OUT/'closure-plan.json').read_text())
    return validate_plan(p)
def snapshot():
    b=baseline();p=plan();audit=module('backlog6_audit','tools/coverage-audit.py')
    closed=[];stages=[];other=[]
    for cpu in range(1,29):
        ledger=f'cores/cpu{cpu:02}/'+('sync' if 24<=cpu<=26 else 'verification')+'/requirements.json'
        rows=json.loads((ROOT/ledger).read_text())['requirements']
        current=audit.audit(cpu,False);remaining=[r['id'] for r in rows if r['status']=='open']
        if remaining!=current['open_ids']:raise ValueError('Canonical ledger mismatch')
        if cpu<=10:
            before=original(cpu,b)
            if [r['id'] for r in before if r['status']=='open']!=b['stages'][str(cpu)]['open_ids']:
                raise ValueError('Original nine-item inventory mismatch')
            newly=transitions(cpu,before,rows)
            for row in rows:
                if row['id'] in newly:audit.validate_checked(row,cpu)
            closed+=newly
            stages.append({'cpu':cpu,'newly_checked':newly,'remaining_ids':remaining})
        else:
            if rows!=json.loads(projected(ledger,b))['requirements']:
                raise ValueError('Unrelated canonical ledger changed: '+ledger)
            if remaining:other.append({'cpu':cpu,'ledger':ledger,'remaining_ids':remaining})
    if sorted(closed)!=sorted(p['closed_ids']) or len(closed)!=len(set(closed)):raise ValueError('Closure plan differs from actual transitions')
    remaining=sum(len(s['remaining_ids']) for s in stages)
    outside=sum(len(s['remaining_ids']) for s in other)
    if remaining!=18-len(closed) or outside!=17:raise ValueError('Incorrect remaining count')
    paths={Path(__file__).resolve(),ROOT/'Makefile',ROOT/'README.md',ROOT/'verification/standalone/README.md',ROOT/'.github/workflows/verify.yml'}
    paths.update(ROOT/f'cores/cpu{cpu:02}/verification/requirements.json' for cpu in range(1,29))
    paths.update(ROOT/f'cores/cpu{cpu:02}/sync/requirements.json' for cpu in range(24,27))
    paths.update(q for q in OUT.rglob('*') if q.is_file() and q.name not in ('results.json','checks.log') and '__pycache__' not in q.parts)
    paths.update((ROOT/'tools').glob('*backlog5*.py'))
    paths.update((ROOT/'tools').glob('*backlog6*.py'))
    paths.update(q for q in (ROOT/'verification/backlog5/boot').rglob('*') if q.is_file() and '__pycache__' not in q.parts)
    paths.update(q for q in (ROOT/'verification/backlog6').rglob('*') if q.is_file() and '__pycache__' not in q.parts)
    for cpu in range(1,11):
        for pattern in ('backlog5*','backlog6*'):
            for d in (ROOT/f'cores/cpu{cpu:02}/verification').glob(pattern):
                paths.update(q for q in d.rglob('*') if q.is_file() and '__pycache__' not in q.parts)
    return {'schema_version':1,'status':'pass','baseline_commit':BASE,'before_open':18,'newly_checked':len(closed),
      'after_open':remaining,'repository_before_open':35,'repository_after_open':remaining+outside,'outside_batch_open':outside,
      'original_cpu1_10_open':195,'original_cpu1_10_closed':177+len(closed),'stages':stages,'outside_batch':other,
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
    return f'PASS nine-closure original-contract and publication-plan controls={count}'
def execute():
    output=[history()];print('PASS all177 earlier CPU1-10 closures and all14074 historical files',flush=True)
    for cmd in plan()['commands']:
        if not isinstance(cmd,list) or not cmd or any(not isinstance(s,str) for s in cmd):raise ValueError('Invalid check command')
        run=subprocess.run(cmd,cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=1800)
        output.append('COMMAND '+json.dumps(cmd)+'\n'+run.stdout)
        if run.returncode:raise ValueError('Nine-item evidence check failed: '+json.dumps(cmd)+'\n'+run.stdout[-16000:])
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
        if recorded!=expected:raise ValueError('Changed nine-item publication snapshot')
    log=execute()
    if snapshot()!=before:raise ValueError('Publication inputs changed during validation')
    if a.action=='run':
        (OUT/'checks.log').write_text(log);before['checks_log_sha256']=sha(OUT/'checks.log')
        (OUT/'results.json').write_text(json.dumps(before,sort_keys=True,indent=2)+'\n')
    print(f"PASS nine-closure batch: {before['newly_checked']} closed; {before['after_open']} CPU1-10 opens; {before['repository_after_open']} repository opens")
if __name__=='__main__':main()
