"""Check retention sequencing and arbitrary stopped endpoint schedules."""
from pathlib import Path
import subprocess
import sys
import tempfile

def solve(path):
    from pyosys import libyosys as yosys
    design = yosys.Design()
    for op in [
        f'read_verilog -formal -sv -DSYNTHESIS rtl/cpu24_power.sv {path} verification/formal/islands.sv',
        'prep -top islands -flatten', 'memory_map', 'async2sync', 'chformal -lower', 'opt_clean',
        'sat -set-assumes -seq 10 -set-at 10 witness 1 -show witness',
        'sat -set-assumes -seq 14 -prove-asserts -verify'
    ]:
        yosys.run_pass(op,design)

def run():
    # The FIFO only copies opaque payloads. Prove eight arbitrary bits
    # with the original pointer, full/empty and reset equations.
    queue = Path('rtl/cpu24_queue.sv').read_text()
    assert queue.count('command_t')==3
    queue = queue.replace('import cpu24_pkg::*;', '').replace('command_t','logic [7:0]')
    with tempfile.TemporaryDirectory() as temp:
        path=Path(temp)/'queue.sv'
        for bad in [False,True]:
            path.write_text(queue.replace('slots[head];','slots[tail];') if bad else queue)
            p=subprocess.run([sys.executable,__file__,str(path)],text=True,
                             stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180)
            signature='model found: FAIL' if bad else 'no model found: SUCCESS'
            if ('SAT solving finished - model found' not in p.stdout or
                'SAT proof finished - '+signature not in p.stdout or bool(p.returncode)!=bad):
                raise ValueError(p.stdout[-1600:])
            print('ISLAND_SAT depth=14 reachable=10 mutant=%d result=%s' %
                  (bad,'caught' if bad else 'proved'),flush=True)
if __name__=='__main__':
    if len(sys.argv)>1: solve(sys.argv[1])
    else: run()
