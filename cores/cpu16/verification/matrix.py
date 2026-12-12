"""Compare the same checked SV command stream across datapath geometries."""
import os
from pathlib import Path
import re
import subprocess

seeds = (1, 42)
for vlen in (128, 256):
    reference = {}
    cycles = {}
    shapes = [(1, 2), (2, 2), (4, 2)]
    if vlen == 256:
        shapes.extend([(4, 1), (4, 4)])
    for lanes, banks in shapes:
        subprocess.run([os.environ.get("MAKE", "make"), "test", f"VLEN={vlen}",
                        f"LANES={lanes}", f"WRITE_BANKS={banks}", "SEEDS=1 42"], check=True)
        suffix = "" if banks == 2 else f"-b{banks}"
        for seed in seeds:
            path = Path(f"obj_dir/{vlen}-{lanes}{suffix}/fast/seed-{seed}.log")
            entries = [dict(re.findall(r"(\w+)=(\w+)", line)) for line in
                       path.read_text().splitlines() if line.startswith("CPU16_CHECKED ")]
            if len(entries) != 1:
                raise SystemExit(f"{path} needs a single checked summary")
            metrics = entries[0]
            elapsed = int(metrics.pop("cycles"))
            cycles[seed, lanes, banks] = elapsed
            if reference.setdefault(seed, metrics) != metrics:
                raise SystemExit(f"{path} differs from the single-lane reference")
            print(f"CPU16_COMPARE vlen={vlen} lanes={lanes} banks={banks} seed={seed} "
                  f"cycles={elapsed} digest={metrics['digest']}", flush=True)
    for seed in seeds:
        if not cycles[seed, 1, 2] > cycles[seed, 2, 2] > cycles[seed, 4, 2]:
            raise SystemExit("No measured lane scaling")
        if vlen == 256 and not cycles[seed, 4, 1] > cycles[seed, 4, 2] > cycles[seed, 4, 4]:
            raise SystemExit("No measured write-bank conflicts")
print("CPU16_MATRIX_PASS configurations=8 runs=16")
