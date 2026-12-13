"""Build independent, disposable RTL edits. Only the designated diagnostic counts."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

EDITS = {
    "rcd": ("timing_guard", "4'(RCD-1)", "4'(RCD-2)", "C21_TIMING_TRCD"),
    "refresh": ("timing_guard", "maintenance_o[r]=elapsed[r]", "maintenance_o[r]=1'b0 && elapsed[r]", "C21_TIMING_DEADLINE"),
    "identity": ("rwq", "rsp_o=q_o[held].rsp;", "rsp_o=q_o[held].rsp; rsp_o.key.epoch[15]=~rsp_o.key.epoch[15];", "C21_RESPONSE_KEY"),
    "age": ("cmd_sched", "urgent_o=cfg_i.bounded", "urgent_o=1'b0 && cfg_i.bounded", "C21_AGE_LIMIT"),
}


def mutants(verilator, jobs):
    records = {}
    for name, (block, old, new, diagnostic) in EDITS.items():
        with tempfile.TemporaryDirectory(dir="obj_dir", prefix="mutant-") as temp:
            base = Path(temp)
            for src in ["fast.f", "Makefile", "verification/hierarchy.mk", *Path("fast.f").read_text().split()]:
                (base / src).parent.mkdir(exist_ok=True, parents=True)
                shutil.copyfile(src, base / src)
            path = base / "rtl" / f"cpu21_{block}.sv"
            text = path.read_text()
            if text.count(old) != 1:
                raise SystemExit(f"{name} mutation site changed")
            path.write_text(text.replace(old, new))
            cmd = ["make", "--no-print-directory", "obj_dir/fast/sim", f"VERILATOR={verilator}", f"JOBS={jobs}"]
            build = subprocess.run(cmd, cwd=base, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if build.returncode:
                raise SystemExit(build.stdout[-2300:])
            result = subprocess.run(["obj_dir/fast/sim", "+MODE=1", "+SEED=21"], cwd=base,
                                    text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
            first = next((s for s in result.stdout.splitlines() if "%Fatal:" in s), "")
            if result.returncode == 0 or diagnostic not in first.split() or "C21_PASS" in result.stdout:
                raise SystemExit(f"{name} did not produce {diagnostic}: {result.stdout[-900:]}")
            print(f"C21_MUTANT {name} rejected by {diagnostic}", flush=True)
            records[name] = first
    return records


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    mutants(args.verilator, args.jobs)
