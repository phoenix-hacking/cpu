"""Read the actual packet RTL in Slang and bound accepted-data conservation."""
from pathlib import Path
import subprocess
import sys


def solve():
    from pyosys import libyosys as y
    design=y.Design()
    packages=' '.join(n for n in Path('unit.f').read_text().splitlines() if n.endswith('_pkg.sv'))
    for command in [
        f'read_slang --top link_check -DSYNTHESIS {packages} rtl/cpu25_sideband_mgr.sv '
        'rtl/cpu25_d2d_link.sv verification/formal/link.sv',
        'prep -top link_check -flatten', 'memory_map','async2sync','chformal -lower','opt_clean',
        'select -assert-any t:$assert', 'select -clear',
        'sat -seq 16 -set-at 16 witness 1 -show witness',
        'sat -seq 15 -prove-asserts -verify']:
        y.run_pass(command,design)


if __name__=='__main__':
    if len(sys.argv)>1:
        solve()
    else:
        r=subprocess.run([sys.executable,__file__,'solve'],stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT,text=True,timeout=360)
        if (r.returncode or 'SAT solving finished - model found' not in r.stdout or
                'SAT proof finished - no model found: SUCCESS' not in r.stdout):
            raise RuntimeError(r.stdout[-2200:])
        print('REPLAY_SAT depth=15 witness_duplicate=16 width=2 slots=2')
