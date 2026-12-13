"""Prove arbitration and full-key handoff, substituting an unconstrained sink."""
from pathlib import Path
import importlib.metadata
import subprocess
import sys


def solve():
    from pyosys import libyosys as ys
    design = ys.Design()
    for cmd in ('read_slang -DSYNTHESIS --top cpu21_arb_formal rtl/cpu21_pkg.sv '
                'rtl/mesh/cpu21_mesh_arb.sv graduation/tb/cpu21_arb_formal.sv',
                'prep -top cpu21_arb_formal -flatten', 'memory_map', 'opt -full',
                'sat -seq 2 -prove-skip 1 -prove bad 0 -verify',
                'sat -seq 5 -set-at 1 rst_n 0 -set rst_n 1 -set-at 2 offered 1 '
                '-set-at 3 stalled 1 -set-at 4 overlap 1 -set-at 5 fault 0 -show overlap'):
        ys.run_pass(cmd, design)


if __name__ == '__main__':
    if sys.argv[1:] == ['solve']:
        solve()
    else:
        Path('obj_dir').mkdir(exist_ok=True)
        path = Path('obj_dir/g21-arb-proof.log')
        with path.open('w') as out:
            proc = subprocess.run([sys.executable, __file__, 'solve'], stdout=out, stderr=subprocess.STDOUT,
                                  timeout=240)
        text = path.read_text()
        if (proc.returncode or 'SAT proof finished - no model found: SUCCESS' not in text
                or 'SAT solving finished - model found' not in text):
            raise ValueError(text[-1000:])
        print('A21_FORMAL_PASS transition=2 witness=5 homes=16 pyosys='+importlib.metadata.version('pyosys'))
