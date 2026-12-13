"""Check the unmodified guard using Slang elaboration and Yosys SAT."""
from pathlib import Path
import sys
import importlib.metadata
import subprocess

def solve():
    from pyosys import libyosys as ys
    design=ys.Design()
    for cmd in ("read_slang -DSYNTHESIS --top cpu21_guard_formal rtl/cpu21_pkg.sv rtl/cpu21_timing_guard.sv verification/wave3/cpu21_guard_formal.sv",
                "prep -top cpu21_guard_formal -flatten", "memory_map", "opt -full", "techmap", "opt -full", "abc -g AND", "opt_clean",
                "sat -seq 2 -prove-skip 1 -prove transition_bad 0 -verify",
                "sat -seq 12 -set rst_n 1 -set-at 1 rst_n 0 -set-at 12 witness 1 -show witness",
                "sat -seq 16 -set rst_n 1 -set-at 1 rst_n 0 -prove-skip 1 -prove window_bad 0 -verify"):
        ys.run_pass(cmd,design)

    config=ys.Design()
    rtl=" ".join(Path("verification/wave3/stress.f").read_text().splitlines()[:6])
    for cmd in (f"read_slang -DSYNTHESIS --top cpu21_config_formal {rtl} verification/wave3/cpu21_config_formal.sv",
                "prep -top cpu21_config_formal -flatten", "memory_map", "opt -full",
                "sat -seq 2 -set-at 1 rst_n 0 -set-at 2 rst_n 1 -prove-skip 1 -prove bad 0 -verify"):
        ys.run_pass(cmd,config)

if __name__ == "__main__":
    if sys.argv[1:]==["solve"]:
        solve()
    else:
        Path("obj_dir").mkdir(exist_ok=True)
        p=subprocess.run([sys.executable,__file__,"solve"],text=True,stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT,timeout=240)
        Path("obj_dir/guard.log").write_text(p.stdout)
        if (p.returncode or p.stdout.count("SAT proof finished - no model found: SUCCESS")!=3
                or "SAT solving finished - model found" not in p.stdout):
            raise ValueError(p.stdout[-1500:])
        print("F21_PASS transition=2 recovery=16 witness=12 config_bits=25 pyosys="+importlib.metadata.version("pyosys"))
