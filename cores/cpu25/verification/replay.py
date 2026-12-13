"""Re-execute all measured jobs and compare the new observations with the archive."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from report import HERE, ROOT, RESULT, CONFIGS, audit, build, capture, require, sources


def main():
    os.chdir(HERE)
    audit()
    before = sources()
    out = HERE / 'obj_dir'
    out.mkdir(exist_ok=True)
    guest = Path(os.environ.get('GUEST_DIR') or out/'guest/build').resolve()
    if not (guest/'cpu22.hex').is_file():
        subprocess.run(['make','guest'],check=True)
    with tempfile.TemporaryDirectory(dir=out) as staging:
        logs = Path(staging)

        def run(name, *args):
            print('Replaying', name, flush=True)
            path = logs/(name+'.log')
            with path.open('w') as f:
                job = subprocess.run(args,stdout=f,stderr=subprocess.STDOUT)
            if job.returncode:
                raise RuntimeError(path.read_text()[-3000:])

        run('hardware','make','-C',str(ROOT),'hardware-check','CPU=25')
        for cfg in CONFIGS:
            sim = 'obj_dir/n'+cfg+'/sim'
            subprocess.run(['make',sim],check=True)
            run('test'+cfg,sim,'+SEED=25')
        for name,goal in [('images','images'),('proof','formal'),('old','inherit'),
                          ('uvm3','uvm'),('mutations','rtl-mutation'),('litmus','litmus'),
                          ('ref','scale'),('move','migrate'),('cdc','cdc'),('link','link'),
                          ('recovery','recovery'),('package','package'),('device','device'),('pressure','pressure')]:
            run(name,'make',goal)
        shutil.copyfile(out/'uvm.dat', logs/'uvm.dat')
        subprocess.run(['make','obj_dir/s4/sim'],check=True)
        for n in ['0','7']:
            run('q'+n,sys.executable,'kernel/run.py',str(guest),n)
        live = build(capture(logs))
        require(before==sources(),'source changed during execution')
        saved = json.loads(RESULT.read_text())
        require(live['cells']==saved['cells'],'functional coverage changed')
        for name in live['transcripts']:
            require(live['transcripts'][name]==saved['transcripts'][name],name+' observations changed')
    print('PASS CPU25 live replay matches archived measurements')


if __name__=='__main__':
    main()
