"""Run the same SV command and memory schedules on every implementation."""
import os
from pathlib import Path
import re
import subprocess

seeds = (1, 42)
for vlen in (128, 256):
    reference = {}
    for lanes in (1, 2, 4):
        subprocess.run([os.environ.get("MAKE", "make"), "test", f"VLEN={vlen}",
                        f"LANES={lanes}", "SEEDS=1 42"], check=True)
        for seed in seeds:
            path = Path(f"obj_dir/{vlen}-{lanes}/fast/seed-{seed}.log")
            entries = [dict(re.findall(r"(\w+)=(\w+)", line)) for line in
                       path.read_text().splitlines() if line.startswith("CPU16_CHECKED ")]
            if len(entries) != 1:
                raise SystemExit(f"{path} needs a single checked summary")
            metrics = entries[0]
            cycles = int(metrics.pop("cycles"))
            if lanes == 1:
                reference[seed] = (metrics, cycles)
            elif reference[seed][0] != metrics or cycles >= reference[seed][1]:
                raise SystemExit(f"{path} differs from the single-lane reference")
            print(f"CPU16_COMPARE vlen={vlen} lanes={lanes} seed={seed} "
                  f"cycles={cycles} digest={metrics['digest']}", flush=True)
print("CPU16_MATRIX_PASS configurations=6 runs=12")
