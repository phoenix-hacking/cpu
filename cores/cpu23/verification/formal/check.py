"""Bounded local invalidation checks using Yosys SAT. Include a reachable return."""
from pathlib import Path
import subprocess
import sys
import tempfile

def solve(path, width):
    from pyosys import libyosys as yosys
    design = yosys.Design()
    commands = [
        f"read_verilog -formal -sv -DSYNTHESIS {path} verification/formal/local.sv",
        f"chparam -set W {width} local_check",
        "prep -top local_check -flatten", "memory_map", "async2sync", "chformal -lower", "opt_clean",
        "sat -set-assumes -seq 11 -set-at 11 witness 1 -show witness",
        "sat -set-assumes -seq 13 -prove-asserts -verify",
    ]
    for cmd in commands:
        yosys.run_pass(cmd, design)

def campaign():
    src = Path('rtl/cpu22_local_dir.sv').read_text()
    # The Yosys Verilog reader only needs the packed payload type.
    typedef = 'typedef logic [127:0] line_t;'
    assert typedef in Path('rtl/cpu22_pkg.sv').read_text()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)/'local_dir.sv'
        for w in (4,16):
            for bad in (0,1):
                test = src.replace("active && debt=='0 && return_i", "active && return_i") if bad else src
                path.write_text('package cpu22_pkg; '+typedef+' endpackage\n'+test)
                p = subprocess.run([sys.executable,__file__,'solve',str(path),str(w)],
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT,text=True,timeout=150)
                expect = 'model found: FAIL' if bad else 'no model found: SUCCESS'
                if ('SAT solving finished - model found' not in p.stdout or
                        'SAT proof finished - '+expect not in p.stdout or bool(p.returncode)!=bool(bad)):
                    raise ValueError(p.stdout[-2000:])
                print(f'LOCAL_SAT width={w} depth=13 witness=11 mutant={bad} outcome={"caught" if bad else "proved"}',flush=True)
if __name__=='__main__':
    if len(sys.argv)>1: solve(sys.argv[2],int(sys.argv[3]))
    else: campaign()
