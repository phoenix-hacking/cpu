"""Run Yosys SAT on the retrain controller and two reversible guard mutations."""
import importlib.metadata
from pathlib import Path
import subprocess
import sys
import tempfile

RTL = Path("graduation/rtl/cpu21_smp_retrain.sv")


def solve(source):
    from pyosys import libyosys as yosys
    design = yosys.Design()
    for cmd in [f"read_verilog -formal -sv {source} graduation/tb/retrain_formal.sv",
                "prep -top retrain_formal -flatten", "async2sync", "chformal -lower", "opt_clean",
                "sat -set-assumes -seq 7 -set-at 7 witness 1 -show witness",
                "sat -set-assumes -seq 12 -prove-asserts -verify"]:
        yosys.run_pass(cmd, design)


def check(source, label, expect_pass):
    output = Path("obj_dir")/(label+".log")
    result = subprocess.run([sys.executable,__file__,"solve",str(source)],stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT,text=True,timeout=240)
    output.write_text(result.stdout)
    signature = "no model found: SUCCESS" if expect_pass else "model found: FAIL"
    if ((result.returncode==0)!=expect_pass or "SAT solving finished - model found" not in result.stdout
            or "SAT proof finished - "+signature not in result.stdout):
        raise ValueError(label+" unexpected solver outcome "+result.stdout[-1100:])


def main():
    check(RTL,"retrain",True)
    with tempfile.TemporaryDirectory(dir="obj_dir") as directory:
        mutant = Path(directory)/RTL.name
        for phase,guard in (("DRAIN","quiet_i"),("TRAIN","&trained_i")):
            anchor = f"{phase}: if({guard})"
            text = RTL.read_text()
            if text.count(anchor)!=1:
                raise ValueError("ambiguous guard "+anchor)
            mutant.write_text(text.replace(anchor,f"{phase}: if(1)"))
            check(mutant,"ignore_"+phase.lower(),False)
    print("W19_FORMAL_PASS depth=12 assertions=10 cover=7 killed=2 pyosys="+importlib.metadata.version("pyosys"))


if __name__=="__main__":
    if len(sys.argv)==3 and sys.argv[1]=="solve":
        solve(sys.argv[2])
    else:
        main()
