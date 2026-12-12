"""Replay the original outcome contracts using the current standalone CPU15 sources."""
import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import resource
import runpy
import tempfile
import subprocess
import sys
import lzma

G=Path(__file__).resolve().parent
CPU=G.parents[1]
ROOT=CPU.parents[1]
sys.path.insert(0,str(ROOT/'tools'))
GROUPS=('backend','core','platform','uvm','uvm-width')


def inventory():
    tiers={}
    for group in GROUPS:
        legacy=runpy.run_path(str(ROOT/'tools'/f'cpu15-inherited-{group}.py'))
        data,original,*_,runs=legacy['inventory']()
        validate=legacy['policy'].validate_log if group=='uvm-width' else legacy['validate_log']
        for run in runs:
            cfg=data['tiers'][run['tier']]
            key=group if group.startswith('uvm') else cfg['build_group']
            if key not in tiers:
                tiers[key]=(group,original,cfg,validate,[])
            if cfg['sources']!=tiers[key][2]['sources']:
                raise ValueError(f'{key} cannot share a build')
            tiers[key][-1].append(run)
    if sum(len(t[-1]) for t in tiers.values())!=2272:
        raise ValueError('inherited inventory')
    return tiers


def sources(group,cfg,work):
    names=[CPU/f for f in (CPU/'rtl.f').read_text().splitlines()]
    if group=='platform':
        names += [CPU/'rtl'/('cpu06_'+name+'.sv') for name in ('pkg','l1','fabric')]
    fixtures=[ROOT/n for n in cfg['sources'] if '/rtl/' not in n]
    if group=='backend':
        names.extend(ROOT/n for n in cfg["sources"] if n.endswith("/cpu11_lsq.sv"))
        adapter=(CPU/'verification/inherited-backend/cpu13_backend.sv').read_text()
        adapter=adapter.replace('cpu15_policy_backend #','cpu15_replay_backend #').replace(
            ' impl(', " impl(.selective_context_ok_i(1'b0),.token_stop_o(),")
        if adapter.count('cpu15_replay_backend #')!=1:
            raise ValueError('missing backend mapping')
    else:
        adapter=(CPU/'verification/harts/cpu15_hart.sv').read_text()
        adapter=adapter.replace('module cpu15_hart #','module cpu13_core #')
        if adapter.count('cpu15_core #')!=1:
            raise ValueError('missing core mapping')
    if fixtures[0].name not in ('cpu13_backend.sv','cpu13_core.sv'):
        raise ValueError('unexpected first adapter')
    mapped=work/fixtures[0].name
    mapped.write_text(adapter)
    return names+[mapped]+fixtures[1:]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def coverage(raw):
    from cpu13 import functional_bins
    env={'cores/cpu14/verification/inherited/adapters/cpu13_'+n+'uvm_pkg.sv' for n in ('','base_')}
    with tempfile.NamedTemporaryFile('w',suffix='.dat') as db:
        db.write(raw)
        db.flush()
        return functional_bins(Path(db.name),env)


def campaign(key,tier,args):
    group,original,cfg,validate,runs=tier
    if args.profile is not None:
        if key!='uvm':
            raise ValueError('only the canonical UVM suite can be split by profile')
        runs=[r for r in runs if r['profile']==args.profile]
        key+=f'-p{args.profile}'
    d=args.out.resolve()/key
    d.mkdir(exist_ok=True,parents=True)
    files=sources(group,cfg,d)
    flags=['--timing','--assert','--unroll-count','4','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM',
           '-Wno-PINCONNECTEMPTY','-Wno-PINMISSING','--top-module',cfg['top']]
    flags.extend(f'-G{k}={v}' for k,v in cfg.get('parameters',{}).items())
    uvm=group.startswith('uvm')
    if uvm:
        home=Path(os.getenv('UVM_HOME',ROOT/'.tools/uvm')).resolve()/'src'
        flags+=['--coverage-user','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD',
                '+define+UVM_NO_DPI','+incdir+'+str(home),str(home/'uvm_pkg.sv')]
    identity={str(f.relative_to(ROOT)) if f.parent!=d else f.name:digest(f) for f in files}
    if args.verify:
        record=json.loads(lzma.decompress((d/'results.json.xz').read_bytes()))
        if record['source_hashes']!=identity or set(record['logs'])!={r['name'] for r in runs}:
            raise ValueError(f'source or outcome mismatch in {key}')
        for r in runs:
            entry=record['logs'][r['name']]
            validate(original,r,entry['log'],entry['status'],2 if group=='platform' else 1)
            if uvm and entry['status']==0:
                coverage(entry['native'])
        print('Rechecked',key,len(runs))
        return
    build=['verilator','--lint-only' if args.lint else '--binary',*flags]
    if not args.lint:
        build+=['--output-split-cfuncs','500','--output-groups','48','--output-groups-size','8388608',
                '-j',str(args.jobs),'-MAKEFLAGS','OPT_FAST=-O1 OPT_SLOW=-O0','--Mdir',str(d/'sim'),'-o','test']
    print('Lint' if args.lint else 'Build',key,len(runs),flush=True)
    with (d/'build.log').open('w') as out:
        subprocess.run(build+[str(f.relative_to(ROOT)) if f.is_relative_to(ROOT) else str(f) for f in files],check=True,stdout=out,stderr=subprocess.STDOUT)
    if args.lint:
        return
    binary=d/'sim/test'
    def execute(run):
        name=run['name']
        command=[str(binary),*run.get('args',[]),f"+CPU14_PROFILE={run['profile']}"]
        if uvm:
            command += [f"+UVM_TESTNAME={run['test']}",'+UVM_NO_RELNOTES',f"+verilator+seed+{run['seed']}",
                        f'+verilator+coverage+file+{d}/{name}.dat']
        proc=subprocess.run(command,cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=3600)
        log=proc.stdout.decode()
        (d/(name+'.log')).write_text(log)
        validate(original,run,log,proc.returncode,2 if group=='platform' else 1)
        entry=dict(log=log,status=proc.returncode)
        if uvm and proc.returncode==0:
            raw=(d/(name+'.dat')).read_text()
            coverage(raw)
            entry['native']=raw
        return name,entry
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        logs=dict(pool.map(execute,runs))
    if len(logs)!=len(runs):
        raise ValueError('duplicate outcomes')
    result=dict(source_hashes=identity,binary=digest(binary),logs=logs)
    (d/'results.json.xz').write_bytes(lzma.compress(json.dumps(result,sort_keys=True).encode()))
    print('Verified',key,len(logs),flush=True)


if __name__=='__main__':
    os.chdir(ROOT)
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('tiers',nargs='*')
    p.add_argument('--out',type=Path,default=CPU/'obj_dir/inherited')
    p.add_argument('--jobs',type=int,default=2)
    p.add_argument('--workers',type=int,default=2)
    p.add_argument('--verify',action='store_true')
    p.add_argument('--profile',type=int,choices=range(4))
    p.add_argument('--lint',action='store_true')
    args=p.parse_args()
    tiers=inventory()
    for key in args.tiers or tiers:
        campaign(key,tiers[key],args)
