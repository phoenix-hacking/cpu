"""Exhaustive combinational checks with Yosys SAT."""
from pyosys import libyosys as ys

design = ys.Design()
for command in (
    'read_verilog -formal -sv -DSYNTHESIS rtl/cpu23_core.sv rtl/cpu23_invq.sv verification/formal/boundary.sv',
    'prep -top boundary -flatten', 'chformal -lower', 'opt_clean',
    'sat -verify -prove-asserts',
):
    ys.run_pass(command, design)
print("BOUNDARY_SAT routing=proved decoder=proved")
