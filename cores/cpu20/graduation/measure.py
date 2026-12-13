"""Collect CPU20-only executions. HDL generates the stimulus and checks the data."""
from pathlib import Path
from itertools import product
import json
import re
import subprocess
import sys

G = Path('graduation')
OBJ = Path('obj_dir')
SEEDS = (19, 73)
LOADS = [(19, p, g, 0) for p in range(1,5) for g in
         ((1536, 512, 1) if p==2 else (256,64,1))]+[(73,1,1,120)]
MIX = list(product((0,1), repeat=2))
SOURCES = (G/'rtl.f').read_text().splitlines()
CROSS = re.compile(r"combinations\.<outcomes\[(\d)\],tags\[(\d)\],owners\[(\d)\],delays\[(\d)\]>' (\d+)$")


def built(tier):
    top = 'cpu20_'+tier+'_tb'
    directory = OBJ/tier
    files = set(SOURCES)
    if tier == 'restart':
        files = {p for p in files if Path(p).stem in
                 {'cpu20_'+name for name in ('net_pkg','adapter','switch','link','router','node','fabric','retrain')}}
    if tier=='full_uvm':
        top='cpu20_full_uvm'
        files=set(Path('rtl.f').read_text().splitlines())
        files.update(['rtl/cpu20_net_pkg.sv','rtl/vm/cpu20_pointer.sv','graduation/rtl/cpu20_full_bank.sv'])
    files.add(f'graduation/tb/{top}.sv')
    if tier=='platform':
        files.add('graduation/tb/mixed.svh')
    data = (directory/f'V{top}__verFiles.dat').read_text().splitlines()
    cmd = next(line for line in data if line.startswith('C '))
    if not all(flag in cmd for flag in ('--timing','--assert',top)):
        raise ValueError('compile options for '+tier)
    if tier=='full_uvm' and '--coverage-user' not in cmd:
        raise ValueError('missing native UVM coverage')
    observed = set()
    for line in data:
        if not line.startswith('S '):
            continue
        name = line.split('"')[-2]
        if name in files:
            parts = line.split()
            current = Path(name).stat()
            stamp = 10**9*int(parts[5])+int(parts[6])
            if int(parts[1])!=current.st_size or stamp!=current.st_mtime_ns or stamp>(directory/'sim').stat().st_mtime_ns:
                raise ValueError('stale '+tier+' build for '+name)
            observed.add(name)
    if files!=observed:
        raise ValueError(f'{tier} missing {files-observed}')


def execute(tier, *flags):
    built(tier)
    p = subprocess.run([OBJ/tier/'sim',*flags], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=1200)
    if p.returncode or any(tag in p.stdout for tag in ('%Fatal', '%Error', '%Warning')):
        raise ValueError(p.stdout[-950:])
    rows = [s for s in p.stdout.splitlines() if s.startswith(('P19_', 'R19_', 'S19_', 'G20_', 'UVM_ERROR', 'UVM_FATAL'))]
    print(rows[0] if tier=='full_uvm' else rows[-1],flush=True)
    return rows


def run(name):
    if name=='uvm':
        runs=[]
        for mode in ('BASELINE','ADAPTIVE'):
            path=OBJ/'full_uvm'/(mode+'.dat')
            path.unlink(missing_ok=True)
            rows=execute('full_uvm','+'+mode,'+verilator+coverage+file+'+str(path))
            cross=sorted([list(map(int,m.groups())) for row in path.read_text().splitlines()
                          if (m:=CROSS.search(row))])
            runs.append(dict(lines=rows,native=cross))
        return runs
    if name=='mix':
        return [execute('platform', '+MIX', '+SPREAD' if spread else '+CONTEST',
                        '+ADAPTIVE' if adaptive else '+BASELINE') for spread,adaptive in MIX]
    if name=='load':
        return [execute('load',f'+SEED={s}',f'+PATTERN={p}',f'+GAP={gap}',f'+TURN={turn}')
                for s,p,gap,turn in LOADS]
    if name=='fabric':
        proof = subprocess.check_output([sys.executable, G/'tb/prove.py'],text=True,timeout=300)
        return dict(pressure=[execute('pressure', f'+SEED={seed}') for seed in SEEDS],
                    restart=execute('restart'), proof=proof.strip())
    raise ValueError(name)


if __name__=='__main__':
    for name in sys.argv[1:] or ('fabric','mix','load','uvm'):
        result = run(name)
        (OBJ/f'g001-{name}.json').write_text(json.dumps(result,indent=2,sort_keys=True)+'\n')
