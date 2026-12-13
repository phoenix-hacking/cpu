"""Compile one intentional defect at a time. Require its specific assertion."""
from pathlib import Path
import os
import subprocess
import tempfile
import resource
import shutil

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
cases = [
    ('intersection', 'mmu', 'rtl/cpu23_gstage_mmu.sv',
     'leaf && !allowed', 'leaf && !allowed && !g_walk', 'permission expected='),
    ('vmid', 'mmu', 'rtl/cpu23_nested_tlb.sv',
     'key=request;', 'key=request; key.hgatp[57:44]=0;', 'translation got='),
    ('completion', 'io', 'rtl/cpu23_iommu.sv',
     'else if(completion) state<=COMPLETE;', 'else if(completion) advance();', 'completion ordering'),
    ('ral', 'io', 'tb/cpu23_io_tb.sv',
     "wr(76,'h203);expect_reg(76,'h10003)", "wr(76,'h203);expect_reg(76,'h10203)", 'RAL offset=76'),
]

def run():
    for name, suite, file, original, defect, marker in cases:
        top=f'cpu23_{suite}_tb'
        sources=Path(f'{suite}.f').read_text().split()+[f'tb/{top}.sv']
        with tempfile.TemporaryDirectory() as tmp:
            for src in sources + (['tb/io_races.svh'] if suite == 'io' else []):
                dst=Path(tmp,src)
                dst.parent.mkdir(exist_ok=True)
                shutil.copyfile(src,dst)
            target=Path(tmp,file)
            contents=target.read_text()
            if contents.count(original)!=1:
                raise ValueError('mutation anchor changed: '+name)
            target.write_text(contents.replace(original,defect))
            subprocess.run([shutil.which(os.environ.get('VERILATOR','verilator')), '--binary',
                            '--assert','--timing','--output-groups','1','-j','1','--top-module',top,
                            *sources,'-o','sim'],cwd=tmp,stdout=subprocess.DEVNULL,check=True)
            proc=subprocess.run(['obj_dir/sim','+SEED=23'],cwd=tmp,stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,text=True,timeout=60)
            if not proc.returncode or marker not in proc.stdout or 'Fatal' not in proc.stdout:
                raise RuntimeError(f'{name} did not trip its checker: {proc.stdout[-400:]}')
            print(f'MUTANT_REJECTED {name} checker={marker}',flush=True)
if __name__=='__main__':
    run()
