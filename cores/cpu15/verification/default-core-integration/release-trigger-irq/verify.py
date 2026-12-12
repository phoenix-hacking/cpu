import json
from pathlib import Path
import re
import sys


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def rows(log, prefix):
    return [dict((k, int(v)) for k, v in re.findall(r'(\w+)=(\d+)', line))
            for line in re.findall(r'^'+prefix+r' (.+)$', log, re.M)]


def check(path, width, seed):
    name=f'{width}-{seed}'
    require((path/f'{name}.exit').read_text().strip()=='0',f'{name}: failed simulation')
    log=(path/f'{name}.log').read_text()
    require('%Fatal' not in log and '%Error' not in log,f'{name}: simulator error')
    require(rows(log,'CPU15_TRIGGER_BEGIN')==[dict(seed=seed,width=width)],f'{name}: wrong profile')
    cases=rows(log,'CPU15_TRIGGER_CASE')
    matrix=rows(log,'CPU15_TRIGGER_MATRIX')
    irq=rows(log,'CPU15_TRIGGER_IRQ')
    expect=list(range(8,16))
    require([x['case'] for x in cases]==expect and [x['case'] for x in matrix]==expect and
            [x['matrix_case'] for x in irq]==expect,f'{name}: incomplete or ambiguous stimulus')
    for i,(case,m,t) in enumerate(zip(cases,matrix,irq)):
        target,mode=i%4+1,i//4
        physical=t['trigger_physical']
        require(0<t['irq_raise']==m['physical_cycle']==physical<=t['restore']<t['irq_taken'],
                f'{name}: interrupt and trigger timing disagree at target {target}')
        require(m['target']==m['physical_state']==target and m['mode']==mode,
                f'{name}: wrong physical return state')
        require(not mode or physical>=m['wait_start']+8,f'{name}: missing delayed provider hold')
        expected=(0,0) if target==4 else (physical+1,3 if target==2 else target)
        require((m['notification_cycle'],m['notification_state'])==expected,
                f'{name}: incorrect registered-notification state or suppression')
        require(case['records']==70 and case['stores']==11 and case['entries']==case['restores']==1,
                f'{name}: wrong architectural product')
    totals=rows(log,'CPU15_TRIGGER_IRQ_PASS')
    expected=dict(cases=8,width=width,seed=seed,architectural_records=560,coherent_stores=88)
    require(len(totals)==1 and all(totals[0].get(k)==v for k,v in expected.items()),
            f'{name}: missing or wrong summary')
    return {'width':width,'seed':seed,'matrix':matrix,'interrupt_edges':irq,'totals':totals[0]}


if __name__=='__main__':
    out=Path(sys.argv[1])
    print(json.dumps({'scope':'Exact release candidate CPU15 short and delayed timer/trigger overlaps; no warm reset',
                      'runs':[check(out,width,seed) for width in (4,6) for seed in (1,42)]},indent=2))
