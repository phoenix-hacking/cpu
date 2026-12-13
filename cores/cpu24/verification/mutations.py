"""Compile five one-line RTL mutations and require the intended SV diagnostic."""
from pathlib import Path
import os
import subprocess
import tempfile

control = ['rtl/cpu24_'+n+'.sv' for n in ('pkg','cap_rom','migration','power')]
matrix = Path('matrix.f').read_text().splitlines()
cases = [
    ('migration', 'p.vlen==need.vlen', "1'b1", 'CAPABILITY'),
    ('power', '|busy_i', 'busy_i[0]', 'QUIESCENCE'),
    ('matrix', '+$signed(operands[i])*', '+1+$signed(operands[i])*', 'NUMERIC'),
    ('matrix', 'abort_i && (active || pop)', 'abort_i && active', 'TERMINAL'),
    ('matrix', 'assign complete_o=state==REPORT;', 'assign complete_o=state==REPORT || state==WRITE_WAIT;', 'VISIBILITY')
]
def run(name, old, new, marker):
    src = Path('rtl/cpu24_'+name+'.sv')
    text = src.read_text()
    assert old in text and new!=old
    bench = 'cpu24_matrix_tb' if name=='matrix' else 'cpu24_control_tb'
    files = matrix if name=='matrix' else control
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        changed = folder / src.name
        changed.write_text(text.replace(old,new))
        rtl = [str(changed) if f==str(src) else f for f in files]
        flags = ['--binary','--assert','--timing','--replication-limit','16384',
                 '-j',os.getenv('JOBS','2'),'-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0',
                 '--Mdir',str(folder/'out'),'-o','sim','--top-module',bench]
        subprocess.run([os.getenv('VERILATOR','verilator'),*flags,*rtl,'tb/'+bench+'.sv'],
                       stdout=subprocess.DEVNULL,check=True)
        p=subprocess.run([folder/'out/sim'],stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT,text=True,timeout=90)
        if not p.returncode or not any(marker in s and 'Fatal' in s for s in p.stdout.splitlines()):
            raise RuntimeError(p.stdout[-1200:])
        print('MUTANT_CAUGHT',marker,flush=True)
if __name__=='__main__':
    for case in cases:
        run(*case)
