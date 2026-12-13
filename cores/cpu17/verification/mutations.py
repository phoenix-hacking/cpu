"""Compile individual RTL defects in disposable trees and require the specific assertion."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

MUTANTS = {
    "hart": ("cpu17_execution.sv", "target_q<=grant[1];", "target_q<=grant[0];",
             "CPU17_RESULT_IDENTITY", "completion"),
    "release": ("cpu17_execution.sv", "if (drain) begin\n            reserved_o[h][p]<=0;",
                "if (drain) begin\n            reserved_o[h][p]<=1;", "CPU17_CONSERVATION", "completion"),
    "fetch": ("cpu17_fetch.sv", "if (|owed_q) grant_o=owed_q;", "if (|owed_q) grant_o=2'b01;",
              "CPU17_BOUNDED_SERVICE", "frontend"),
}


def run_mutations(verilator, jobs):
    sim = "obj_dir/service/sim"
    failures = {}
    for name, (src, match, fault, marker, location) in MUTANTS.items():
        with tempfile.TemporaryDirectory(dir="obj_dir") as tmp:
            work = Path(tmp)
            for item in ["Makefile", "rtl.f", "tb/cpu17_service_tb.sv", *Path("rtl.f").read_text().splitlines()]:
                (work / item).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(item, work / item)
            target = work / "rtl" / src
            original = target.read_text()
            if original.count(match) != 1:
                raise ValueError(f"{name} fault location moved")
            target.write_text(original.replace(match, fault))
            build = subprocess.run(["make", sim, f"VERILATOR={verilator}", f"JOBS={jobs}"],
                                   cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if build.returncode:
                raise RuntimeError(build.stdout[-2000:])
            trial = subprocess.run([sim, "+SEED=17"], cwd=work, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True, timeout=60)
            first = next((line for line in trial.stdout.splitlines() if "%Fatal:" in line), "")
            if (not trial.returncode or not re.search(rf": {marker}$", first)
                    or "CPU17_SERVICE_PASS" in trial.stdout or location not in first):
                raise ValueError(f"unexpected mutant outcome {name}: {trial.stdout[-700:]}")
            failures[name] = first
            print(f"CPU17_MUTANT {name} seed=17 {first}", flush=True)
    return failures
