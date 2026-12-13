"""Exhaustive combinational promotion check and isolated 4-LUT estimate."""
import importlib.metadata
from pyosys import libyosys as ys

def execute(script):
    design = ys.Design()
    ys.run_pass(script, design)

print('Pyosys',importlib.metadata.version('pyosys'),flush=True)
for head in range(8):
    for priority in (0, 1):
        execute('read_verilog -sv rtl/cpu27_promote.sv verification/promotion_proof.sv; '
                f'chparam -set HEAD {head} -set PREFER {priority} promotion_proof; '
                'prep -top promotion_proof -flatten; opt; sat -verify -prove bad 0')
print('PROMOTION_PROVED slots=8',flush=True)
execute('read_verilog -sv rtl/cpu27_promote.sv; hierarchy -top cpu27_promote; '
        'synth -top cpu27_promote -lut 4; stat; ltp -noff')
