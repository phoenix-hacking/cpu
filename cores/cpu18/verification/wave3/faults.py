"""Run one isolated fault per build against the protocol scoreboard."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

DEFECTS = {
    "destroy_dirty": ("directory", "if(!rst_ni) begin", "if(!rst_ni || rotate_i) begin", "W18_RETAIN"),
    "accept_stale": ("dir_mshr", "replay_i.key!=work_o.key",
                     "replay_i.key.generation!=work_o.key.generation", "W18_STALE"),
    "sc_survives": ("core", "if(!rst_ni || rotate) begin", "if(!rst_ni) begin", "W18_RESET_SC"),
    "bad_add": ("pkg", "0:x=a+b;", "0:x=a-b;", "W18_VALUE"),
}


def negatives(verilator, jobs):
    sources = [p for p in Path("rtl.f").read_text().splitlines() if p.startswith('rtl/cpu18_')
               and not p.endswith(('_system.sv', '_tile.sv', '_processor.sv'))]
    sources.append('verification/wave3/cpu18_protocol_tb.sv')
    results = {}
    for name, (module, old, new, signature) in DEFECTS.items():
        with tempfile.TemporaryDirectory(dir='obj_dir') as d:
            for src in sources:
                dst = Path(d)/src
                dst.parent.mkdir(exist_ok=True, parents=True)
                shutil.copyfile(src, dst)
            target = Path(d)/f'rtl/cpu18_{module}.sv'
            body = target.read_text()
            if body.count(old) != 1:
                raise ValueError(name)
            target.write_text(body.replace(old, new))
            build = subprocess.run([verilator,'--binary','--timing','--assert','-j',str(jobs),
                                    '--unroll-count','4','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0',
                                    '--output-groups','24','--top-module','cpu18_protocol_tb',
                                    *sources,'-o','sim'], cwd=d, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True)
            if build.returncode:
                raise RuntimeError(build.stdout[-1000:])
            trial = subprocess.run(['obj_dir/sim'], cwd=d, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True, timeout=90)
            first = next((s for s in trial.stdout.splitlines() if '%Fatal:' in s), '')
            if not trial.returncode or not re.search(r': '+signature+r'\b', first):
                raise ValueError(f'{name} expected {signature}, got {trial.stdout[-550:]}')
            results[name] = first
            print('W18_NEGATIVE', name, first, flush=True)
    return results
