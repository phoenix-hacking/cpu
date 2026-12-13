"""Prove the single-step bank protocol and check a nonvacuous eviction trace."""
import importlib.metadata
from pathlib import Path
import subprocess
import sys
from mutate import BANK


def solve():
    from pyosys import libyosys as ys
    design = ys.Design()
    rtl = ' '.join(BANK)
    # Arbitrary starting phase. Hold the write for one tick and wait a
    # second tick for the acknowledgement, then issue the actual refill.
    cover = ('sat -seq 7 -set adaptive 1 -set rst_n 1 -set-at 1 evict 1 -set-at 1 ready 0 '
             '-set-at 2 evict 1 -set-at 2 ready 1 -set-at 3 wait_write 1 -set-at 3 reply 0 '
             '-set-at 4 wait_write 1 -set-at 4 reply 1 -set-at 5 fetch 1 -set-at 5 ready 1 '
             '-set-at 6 wait_read 1 -set-at 6 reply 1 -set-at 7 held 1 -show held')
    for cmd in (f'read_slang -DSYNTHESIS --top cpu21_bank_formal {rtl} graduation/tb/cpu21_bank_formal.sv',
                'prep -top cpu21_bank_formal -flatten', 'memory_map', 'opt -full', 'techmap',
                'opt -full', 'abc -g AND', 'opt_clean',
                'sat -seq 2 -set adaptive 0 -prove-skip 1 -prove bad 0 -verify',
                'sat -seq 2 -set adaptive 1 -prove-skip 1 -prove bad 0 -verify', cover):
        ys.run_pass(cmd, design)


if __name__ == '__main__':
    if sys.argv[1:] == ['solve']:
        solve()
    else:
        Path('obj_dir').mkdir(exist_ok=True)
        path = Path('obj_dir/g21-bank-proof.log')
        with path.open('w') as out:
            proc = subprocess.run([sys.executable, __file__, 'solve'], stdout=out, stderr=subprocess.STDOUT,
                                  timeout=400)
        text = path.read_text()
        if (proc.returncode or text.count('SAT proof finished - no model found: SUCCESS') != 2
                or 'SAT solving finished - model found' not in text):
            raise ValueError(text[-1000:])
        print('B21_FORMAL_PASS policies=2 transition=2 witness=7 pyosys='+importlib.metadata.version('pyosys'))
