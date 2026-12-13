"""A deliberately truncated physical tag must release a wrong bank line."""
from pathlib import Path
import argparse
import subprocess
import tempfile

from measure import G, OBJ, SOURCES


def trial(verilator, jobs):
    source = G/'rtl/cpu20_full_bank.sv'
    text = source.read_text()
    match = '{high[w],meta[w].tag}==incoming;'
    if text.count(match)!=1:
        raise ValueError('unexpected full-tag comparison')
    with tempfile.TemporaryDirectory(dir=OBJ) as tmp:
        directory = Path(tmp)
        mutant = directory/source.name
        mutant.write_text(text.replace(match,'meta[w].tag==incoming[3:0];'))
        files = [str(mutant) if f==str(source) else f for f in SOURCES]
        top = 'cpu20_pressure_tb'
        build = subprocess.run([verilator,'--binary','--timing','--assert','--unroll-count','4',
                                '-j',str(jobs),'-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0',
                                '--top-module',top,*files,G/'tb'/f'{top}.sv','--Mdir',directory/'o','-o','sim'],
                               text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        if build.returncode:
            raise RuntimeError(build.stdout[-1400:])
        sim = subprocess.run([directory/'o/sim','+SEED=19'],text=True,timeout=240,
                             stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        failure = next((s for s in sim.stdout.splitlines() if '%Fatal:' in s),'')
        if sim.returncode==0 or not failure.endswith(': G20_MIRROR'):
            raise ValueError('wrong tag mutant failure '+sim.stdout[-650:])
        return failure


if __name__=='__main__':
    ap=argparse.ArgumentParser()
    ap.add_argument('--verilator', default='verilator')
    ap.add_argument('--jobs',type=int,default=2)
    args=ap.parse_args()
    first=trial(args.verilator,args.jobs)
    print(first)
    (OBJ/'g001-alias.txt').write_text(first+'\n')
