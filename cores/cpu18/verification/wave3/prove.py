"""Run Yosys SAT over the endpoint RTL with its exact packed types."""
from pathlib import Path
import importlib.metadata
import subprocess
import sys
import tempfile


def solve():
    from pyosys import libyosys as yosys
    package = Path("rtl/cpu18_pkg.sv").read_text().split("  function automatic", 1)[0]
    with tempfile.TemporaryDirectory(dir="obj_dir") as tmp:
        types = Path(tmp)/"types.sv"
        types.write_text(package+"endpackage\n")
        design = yosys.Design()
        for cmd in [f"read_verilog -formal -sv -DSYNTHESIS {types} rtl/cpu18_endpoint.sv "
                    "verification/wave3/endpoint_formal.sv",
                    "prep -top endpoint_formal -flatten", "async2sync", "chformal -lower", "opt_clean",
                    "sat -set-assumes -seq 7 -set-at 7 witness 1 -show witness",
                    "sat -set-assumes -seq 12 -prove-asserts -verify"]:
            yosys.run_pass(cmd, design)


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "solve":
        solve()
    else:
        output = Path("obj_dir/endpoint.log")
        result = subprocess.run([sys.executable, __file__, "solve"], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, timeout=240)
        output.write_text(result.stdout)
        if (result.returncode or "SAT solving finished - model found" not in result.stdout or
                "SAT proof finished - no model found: SUCCESS" not in result.stdout):
            raise ValueError(result.stdout[-1100:])
        print("W18_FORMAL_PASS depth=12 assertions=10 cover=7 pyosys="+importlib.metadata.version('pyosys'))
