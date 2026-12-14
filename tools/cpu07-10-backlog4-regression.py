#!/usr/bin/env python3
"""Execute and archive the original CPU7--10 declared regression tiers.

No undocumented selection: every sources.json run is required, except CPU7's
native UVM is reused from its complete, independently checked earlier archive.
The portable check consumes retained raw output, not build-directory stamps.
"""
from __future__ import annotations
import argparse, gzip, hashlib, json, os, re, resource, subprocess, sys
from pathlib import Path
import advanced
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).resolve()
def rel(p): return str(Path(p).resolve().relative_to(ROOT))
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def fp(x): return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def write(p,x): p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def paths(cpu): return ROOT/f'cores/cpu{cpu:02d}/verification/backlog4/regression'
def snapshot(d,t):
    names=list(d['tiers'][t]['sources'])+[f'cores/cpu{d["cpu"]:02d}/verification/sources.json',rel(SELF),'tools/advanced.py','tools/evidence.py']
    for pattern in d['tiers'][t].get('assets',[]): names += [rel(p) for p in sorted(ROOT.glob(pattern)) if p.is_file()]
    return {n:sha(ROOT/n) for n in sorted(set(names))}
def command(d,t,exe,jobs,uvm):
    c=d['tiers'][t]; build=ROOT/f'build/cpu{d["cpu"]:02d}/backlog4-regression/{t}'
    cmd=[exe,'--cc','--exe','--main','--timing','--assert','--output-split-cfuncs','500','--output-groups','16']
    if t=='uvm': cmd += ['--coverage','--trace','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD','+define+UVM_NO_DPI',f'+incdir+{uvm}/src',f'{uvm}/src/uvm_pkg.sv']
    else: cmd += ['-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY']
    cmd += [f'-G{k}={v}' for k,v in c.get('parameters',{}).items()]
    cmd += [*c['sources'],'--top-module',c['top'],'--Mdir',rel(build),'-o','sim']
    link=['make','-C',rel(build),'-f',f'V{c["top"]}.mk','-j',str(jobs),'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']
    return cmd,link,build/'sim'
def execute(cmd,log,timeout=7200):
    log.parent.mkdir(parents=True,exist_ok=True)
    def limit(): resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\n'); f.flush()
        out=subprocess.run(cmd,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT,timeout=timeout,preexec_fn=limit)
    return out.returncode

def archive_log(p):
    target=Path(str(p)+'.gz')
    with p.open('rb') as f,gzip.GzipFile(filename='',mode='wb',fileobj=target.open('wb'),mtime=0) as g: g.write(f.read())
    p.unlink();return rel(target)
def loadlog(p): return gzip.decompress((ROOT/p).read_bytes()).decode()
def selected(d): return [r for r in d['runs'] if not(d['cpu']==7 and r['tier']=='uvm')]
def run(cpu,args):
    d=advanced.read_manifest(cpu); out=paths(cpu); out.mkdir(parents=True,exist_ok=True)
    result={'schema_version':1,'cpu':cpu,'kind':'complete-declared-regression','runner_sha256':sha(SELF),'builds':{},'runs':[],'reused':[]}
    old={}
    if (out/'results.json').exists(): old=json.loads((out/'results.json').read_text())
    for tier in dict.fromkeys(r['tier'] for r in selected(d)):
        hashes=snapshot(d,tier);cmd,link,binary=command(d,tier,args.verilator,args.jobs,args.uvm_home);binary.parent.mkdir(parents=True,exist_ok=True)
        info={'version':subprocess.check_output([args.verilator,'--version'],text=True).strip(),'sha256':sha(args.verilator)}
        receipt={'source_hashes':hashes,'source_fingerprint':fp(hashes),'tool':info,'generate_command':cmd,'link_command':link,'uvm_source_hashes':{}}
        if tier=='uvm':receipt['uvm_source_hashes']={str(p.relative_to(Path(args.uvm_home))):sha(p) for p in sorted((Path(args.uvm_home)/'src').rglob('*')) if p.is_file()}
        prior=old.get('builds',{}).get(tier)
        if prior and all(prior.get(k)==v for k,v in receipt.items()) and binary.exists() and sha(binary)==prior.get('binary_sha256'):
            receipt=prior
        else:
            print(f'BUILD CPU{cpu} {tier}',flush=True)
            gen=out/f'{tier}-generate.log';code=execute(cmd,gen)
            if code:raise RuntimeError(f'{gen} generation failed {code}: '+gen.read_text()[-7000:])
            linklog=out/f'{tier}-link.log';code=execute(link,linklog)
            if code:raise RuntimeError(f'{linklog} link failed {code}: '+linklog.read_text()[-7000:])
            receipt.update(binary_sha256=sha(binary),generate_log=archive_log(gen),link_log=archive_log(linklog))
            receipt['generate_log_sha256']=sha(ROOT/receipt['generate_log']);receipt['link_log_sha256']=sha(ROOT/receipt['link_log'])
        result['builds'][tier]=receipt
        for row in [r for r in selected(d) if r['tier']==tier]:
            priorrow=next((r for r in old.get('runs',[]) if r['contract']==row and r['build_fingerprint']==fp(receipt)),None)
            if priorrow and (ROOT/priorrow['log']).exists() and sha(ROOT/priorrow['log'])==priorrow['log_sha256']:
                advanced.validate_log(d,row,loadlog(priorrow['log']),priorrow['exit_code']);result['runs'].append(priorrow);continue
            cmd=[rel(binary),*row.get('args',[])]
            coverage=None
            if tier=='uvm':
                cmd += [f'+UVM_TESTNAME={row["test"]}','+UVM_NO_RELNOTES',f'+verilator+seed+{row["seed"]}']
                if not row.get('fatal_id'):
                    coverage=out/(row['name']+'.dat');cmd += [f'+verilator+coverage+file+{rel(coverage)}']
            logfile=out/(row['name']+'.log');code=execute(cmd,logfile,row.get('timeout_seconds',900))
            values=advanced.validate_log(d,row,logfile.read_text(),code)
            record={'contract':row,'command':cmd,'command_sha256':fp(cmd),'exit_code':code,'values':values,'build_fingerprint':fp(receipt),'log':archive_log(logfile)}
            record['log_sha256']=sha(ROOT/record['log'])
            if coverage:
                if not coverage.exists(): raise RuntimeError('Missing emitted coverage')
                record['coverage']=archive_log(coverage);record['coverage_sha256']=sha(ROOT/record['coverage'])
            result['runs'].append(record);write(out/'results.json',result)
            print(f'PASS CPU{cpu} {row["name"]}',flush=True)
    if cpu==7:
        path='cores/cpu07/verification/backlog/uvm/results.json'
        subprocess.run([sys.executable,'tools/cpu07-backlog-uvm.py','check'],cwd=ROOT,check=True)
        result['reused']=[{'path':path,'sha256':sha(ROOT/path),'command':['python3','tools/cpu07-backlog-uvm.py','check']}]
    write(out/'results.json',result);check(cpu)
def check(cpu):
    d=advanced.read_manifest(cpu);p=paths(cpu)/'results.json';r=json.loads(p.read_text())
    if r.get('cpu')!=cpu or r['runner_sha256']!=sha(SELF):raise ValueError('Archive CPU or runner mismatch')
    if [v['contract'] for v in r['runs']]!=[row for t in dict.fromkeys(x['tier'] for x in selected(d)) for row in selected(d) if row['tier']==t]:raise ValueError('Missing, duplicated or altered declared run')
    if set(r['builds'])!={v['tier'] for v in selected(d)}:raise ValueError('Missing tier build')
    for t,b in r['builds'].items():
        if b['source_hashes']!=snapshot(d,t) or b['source_fingerprint']!=fp(b['source_hashes']):raise ValueError('Stale compiler source snapshot')
        for k in ('generate','link'):
            if sha(ROOT/b[k+'_log'])!=b[k+'_log_sha256'] or loadlog(b[k+'_log']).splitlines()[0]!='COMMAND '+json.dumps(b[k+'_command']):raise ValueError('Build command or raw log mismatch')
        if not re.fullmatch('[a-f0-9]{64}',b['binary_sha256']):raise ValueError('Missing executable fingerprint')
    for v in r['runs']:
        b=r['builds'][v['contract']['tier']]
        if v['build_fingerprint']!=fp(b) or v['command_sha256']!=fp(v['command']):raise ValueError('Run does not name captured build/command')
        if sha(ROOT/v['log'])!=v['log_sha256'] or loadlog(v['log']).splitlines()[0]!='COMMAND '+json.dumps(v['command']):raise ValueError('Run raw command/log mismatch')
        if advanced.validate_log(d,v['contract'],loadlog(v['log']),v['exit_code'])!=v['values']:raise ValueError('Raw run summary disagrees')
        if 'coverage' in v and sha(ROOT/v['coverage'])!=v['coverage_sha256']:raise ValueError('Coverage changed')
    if cpu==7:
        if len(r['reused'])!=1 or r['reused'][0]['sha256']!=sha(ROOT/r['reused'][0]['path']):raise ValueError('Reused native UVM archive changed')
        subprocess.run([sys.executable,'tools/cpu07-backlog-uvm.py','check'],cwd=ROOT,check=True)
    print(f'PASS CPU{cpu} complete declared regression: {len(r["runs"])} newly archived runs; {len(r["reused"])} previously complete campaigns',flush=True)
def main():
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--cpu',type=int,choices=range(7,11),required=True);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--uvm-home',default=str(ROOT/'.tools/uvm'));a=p.parse_args()
    (run(a.cpu,a) if a.action=='run' else check(a.cpu))
if __name__=='__main__':main()
