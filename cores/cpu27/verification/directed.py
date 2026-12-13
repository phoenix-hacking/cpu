"""Require the assigned monitor, rather than any simulator failure."""
from pathlib import Path
import subprocess

for hart in range(2):
    sim = Path(f'obj_dir/cases{hart}/sim')
    for depth in (16, 192, 256):
        args = [sim, f'+DEPTH={depth}']
        result = subprocess.check_output(args, text=True, timeout=90)
        assert f'CASES_PASS hart={hart} depth={depth}' in result
        print(result.split('- tb/')[0].strip(), flush=True)
        for i, monitor in enumerate(('WAKE', 'LIFETIME', 'AGE', 'GENERATION'), 1):
            run = subprocess.run([*args, f'+MUT={i}'], capture_output=True, text=True, timeout=90)
            if not run.returncode or 'MON_'+monitor not in run.stdout+run.stderr:
                raise SystemExit(f'wrong failure {i}: {run.stdout} {run.stderr}')
            print(f'KILL hart={hart} depth={depth} monitor={monitor}', flush=True)
