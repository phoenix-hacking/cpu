"""Each defect must build and the designated oracle must fail at runtime."""
from pathlib import Path
import os
import subprocess
import tempfile

RTL = Path("rtl/cpu25_d2d_link.sv")
MUTANTS = [
    ("duplicate", "good && rx.number==expected &&", "good && rx.number<=expected &&", "EXACT_ID"),
    ("release", "head<=ack_rx.next_id;attempts", "head<=ack_rx.next_id+1;attempts", "REPLAY_CONSERVATION"),
    ("generation", "rx_v && rx.epoch==epoch &&", "rx_v &&", "EXACT_ID"),
    ("containment", "expire && attempts>=RETRIES", "expire && attempts>RETRIES", "TERMINAL"),
]


def run():
    packages = [p for p in Path("unit.f").read_text().splitlines() if p.endswith("_pkg.sv")]
    for name, old, new, expected in MUTANTS:
        source = RTL.read_text()
        if source.count(old) != 1:
            raise ValueError("ambiguous mutation "+name)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/RTL.name
            path.write_text(source.replace(old,new))
            out = Path(tmp)/'build'
            cmd = [os.environ.get("VERILATOR","verilator"),"--binary","--assert","--timing",
                   "-j","1","-MAKEFLAGS","OPT_FAST=-O0 OPT_SLOW=-O0",*packages,
                   "rtl/cpu25_sideband_mgr.sv",str(path),"tb/cpu25_link_tb.sv",
                   "--top-module","cpu25_link_tb","--Mdir",str(out),"-o","sim"]
            build = subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
            if build.returncode:
                raise RuntimeError(build.stdout[-1600:])
            result = subprocess.run([out/"sim"],text=True,stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT,timeout=30)
            if not result.returncode or expected not in result.stdout or 'LINK_PASS' in result.stdout:
                raise RuntimeError(name+': '+result.stdout[-800:])
            print(f'CELL V012.{name}')
            print(f'MUTATION_PASS defect={name} checker={expected}',flush=True)


if __name__=="__main__":
    run()
