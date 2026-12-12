"""Audit CPU15 recovery, ownership and Linux checkpoint evidence."""
import argparse
import hashlib
import itertools
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from copy import deepcopy

import coincidence
import kernel
import prove

G=Path(__file__).resolve().parent
CPU=G.parents[1]
ROOT=CPU.parents[1]
OUT=CPU/'obj_dir/graduation'
P=CPU/'verification/linux/platform'
RECORD=G/'results.json'
RAW=G/'observations.json'
EVENTS=['branch','replay','fault','pending_irq','physical_return']


def require(ok,message):
    if not ok:
        raise ValueError(message)


def read(path):
    return json.loads(path.read_text())


def sources():
    files=[CPU/n for n in (CPU/'rtl.f').read_text().splitlines()]
    files+=[CPU/'rtl.f',CPU/'verification/final/priority.py',G/'linux.json',RAW,
            CPU/'verification/transport/results.json',CPU/'verification/standalone/rob.py']
    files+=[CPU/'rtl'/f'cpu06_{name}.sv' for name in ('pkg','l1','fabric')]
    files+=[CPU/'verification/harts'/f'cpu15_{name}.sv' for name in ('hart','smp')]
    files+=[P/f'cpu15_boot_{name}.sv' for name in ('soc','timer','timer_route','uart','plic','console_irq')]
    files+=[P/'epoch/cpu15_boot_epoch_barrier.sv',P/'cpu15-boot.dts']
    files+=[P/'linux-smp'/n for n in ('reproduce-linux-smp.sh','linux-smp.full.config','smp-init.S')]
    files+=[x for x in (P/'opensbi-cpu15').rglob('*') if x.is_file()]
    files+=[x for x in G.iterdir() if x.suffix in ('.sv','.py','.cpp','.sh') and x.name!='inherited.py']
    return {p.relative_to(ROOT).as_posix():kernel.sha(p) for p in sorted(set(files))}


def collect():
    version=subprocess.check_output(['verilator','--version'],text=True).strip()
    require(version.startswith('Verilator 5.054 '),'tool version')
    data={'verilator':version,'z3':subprocess.check_output(['z3','-version'],text=True).strip(),
          'solver':prove.check(),'fragment':hashlib.sha256(coincidence.extract().encode()).hexdigest()}
    for name in ('tokens-4','tokens-6','coincidence','rearm'):
        folder=OUT/name
        log=(folder/'run.log').read_text()
        require(version.split(' rev')[0] in (folder/'build.log').read_text(),'build provenance')
        if name in ('coincidence','rearm'):
            data[name+'-rc']=int((folder/'rc').read_text())
            projected=coincidence.extract()
            if name=='rearm':
                projected=projected.replace('ra_trigger_q<=ra_active&&!ra_restore&&','ra_trigger_q<=')
            require((folder/'coincident.svh').read_text()==projected,'different recovery logic')
        data[name]=log
    return data


def summarize(data,linux):
    require(data['verilator'].startswith('Verilator 5.054 ') and '4.15.4' in data['z3'],'tool versions')
    require(data['fragment']==hashlib.sha256(coincidence.extract().encode()).hexdigest(),'extraction changed')
    for name in ('tokens-4','tokens-6','coincidence'):
        text=data[name]
        require(text.count('$finish at')==1 and '%Fatal' not in text and '%Error' not in text,'incomplete '+name)
    require(data['coincidence-rc']==0 and data['coincidence'].splitlines()[0]==
            'CPU15_COINCIDENCE_PASS cases=73920 pairs=10 five_way=6720 placements=3360 heads=2 identities=1182720 trigger_irq=64 matched=4',
            'coincidence matrix')
    require(data['rearm-rc']!=0 and data['rearm'].count('%Fatal:')==1 and
            re.search(r'%Fatal:.*CPU15_LATE_REARM',data['rearm']) and '_PASS' not in data['rearm'],'negative control')
    cells={}
    for label in ['.'.join(pair) for pair in itertools.combinations(EVENTS,2)]+['all_five']:
        for head in (0,15):
            cells[f'V008.head{head}.{label}']=3360
    cells['V008.trigger_irq_qualification']=64
    for w in (4,6):
        m=re.fullmatch(rf'CPU15_TOKEN_PASS width={w} start=([a-f0-9]+) frozen=([a-f0-9]+) drained=(\d+) restarted=(\d+) stale=1 epoch=1',
                       data['tokens-'+str(w)].splitlines()[0])
        require(m,'token log')
        start,end,drained,restarted=m.groups()
        require(int(start,16)==2**64-1-w and 1<=int(drained)<=w and int(start,16)+int(drained)==int(end,16)
                and int(restarted)>=16,'dispatch arithmetic')
        cells[f'V009.w{w}.drained']=int(drained)
        cells[f'V009.w{w}.restarted']=int(restarted)
        cells[f'V009.w{w}.late_response']=1
    for name,(head,queries) in [('width4',prove.token(4)),('width6',prove.token(6)),('events',prove.events())]:
        for label in queries:
            key=name+'/'+label
            require(data['solver'][key]==('sat' if label.startswith('witness-') else 'unsat'),key)
    checkpoint=kernel.check(linux)
    cells['G001.linked_instructions']=checkpoint['linked']
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run([sys.executable,G/'board.py',folder],check=True)
        for name,digest in linux['files'].items():
            if name.startswith('board/') and name.endswith('.sv'):
                require(kernel.sha(Path(folder)/Path(name).name)==digest,'changed platform')
    return dict(status='pass',cpu=15,source_hashes=sources(),defined=len(cells),cells=cells,unhit=[],
                checkpoint=checkpoint,solver=data['solver'],negative='CPU15_LATE_REARM',
                scope='Recovery request cutpoints, full-core token exhaustion and Linux Sv39 checkpoint. No userspace claim.')


def corruptions(data,linux):
    changes=[('tokens-4','stale=1','stale=0'),('tokens-6','epoch=1','epoch=0'),
             ('coincidence','73920','73919'),('rearm','CPU15_LATE_REARM','UNRELATED_FAILURE')]
    for field,old,new in changes:
        bad=deepcopy(data)
        bad[field]=bad[field].replace(old,new)
        try:
            summarize(bad,linux)
        except ValueError:
            continue
        raise ValueError('accepted corrupted '+field)
    for field in ('elf_bytes','bytes','offset'):
        bad=deepcopy(linux)
        bad['linked'][7][field]='bad'
        try:
            kernel.check(bad)
        except (ValueError,TypeError):
            continue
        raise ValueError('accepted corrupted '+field)


if __name__=='__main__':
    os.chdir(CPU)
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--record',action='store_true')
    parser.add_argument('--solve',action='store_true')
    args=parser.parse_args()
    if args.record:
        RAW.write_text(json.dumps(collect(),sort_keys=True,indent=2)+'\n')
    data=read(RAW)
    linux=read(G/'linux.json')
    result=summarize(data,linux)
    if args.solve:
        require(data['solver']==prove.check(),'solver replay')
    corruptions(data,linux)
    if args.record:
        RECORD.write_text(json.dumps(result,sort_keys=True,indent=2)+'\n')
    require(read(RECORD)==result,'stale evidence')
    print(f"CPU15 recovery, token drain and kernel verified. {len(result['solver'])} queries, {len(result['cells'])} cells, 7 corruptions rejected.")
