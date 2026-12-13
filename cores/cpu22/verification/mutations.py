"""Recompile temporary RTL with four independently selectable faults."""
import json
import os
from pathlib import Path
import resource
import subprocess
import sys
import tempfile

faults = [
    ('global_dir', 'domains[slot] | (4\'d1<<job.src)',
     'domains[slot] | ($test$plusargs("LOST") ? 4\'d0 : (4\'d1<<job.src))',
     'LOST', ['DOMAIN_CONSERVATION','ORACLE_DOMAIN']),
    ('local_dir', "active && debt=='0 && return_i",
     'active && (debt==0 || $test$plusargs("EARLY")) && return_i',
     'EARLY', ['ORACLE_EARLY_ACK']),
    ('numa', "launched[d].home=2'(d);",
     "launched[d].home=2'(d) ^ 2'($test$plusargs(\"ROUTE\"));",
     'ROUTE', ['ORACLE_HOME']),
    ('migrate', 'if(shoot_o==0) state<=COMMIT;',
     'if(shoot_o==0 || $test$plusargs("SKIP")) state<=COMMIT;',
     'SKIP', ['EARLY_SHOOTDOWN','LOST_SHOOTDOWN','ORACLE_SHOOTDOWN'])
]

def run(tiles):
    with tempfile.TemporaryDirectory(dir='obj_dir') as build:
        out = Path(build)
        files = Path("unit.f").read_text().splitlines()
        for name, old, new, _, _ in faults:
            src = Path(f'rtl/cpu22_{name}.sv')
            if src.read_text().count(old) != 1:
                raise ValueError('Edit no longer unique ' + name)
            copy = out/src.name
            copy.write_text(src.read_text().replace(old, new))
            files[files.index(str(src))] = str(copy)
        cmd = [os.getenv("VERILATOR","verilator"), "--binary", "--timing", "--assert",
               "--unroll-count", "4", "-j", os.getenv('JOBS','2'), "-MAKEFLAGS", "OPT_FAST=-O0 OPT_SLOW=-O0",
               "--top-module", "cpu22_tb", f"-GT={tiles}", "--Mdir", str(out), "-o", "sim",
               *files, "tb/cpu21_history.sv", "tb/cpu22_tb.sv"]
        subprocess.run(cmd, check=True)
        for _, _, _, flag, expected in faults:
            test = subprocess.run([out/"sim","+SEED=22","+"+flag],timeout=90,text=True,
                                  stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            fatal = next((s for s in test.stdout.splitlines() if '%Fatal:' in s),'')
            if test.returncode == 0 or not any(reason in fatal for reason in expected):
                raise ValueError(f'{tiles} {flag} unexpected failure\n{test.stdout[-800:]}')
            print(f'MUTANT tiles={tiles} fault={flag} {fatal}',flush=True)

if __name__=="__main__":
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    Path('obj_dir').mkdir(exist_ok=True)
    for tiles in (8,64):
        run(tiles)
