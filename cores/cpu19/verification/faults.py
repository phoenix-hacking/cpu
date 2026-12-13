"""Isolate four real source edits and check the first fatal against a passing control."""
from pathlib import Path
import shutil
import subprocess
import tempfile

FAULTS = {
    "double_refund": ("link", "3'(refund_o[c])-3'(send)", "(3'(refund_o[c])<<1)-3'(send)", "N19_CREDIT_RETURN"),
    "tail_stuck": ("switch", "lock_o[chosen]<=replace_o[chosen];", "lock_o[chosen]<=1;", "N19_TAIL"),
    "west_as_east": ("pkg", "dest[1:0]<here[1:0] ? 0 : 1", "dest[1:0]<here[1:0] ? 1 : 0", "N19_ROUTE"),
    "merged_reply": ("pkg", "READ,WRITE,WALK: return 0;", "READ,WRITE,WALK,GRANT: return 0;", "N19_PROGRESS")
}


def run_faults(verilator, jobs):
    result = {}
    sources = Path("unit.f").read_text().splitlines()
    for i,(name,(module,old,new,signature)) in enumerate(FAULTS.items(),1):
        cmd = ["obj_dir/unit/sim",f"+FAULT={i}"]
        control = subprocess.check_output(cmd,timeout=30,text=True).splitlines()
        if f"N19_UNIT_PASS fault={i}" not in control:
            raise ValueError("control failed")
        with tempfile.TemporaryDirectory(dir="obj_dir") as tmp:
            for p in sources:
                dst = Path(tmp)/p
                dst.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(p,dst)
            rtl = Path(tmp)/f"rtl/cpu19_{module}.sv"
            content = rtl.read_text()
            if content.count(old)!=1:
                raise ValueError("ambiguous fault "+name)
            rtl.write_text(content.replace(old,new))
            compile_run = subprocess.run([verilator,"--binary","--timing","--assert","--unroll-count","4",
                "-j",str(jobs),"-MAKEFLAGS","OPT_FAST=-O0 OPT_SLOW=-O0","--output-groups","12",
                "--top-module","cpu19_unit_tb",*sources,"-o","sim"],cwd=tmp,timeout=300,text=True,
                stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            if compile_run.returncode:
                raise ValueError(compile_run.stdout[-1400:])
            sim = subprocess.run(["obj_dir/sim",cmd[-1]],cwd=tmp,text=True,timeout=30,
                                 stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            lines = sim.stdout.splitlines()
            fatal = next((s for s in lines if "%Fatal" in s),"")
            if not sim.returncode or not fatal.endswith(": "+signature) or lines[0]!=control[0]:
                raise ValueError(f"{name} incorrect outcome: {lines[:5]}")
            result[name] = [control[0],f"N19_UNIT_PASS fault={i}",fatal]
            print(name,fatal,flush=True)
    return result
