"""Run one real RTL edit per disposable directory and check its first failure."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

MUTANTS = {
    "rrip": ("rrip", "2'd3-oldest", "2'd2-oldest", "A20_RRIP"),
    "signature": ("ship", "origin_i.signature[2:0]", "signature_i[2:0]", "A20_SHIP"),
    "late": ("prefetch", "feedback_o.late=|late", "feedback_o.late=1'b0", "A20_FEEDBACK"),
    "reserve": ("core", "grant_o=busy ?", "grant_o=busy && !(&pending_o) ?", "A20_RESERVATION"),
    "revoke": ("prefetch", "!cfg_i.normal[slot[i].domain][slot[i].tag]", "1'b0", "A20_FEEDBACK"),
}


def trials(verilator, jobs):
    results = {}
    for name, (block, original, changed, checker) in MUTANTS.items():
        tier = "unit" if name == "rrip" else "fast"
        top = "cpu20_policy_tb" if tier == "unit" else "cpu20_tb"
        sources = Path(tier + ".f").read_text().splitlines()
        with tempfile.TemporaryDirectory(prefix="cpu20-") as tmp:
            root = Path(tmp)
            for src in sources:
                (root / src).parent.mkdir(exist_ok=True, parents=True)
                shutil.copyfile(src, root / src)
            path = root / f"rtl/cpu20_{block}.sv"
            text = path.read_text()
            if text.count(original) != 1:
                raise ValueError(f"ambiguous mutation {name}")
            path.write_text(text.replace(original, changed))
            build = subprocess.run([verilator, "--binary", "--timing", "--assert", "-j", str(jobs),
                                    "-MAKEFLAGS", "OPT_FAST=-O0 OPT_SLOW=-O0",
                                    "--output-split", "0", "--top-module", top, *sources, "-o", "sim"],
                                   cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if build.returncode:
                raise RuntimeError(build.stdout[-1600:])
            proc = subprocess.run(["obj_dir/sim", "+WAVE=2", "+SEED=20"], cwd=root, text=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
            failure = next((s for s in proc.stdout.splitlines() if "%Fatal:" in s), "")
            if proc.returncode == 0 or not re.search(r": " + checker + r"\b", failure):
                raise ValueError(f"{name}: unexpected outcome {proc.stdout[-600:]}")
            results[name] = failure
            print("A20_MUTANT", name, failure, flush=True)
    return results
