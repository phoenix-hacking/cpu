"""Check the accepted-address boundary and reproduce a premature cancellation."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

from measure import G, OBJ


def run(verilator, jobs, mutate):
    bank = G/'rtl/cpu20_full_bank.sv'
    inputs = [*Path('rtl.f').read_text().splitlines(), 'rtl/cpu20_net_pkg.sv', 'rtl/vm/cpu20_pointer.sv']
    with tempfile.TemporaryDirectory(dir=OBJ) as name:
        tmp = Path(name)
        if mutate:
            src = bank.read_text()
            anchor = '.busy_i(accept_i)'
            if src.count(anchor)!=1:
                raise ValueError('claim mutation location')
            bank = tmp/bank.name
            bank.write_text(src.replace(anchor,'.busy_i(!free_i || accept_i)'))
        build = subprocess.run([verilator, '--binary', '--timing', '--assert', '-j', str(jobs),
                                '--top-module', 'cpu20_claim_tb', '--Mdir', tmp/'build', '-o', 'sim',
                                *inputs, bank, G/'tb/cpu20_claim_tb.sv'],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=240)
        if build.returncode:
            raise ValueError(build.stdout[-1200:])
        p = subprocess.run([tmp/'build/sim'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, timeout=60)
        fatal = next((s for s in p.stdout.splitlines() if '%Fatal:' in s), '')
        if mutate:
            if p.returncode==0 or not fatal.endswith(': G20_PHANTOM_CLAIM'):
                raise ValueError(p.stdout[-800:])
            return fatal
        if p.returncode or fatal or '%Error' in p.stdout or '%Warning' in p.stdout:
            raise ValueError(p.stdout[-800:])
        return [s for s in p.stdout.splitlines() if s.startswith('G20_CLAIM ')]


if __name__=='__main__':
    ap=argparse.ArgumentParser()
    ap.add_argument('--verilator',default='verilator')
    ap.add_argument('--jobs',type=int,default=2)
    args=ap.parse_args()
    result = [run(args.verilator,args.jobs,m) for m in (False,True)]
    print(*result[0], result[1], sep='\n')
    (OBJ/'g001-claim.json').write_text(json.dumps(result,indent=2)+'\n')
