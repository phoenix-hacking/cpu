"""Execute the guarded configurations and capture deterministic simulator output."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import argparse
import gzip
import json
import resource
import subprocess
import sys

import proof
from proof import ROOT

HERE = Path(__file__).resolve().parent


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def stage(cpu):
    return ROOT/f'cores/cpu{cpu}'


def directory(cpu, test, width):
    return stage(cpu)/f'obj_dir/graduation-{test}-{width}'


def build():
    for n in (15, 16):
        for w in (4, 6):
            for test in ('boot','limit'):
                subprocess.run(['bash',HERE/'sim.sh',str(n),test,str(w)],check=True)
            if n==15:
                subprocess.run([sys.executable,HERE/'inherit.py','15','branch',str(w)],check=True)
            else:
                subprocess.run(['bash',HERE/'vector.sh',str(w),'build'],check=True)
        for test in ('policy_inherited','retained_trigger_prediction'):
            subprocess.run([sys.executable,HERE/'inherit.py',str(n),test,'6'],check=True)


def execute(item):
    key,folder,args,negative=item
    proc=subprocess.run([folder/'sim',*args],cwd=folder,stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT,text=True,timeout=1500)
    if negative:
        if proc.returncode==0 or negative not in proc.stdout or 'Verilog $finish' in proc.stdout:
            raise ValueError(f'{key} missing {negative}')
    elif proc.returncode or proc.stdout.count('Verilog $finish')!=1:
        raise ValueError(key+' '+proc.stdout[-500:])
    # Strip host paths and wall-clock statistics only.
    lines=[s for s in proc.stdout.splitlines() if s.startswith(
        ('BOOT_', 'LIMIT_', 'DRAIN ', 'K9_', 'CPU14_', 'CPU15_', 'BRANCH_', 'COLLISION ')) or '%Fatal:' in s]
    data=dict(success=not proc.returncode,lines=lines)
    if key.startswith('vector-'):
        data['trace_sha256']=digest(folder/'events.raw')
    print(key,lines[-1][:110],flush=True)
    return key,data


def capture(n, scalar, vector):
    jobs=[]
    for w in (4,6):
        folder=directory(n,'boot',w)
        image='+IMAGE='+str(scalar/'boot.hex')
        jobs.append((f'boot-{w}',folder,[image,*(scalar/'options').read_text().split()],None))
        jobs.append((f'early-{w}',folder,[image,'+START=80200000'],'KERNEL_START_ORDER'))
        folder=directory(n,'limit',w)
        jobs.append((f'limit-{w}',folder,['+LIMIT'],None))
        jobs.append((f'identity-{w}',folder,['+LIMIT','+BAD_ORDER'],'LIMIT_IDENTITY'))
        if n==15:
            jobs.append((f'branch-{w}',directory(n,'branch',w),['+SEED=1','+DELAY=67'],None))
        else:
            jobs.append((f'vector-{w}',directory(n,'vector',w),['+IMAGE='+str(vector/'cpu16.hex'),
                         '+LOG=events.raw',*(vector/'options').read_text().split()],None))
    for seed in (1,42):
        for test,tag,extra in [('retained_trigger_prediction','late',['+TRACE_FILE='+str(seed)+'.trace']),
                              ('policy_inherited','execution',[]),('policy_inherited','reset',['+RESET_CAMPAIGN'])]:
            key=f'{tag}-{seed}'
            jobs.append((key,directory(n,test,6),[f'+SEED={seed}',*extra,f'+verilator+coverage+file+{key}.dat'],None))
    jobs.append(('corrupt-retire',directory(n,'policy_inherited',6),['+SEED=1','+MUTATE_ARCH=1'],'CPU14_W3_ARCH_MISMATCH'))
    with ThreadPoolExecutor(max_workers=4) as workers:
        runs=dict(workers.map(execute,jobs))
    info=dict(cpu=n,simulator=subprocess.check_output(['verilator','--version'],text=True).strip(),
              compiler=(scalar/'compiler').read_text().strip(),
              solver=subprocess.check_output(['z3','--version'],text=True).strip(),
              proof=proof.run_solver().splitlines(),runs=runs)
    for name,obj,image in [('scalar',scalar,'boot.hex'),('vector',vector,'cpu16.hex')]:
        if n==15 and name=='vector':
            continue
        info[name]=dict(symbols=json.loads((obj/'symbols.json').read_text()),
                        hashes={s:digest(obj/s) for s in ('.config','arch/riscv/boot/Image',image,'System.map')})
    return info


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('scalar',type=Path)
    parser.add_argument('vector',type=Path)
    parser.add_argument('--build',action='store_true')
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    if args.build:
        build()
    args.output.mkdir(parents=True,exist_ok=True)
    for cpu in (15,16):
        result=capture(cpu,args.scalar.resolve(),args.vector.resolve())
        raw=json.dumps(result,sort_keys=True,indent=2).encode()
        target=args.output/f'cpu{cpu}.json.gz'
        target.write_bytes(gzip.compress(raw,mtime=0))
        print(target,digest(target),flush=True)
