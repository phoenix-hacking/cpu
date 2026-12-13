"""Compile one reversible RTL change per run and match the intended failure."""
import os
import resource
import shutil
import subprocess as sp
from pathlib import Path
from tempfile import TemporaryDirectory

resource.setrlimit(resource.RLIMIT_CORE,(0,0))
cases=[
    ('decode','memory','ecc_pkg','r.data[n]=~c[n]','r.data[n]=c[n]','ECC_ORACLE'),
    ('version','memory','scrubber','change_i && changed_i==index_o',"1'b0",'STALE_SCRUB'),
    ('propagate','memory','ecc_sram_wrap','poisoned || checked.ue','checked.ue','ECC_LEDGER'),
    ('authorize','service','secure_debug','debug_i.auth && same','same','DEBUG_POLICY'),
]
for name,suite,unit,old,new,detector in cases:
    path=Path('rtl')/f'cpu26_{unit}.sv'
    code=path.read_text()
    assert code.count(old)==1
    top='cpu26_memory_tb' if suite=='memory' else 'cpu26_tb'
    with TemporaryDirectory(dir='obj_dir') as d:
        out=Path(d)
        mutated=out/path.name
        mutated.write_text(code.replace(old,new))
        files=[str(mutated) if x==str(path) else x for x in Path('ras.f').read_text().split()]
        # Same Verilator runtime as the green control. Recompile all DUT and TB objects.
        for o in (Path('obj_dir')/suite).glob('verilated*.o'):
            shutil.copy2(o,out/o.name)
        run=[os.getenv('VERILATOR','verilator'),'--binary','--assert','--timing',
             '-j','1','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0',*files,'tb/'+top+'.sv',
             '--top',top,'--Mdir',d,'-o','sim']
        p=sp.run(run,stdout=sp.PIPE,stderr=sp.STDOUT,text=True)
        if p.returncode:raise RuntimeError(p.stdout[-2500:])
        p=sp.run([out/'sim'],stdout=sp.PIPE,stderr=sp.STDOUT,text=True,timeout=60)
        if p.returncode==0 or detector not in p.stdout:raise RuntimeError(p.stdout[-1500:])
        print(f'MUTANT_CAUGHT {name} checker={detector}',flush=True)
