#!/usr/bin/env python3
"""Publish exactly 50 original closures while preserving prior validation.

Historical snapshots are replayed in a disposable original-ledger view. Neither
old receipts nor their validators are rewritten to accept today's counts.
"""
from __future__ import annotations
import argparse, copy, gzip, hashlib, importlib.util, json, os, shutil, subprocess, sys, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'verification/backlog4';BASELINE='c782d99e6401aa186a935848029daa24fa4a5336'
NEW={1:['G002','G006'],2:['V007','V012','G002','G004'],3:['G002'],4:['G002','G004'],5:['V005','V007','V012','V013','V014','V015','V016','V017','V019','G002','G005','G006'],6:['V007','V008','V009','V012','G002','G004'],7:['V004','V005','V006','V011','V012','G002','G004','G005','G006'],8:['V011','G002','G004','G005','G006'],9:['V011','G002','G004','G005','G006'],10:['G002','G004','G005','G006']}
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def fingerprint(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def blob(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
def baseline():
    b=json.loads((OUT/'baseline.json').read_text())
    if b['baseline_commit']!=BASELINE or b['before_open']!=78 or b['target_count']!=50:raise ValueError('Wrong original backlog baseline')
    if sum(map(len,NEW.values()))!=50:raise ValueError('Changed requested batch size')
    for cpu,names in NEW.items():
        if b['stages'][str(cpu)]['targets']!=[f'CPU{cpu:02d}-{n}' for n in names]:raise ValueError('Changed selected original requirements')
    return b
def projected_bytes(name,b):
    if name in b['files']:
        entry=b['files'][name];data=gzip.decompress((ROOT/entry['archive']).read_bytes())
        if hashlib.sha256(data).hexdigest()!=entry['sha256'] or blob(data)!=entry['git_blob_sha1']:raise ValueError('Damaged historical baseline: '+name)
        return data
    p=ROOT/name
    return os.readlink(p).encode() if p.is_symlink() else p.read_bytes()
def original_rows(cpu,b=None):
    b=baseline() if b is None else b
    rows=json.loads(projected_bytes(f'cores/cpu{cpu:02d}/verification/requirements.json',b))['requirements']
    compact=[{k:r[k] for k in ('id','open','required_interactions','status','title')} for r in rows]
    if compact!=b['stages'][str(cpu)]['requirements']:raise ValueError('Original requirement summary differs from archived ledger')
    return rows
def historical_inputs():
    b=baseline();inventory=json.loads((OUT/'historical-file-inventory.json').read_text())
    if inventory['baseline_commit']!=BASELINE or len(inventory['files'])!=12598:raise ValueError('Changed historical file inventory')
    for name,entry in inventory['files'].items():
        if Path(name).is_absolute() or '..' in Path(name).parts or blob(projected_bytes(name,b))!=entry['git_blob_sha1']:raise ValueError('Changed historical source/evidence: '+name)
    return b,inventory
def history_replay():
    b,inventory=historical_inputs()
    with tempfile.TemporaryDirectory(prefix='cpu-backlog4-history-') as directory:
        dest=Path(directory)
        for name,entry in inventory['files'].items():
            p=dest/name;p.parent.mkdir(parents=True,exist_ok=True)
            if entry['mode']=='120000':p.symlink_to(projected_bytes(name,b).decode())
            else:
                p.write_bytes(projected_bytes(name,b));p.chmod(int(entry['mode'],8)&0o777)
        command=['python3','tools/early-backlog3.py','check']
        result=subprocess.run(command,cwd=dest,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=1500)
        if result.returncode:raise ValueError('Historical archive replay failed:\n'+result.stdout[-12000:])
    return 'HISTORICAL_BASELINE '+BASELINE+'\nCOMMAND '+json.dumps(command)+'\n'+result.stdout
def commands():
    c=[['tools/cpu01-04-backlog4-qualify.py','check','--cpu',str(n)] for n in range(1,5)]
    c += [['tools/cpu02-backlog4-matrix.py','self-test'],['tools/test-backlog4-root.py']]
    c += [['tools/cpu05-backlog4.py','check'],['tools/cpu05-backlog4.py','self-test'],['tools/cpu05-backlog4-regression.py','check'],['tools/cpu05-backlog4-scope.py','check'],['tools/cpu05-backlog4-qualify.py','check'],['tools/cpu05-backlog4-qualify.py','self-test']]
    c += [['tools/cpu06-backlog4.py','check'],['tools/cpu06-backlog4.py','self-test']]
    c += [['tools/cpu07-10-backlog4-closures.py','check'],['tools/cpu07-10-backlog4-closures.py','self-test']]
    return c
def transitions(cpu,old,rows):
    if [r['id'] for r in old]!=[r['id'] for r in rows]:raise ValueError('Changed original requirement inventory')
    actual=[]
    for a,b in zip(old,rows):
        if any(a[k]!=b[k] for k in ('id','title','required_interactions')):raise ValueError('Changed original obligation: '+a['id'])
        if a['status']=='open' and b['status']=='checked':
            if b.get('documentary') or b['open']:raise ValueError('Unsupported closure claim')
            actual.append(b['id'])
        elif a['status']!=b['status']:raise ValueError('Unapproved status transition')
        elif a['id'] not in ({f'CPU{cpu:02d}-G003'} if cpu in (1,2,3) else set()) and a!=b:raise ValueError('Untouched original requirement changed: '+a['id'])
    if sorted(actual)!=sorted(f'CPU{cpu:02d}-{n}' for n in NEW[cpu]):raise ValueError(f'CPU{cpu}: not the exact requested original closure set')
    return actual
def snapshot():
    b=baseline();audit=module('backlog4_audit','tools/coverage-audit.py');stages=[];outside=[];all_open=0;canonical=[]
    for cpu in range(1,29):
        ledger=f'cores/cpu{cpu:02d}/'+('sync' if 24<=cpu<=26 else 'verification')+'/requirements.json'
        path=ROOT/ledger;data=json.loads(path.read_text());rows=data['requirements'];remaining=[r['id'] for r in rows if r['status']=='open'];all_open+=len(remaining)
        current_audit=audit.audit(cpu,False)
        if current_audit['open_ids']!=remaining:raise ValueError('Current ledger differs from canonical repository audit')
        if cpu<=10:
            old=original_rows(cpu,b);new=transitions(cpu,old,rows)
            for row in rows:
                if row['id'] in new:audit.validate_checked(row,cpu)
            audit.audit(cpu,False)
            stages.append({'cpu':cpu,'before_open':sum(x['status']=='open' for x in old),'newly_checked':new,'after_open':len(remaining),'remaining_ids':remaining})
        elif remaining:outside.append({'cpu':cpu,'ledger':ledger,'open':len(remaining),'remaining_ids':remaining})
    if sum(s['after_open'] for s in stages)!=28 or all_open!=45 or sum(x['open'] for x in outside)!=17:raise ValueError('Wrong exact remaining counts')
    for cpu in range(1,11):
        record=json.loads((ROOT/f'cores/cpu{cpu:02d}/verification/backlog4/regression/results.json').read_text())
        reused=len(json.loads((ROOT/'cores/cpu07/verification/backlog/uvm/results.json').read_text())['plan']) if cpu==7 else 0
        canonical.append({'cpu':cpu,'new_executions':len(record['runs']),'reused_source_bound_executions':reused,'total':len(record['runs'])+reused})
    if sum(r['new_executions'] for r in canonical)!=321 or sum(r['total'] for r in canonical)!=335:raise ValueError('Incomplete original canonical execution inventory')
    paths={ROOT/'Makefile',ROOT/'README.md',ROOT/'verification/standalone/README.md',ROOT/'.github/workflows/verify.yml',Path(__file__).resolve()}
    paths.update(ROOT/c[0] for c in commands())
    paths.update(ROOT/f'cores/cpu{n:02d}/verification/requirements.json' for n in range(1,29))
    paths.update(ROOT/f'cores/cpu{n:02d}/sync/requirements.json' for n in range(24,27))
    paths.update(p for p in OUT.rglob('*') if p.is_file() and p.name not in ('results.json','checks.log'))
    paths.update(p for p in (ROOT/'tools').glob('*backlog4*.py'))
    for cpu in range(1,11):paths.update(p for p in (ROOT/f'cores/cpu{cpu:02d}/verification/backlog4').rglob('*') if p.is_file() and '__pycache__' not in p.parts)
    return {'schema_version':1,'date':'2026-12-14','baseline_commit':BASELINE,'status':'pass','before_open':78,'newly_checked':50,'after_open':28,'repository_before_open':95,'repository_after_open':45,'outside_batch_open':17,'original_cpu1_10_open':195,'original_cpu1_10_closed':167,'stages':stages,'outside_batch':outside,'canonical_regressions':canonical,'ledger_policy':'Matches tools/coverage-audit.py: CPU24-26 use current sync/requirements.json; their parallel-stage verification/requirements.json files are retained historical records.','commands':[['python3',*c] for c in commands()],'source_hashes':{str(p.relative_to(ROOT)):sha(p) for p in sorted(paths)},'scope':'50 original CPU1-10 verification requirement closures. Remaining28 batch requirements and17 other repository obligations remain open. No full-stage correctness, physical signoff or formal graduation claim.'}
def self_test():
    b=baseline();n=0
    for cpu in range(1,11):
        rows=json.loads((ROOT/f'cores/cpu{cpu:02d}/verification/requirements.json').read_text())['requirements'];old=original_rows(cpu,b);transitions(cpu,old,rows)
        variants=[]
        for field,value in [('title','silently changed'),('required_interactions',[])]:
            copyrows=copy.deepcopy(rows);copyrows[0][field]=value;variants.append(copyrows)
        changed=next(i for i,r in enumerate(rows) if r['id']==f'CPU{cpu:02d}-{NEW[cpu][0]}')
        for field,value in [('status','open'),('documentary',True),('open',['unfinished'])]:
            copyrows=copy.deepcopy(rows);copyrows[changed][field]=value;variants.append(copyrows)
        variants.append(rows[:-1])
        copyrows=copy.deepcopy(rows);next(r for r in copyrows if r['status']=='open')['open']=['Original unfinished scope discarded'];variants.append(copyrows)
        for damaged in variants:
            try:transitions(cpu,old,damaged)
            except (ValueError,KeyError,TypeError):n+=1
            else:raise ValueError('Damaged original-contract transition accepted')
    line=f'PASS fourth-batch original-contract controls={n}'
    print(line);return line
def execute():
    logs=[history_replay()];print('PASS original117 closed requirements and all three historical archive gates replayed',flush=True)
    for command in commands():
        result=subprocess.run([sys.executable,*command],cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=900)
        logs.append('COMMAND '+json.dumps(['python3',*command])+'\n'+result.stdout)
        if result.returncode:raise ValueError(f'Fourth-batch check failed {command}:\n'+result.stdout[-12000:])
        print(result.stdout.strip(),flush=True)
    logs.append('COMMAND '+json.dumps(['python3','tools/early-backlog4.py','self-test'])+'\n'+self_test()+'\n');return '\n'.join(logs)
def main():
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check','history','self-test','inventory']);a=p.parse_args()
    if a.action=='history':print(history_replay());return
    if a.action=='self-test':self_test();return
    if a.action=='inventory':print(json.dumps(snapshot(),indent=2));return
    if a.action=='run':
        before=snapshot();log=execute()
        if snapshot()!=before:raise ValueError('Publication inputs changed during checks')
        (OUT/'checks.log').write_text(log);before['checks_log_sha256']=sha(OUT/'checks.log');(OUT/'results.json').write_text(json.dumps(before,sort_keys=True,indent=2)+'\n')
    else:
        r=json.loads((OUT/'results.json').read_text());current=snapshot();current['checks_log_sha256']=sha(OUT/'checks.log')
        if current!=r:raise ValueError('Changed final publication source/evidence snapshot')
        execute()
    print('PASS fourth CPU1-10 backlog batch:50 additional original requirements;78 ->28 batch opens;95 ->45 repository opens')
if __name__=='__main__':main()
