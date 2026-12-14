#!/usr/bin/env python3
"""Retain all canonical CPU1--4 fast, unit, SoC and UVM regression runs.

The scenarios and seeds are the existing Makefile contract. Only compilation is
split into generation/link steps to bound memory on the publication host. The
archive checker reconstructs commands and reparses raw logs without binaries.
"""
from __future__ import annotations
import argparse, gzip, hashlib, json, os, re, resource, subprocess, sys
from pathlib import Path
import evidence
from suite_log import validate_suite_log
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).resolve()
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p): return str(Path(p).relative_to(ROOT))
def fp(x): return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def write(p,x): p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def out(cpu): return ROOT/f'cores/cpu{cpu:02d}/verification/backlog4/regression'
def plans(cpu):
    rows=[{'tier':'fast','name':name,'args':args} for name,args in (
        ('fast-seed-1',['+SEED=1']),('fast-seed-42',['+SEED=42']),
        ('fast-no-stalls',['+SEED=1','+NO_STALLS']),('fast-long-delay',['+SEED=20261205','+MAX_DELAY=31']))]
    if cpu in (3,4):rows.append({'tier':'unit','name':'unit','args':[]})
    if cpu==4:
        rows += [{'tier':'soc','name':f'soc-seed-{s}-delay-{d}','args':[f'+SEED={s}',f'+MAX_DELAY={d}']} for s,d in ((1,7),(37,31),(257,0))]
    tests={1:'smoke random fault reset latency',2:'smoke random hazard redirect fault reset latency',3:'smoke random muldiv compressed cache selfmod fault reset latency',4:'smoke csr pmp interrupt debug reset'}[cpu].split()
    tests += ['mutation',{1:'duplicate_retirement_mutation',2:'fetch_identity_mutation',3:'stale_refill_mutation',4:'denied_store_mutation'}[cpu]]
    if cpu==4:tests += ['duplicate_mmio_mutation']
    for name in tests:
        fatal=None
        if 'mutation' in name:
            fatal={ 'mutation':f'CPU{cpu:02d}_DIFF', 'duplicate_retirement_mutation':'CPU01_DUPLICATE_RETIRE','fetch_identity_mutation':'CPU02_FETCH_OWNER','stale_refill_mutation':'CPU03_REFILL_OWNER','denied_store_mutation':'CPU04_DENIED_STORE','duplicate_mmio_mutation':'CPU04_MMIO_OWNER'}[name]
        for seed in ((1,) if fatal else (1,42)):
            rows.append({'tier':'uvm','name':f'cpu{cpu:02d}_{name}_test-seed-{seed}','test':f'cpu{cpu:02d}_{name}_test','seed':seed,'fatal':fatal})
    return rows
def sources(cpu,tier):
    names=[rel(p) for p in evidence._sources(cpu,tier)]
    names += [f'cores/cpu{cpu:02d}/{tier}.f',rel(SELF),'tools/evidence.py','tools/suite_log.py','tools/run-fast.sh','tools/run-fast-regress.sh','tools/run-unit.sh','tools/run-uvm.sh']
    return {n:sha(ROOT/n) for n in sorted(set(names))}
def commands(cpu,tier,tool,uvm,jobs,origin=ROOT):
    core=f'cpu{cpu:02d}'; top=core+{'fast':'_tb','unit':'_unit_tb','soc':'_soc_tb','uvm':'_uvm_top'}[tier]
    directory=f'build/{core}/backlog4-regression/{tier}'
    cmd=[tool,'--cc','--exe','--main','--timing','--assert','--trace','--output-split-cfuncs','500','--output-groups','16']
    if tier=='uvm':cmd+=['--coverage','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD','+define+UVM_NO_DPI',f'+incdir+{uvm}/src',f'{uvm}/src/uvm_pkg.sv']
    else:cmd+=['-Wall']
    cmd += [rel(p) for p in evidence._sources(cpu,tier) if p.suffix=='.sv']
    cmd+=['--top-module',top,'--Mdir',directory,'-o','sim']
    link=['make','-C',directory,'-f',f'V{top}.mk','-j',str(jobs),'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']
    return cmd,link,directory+'/sim'
def run_command(cpu,row,binary):
    cmd=[binary,*row.get('args',[])]
    if row['tier']=='uvm':cmd += [f'+UVM_TESTNAME={row["test"]}','+UVM_NO_RELNOTES',f'+verilator+seed+{row["seed"]}',f'+verilator+coverage+file+{rel(out(cpu))}/{row["name"]}.dat']
    return cmd
def execute(cmd,path,timeout=7200):
    path.parent.mkdir(parents=True,exist_ok=True)
    def limit():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    with path.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\n');f.flush()
        return subprocess.run(cmd,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT,timeout=timeout,preexec_fn=limit).returncode
def pack(path):
    target=Path(str(path)+'.gz');target.write_bytes(gzip.compress(path.read_bytes(),mtime=0));path.unlink();return rel(target)
def raw(path):return gzip.decompress((ROOT/path).read_bytes()).decode()
def parse(cpu,row,text,code):
    core=f'cpu{cpu:02d}'
    if row['tier']!='uvm':
        if code!=0 or re.search(r'%Fatal:|%Error:',text):raise ValueError('Nonzero or fatal functional suite')
        return validate_suite_log(core,row['tier'],text)
    fatal=row['fatal']
    reports={n:re.findall(r'^'+n+r'\s*:\s*(\d+)$',text,re.M) for n in ('UVM_ERROR','UVM_FATAL')}
    fatal_ids=re.findall(r'^UVM_FATAL .*?\[([^\]]+)\]',text,re.M)
    checked=re.findall(r'^UVM_INFO .*?\['+core.upper()+r'_CHECKED\] (.*)$',text,re.M)
    if reports['UVM_ERROR']!=['0']:raise ValueError('Missing clean UVM error summary')
    if fatal:
        if code not in (0,134,-6) or reports['UVM_FATAL']!=['1'] or fatal_ids!=[fatal] or checked:raise ValueError('Wrong or vacuous UVM checker negative')
        return {'fatal_id':fatal,'expected_failures':1}
    if code!=0 or reports['UVM_FATAL']!=['0'] or fatal_ids or re.search(r'%Fatal:|%Error:',text):raise ValueError('Positive UVM run failed')
    if len(checked)!=1 or not re.search(r'completed_cases=[1-9][0-9]*',checked[0]):raise ValueError('Missing completed UVM cases')
    warnings=re.findall(r'^UVM_WARNING .*?\[([^\]]+)\]',text,re.M)
    if any(x not in ('NO_DPI_USED','NO_VISIT_CHECK') for x in warnings):raise ValueError('Unexpected UVM warning')
    return {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',checked[0])}
def run(cpu,args):
    dest=out(cpu);dest.mkdir(parents=True,exist_ok=True)
    old=json.loads((dest/'results.json').read_text()) if (dest/'results.json').exists() else {}
    r={'schema_version':1,'cpu':cpu,'kind':'canonical-inherited-regression','builds':{},'runs':[]}
    for tier in dict.fromkeys(x['tier'] for x in plans(cpu)):
        cmd,link,binary=commands(cpu,tier,args.verilator,args.uvm_home,args.jobs)
        (ROOT/binary).parent.mkdir(parents=True,exist_ok=True)
        b={'source_hashes':sources(cpu,tier),'verilator':args.verilator,'uvm_home':args.uvm_home,'jobs':args.jobs,'generate_command':cmd,'link_command':link,'binary':binary,'version':subprocess.check_output([args.verilator,'--version'],text=True).strip(),'tool_sha256':sha(args.verilator)}
        if tier=='uvm':b['uvm_source_hashes']={str(p.relative_to(Path(args.uvm_home))):sha(p) for p in sorted((Path(args.uvm_home)/'src').rglob('*')) if p.is_file()}
        prior=old.get('builds',{}).get(tier)
        if prior and all(prior.get(k)==v for k,v in b.items()) and (ROOT/binary).is_file() and sha(ROOT/binary)==prior['binary_sha256']:b=prior
        else:
            print(f'BUILD CPU{cpu} {tier}',flush=True)
            for name,command in (('generate',cmd),('link',link)):
                p=dest/f'{tier}-{name}.log';code=execute(command,p)
                if code:raise RuntimeError(f'{p}: failed {code}\n'+p.read_text()[-6000:])
                b[name+'_log']=pack(p);b[name+'_log_sha256']=sha(ROOT/b[name+'_log'])
            b['binary_sha256']=sha(ROOT/binary)
        r['builds'][tier]=b;write(dest/'results.json',r)
        for row in [x for x in plans(cpu) if x['tier']==tier]:
            priorrow=next((x for x in old.get('runs',[]) if x['contract']==row and x['build_fingerprint']==fp(b)),None)
            if priorrow:
                parse(cpu,row,raw(priorrow['log']),priorrow['exit_code']);r['runs'].append(priorrow);continue
            cmd=run_command(cpu,row,binary);p=dest/(row['name']+'.log');code=execute(cmd,p,1800)
            values=parse(cpu,row,p.read_text(),code)
            v={'contract':row,'command':cmd,'build_fingerprint':fp(b),'exit_code':code,'values':values,'log':pack(p)};v['log_sha256']=sha(ROOT/v['log'])
            coverage=dest/(row['name']+'.dat')
            if row['tier']=='uvm' and not row['fatal']:
                if not coverage.is_file() or not coverage.stat().st_size:raise ValueError('Missing coverage')
                v['coverage']=pack(coverage);v['coverage_sha256']=sha(ROOT/v['coverage'])
            else:coverage.unlink(missing_ok=True)
            r['runs'].append(v);write(dest/'results.json',r);print(f'PASS CPU{cpu} {row["name"]}',flush=True)
    check(cpu)
def check(cpu):
    r=json.loads((out(cpu)/'results.json').read_text())
    if r['cpu']!=cpu or [x['contract'] for x in r['runs']]!=plans(cpu):raise ValueError('Missing or altered inherited scenarios')
    if set(r['builds'])!={x['tier'] for x in plans(cpu)}:raise ValueError('Missing tier')
    for tier,b in r['builds'].items():
        if b['source_hashes']!=sources(cpu,tier):raise ValueError('Stale canonical sources')
        cmd,link,binary=commands(cpu,tier,b['verilator'],b['uvm_home'],b['jobs'])
        if b['generate_command']!=cmd or b['link_command']!=link or b['binary']!=binary:raise ValueError('Noncanonical compile command')
        if 'Verilator 5.054' not in b['version'] or not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']):raise ValueError('Missing pinned tool/executable identity')
        for name,command in (('generate',cmd),('link',link)):
            text=raw(b[name+'_log'])
            if sha(ROOT/b[name+'_log'])!=b[name+'_log_sha256'] or text.splitlines()[0]!='COMMAND '+json.dumps(command) or '%Error:' in text:raise ValueError('Build log mismatch')
            if name=='generate' and 'Built from' not in text:raise ValueError('Missing Verilator success summary')
            if name=='link' and ' -o sim' not in text:raise ValueError('Missing link output')
    cells={}
    for row in r['runs']:
        b=r['builds'][row['contract']['tier']];cmd=run_command(cpu,row['contract'],b['binary']);text=raw(row['log'])
        if row['build_fingerprint']!=fp(b) or row['command']!=cmd or text.splitlines()[0]!='COMMAND '+json.dumps(cmd) or sha(ROOT/row['log'])!=row['log_sha256']:raise ValueError('Run identity mismatch')
        if parse(cpu,row['contract'],text,row['exit_code'])!=row['values']:raise ValueError('Raw run result mismatch')
        if 'coverage' in row and sha(ROOT/row['coverage'])!=row['coverage_sha256']:raise ValueError('Coverage changed')
        cells['canonical/'+row['contract']['name']]=1
    print(f'PASS CPU{cpu} canonical inherited regression: {len(r["runs"])} raw runs across {len(r["builds"])} tiers',flush=True)
    return cells
def main():
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--cpu',type=int,choices=range(1,5),required=True);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--uvm-home',default=str(ROOT/'.tools/uvm'));a=p.parse_args()
    run(a.cpu,a) if a.action=='run' else check(a.cpu)
if __name__=='__main__':main()
