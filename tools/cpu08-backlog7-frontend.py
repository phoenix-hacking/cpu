#!/usr/bin/env python3
"""Execute and recheck actual CPU8 full decoded-FIFO recovery and stale fetches."""
from __future__ import annotations
import argparse,copy,importlib.util,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).resolve()
OUT=ROOT/'cores/cpu08/verification/backlog7/frontend'
TOP='cpu08_backlog7_frontend_redirect'
NAME='backlog7-frontend-redirect'
BENCH='cores/cpu08/verification/backlog7/frontend_redirect.sv'
INCLUDE='cores/cpu08/verification/backlog7'
PARAMETERS=['-Wno-WIDTH']
spec=importlib.util.spec_from_file_location('cpu08_frontend_support',ROOT/'tools/cpu07-10-backlog4-support.py')
s=importlib.util.module_from_spec(spec);spec.loader.exec_module(s)
NEGATIVES=[('fifo-clear','fifo_clear','CPU08_FRONTEND_FIFO_CLEAR'),
           ('stale-response','stale_response','CPU08_FRONTEND_STALE_RESPONSE')]
SCOPE='Actual unchanged production CPU8 frontend: naturally full four-entry decoded FIFO and public redirect, crossed with full holds0/1/8, response delays0/1/7 and post-recovery dispatch widths1/2. Every cell separately observes an accepted first-target read surviving a second redirect, one stale-response discard, and four exact second-target PC/instruction dispatches.18 finite cells; no forced internal state or substitute CPU. Two independent observation-corruption controls fail at the intended checker before any completed cell. Complements backend queue-full recovery; does not close G007 alone.'

def sources():
    return ['cores/cpu08/'+p for p in (ROOT/'cores/cpu08/rtl.f').read_text().splitlines() if p.strip()]+[BENCH]
def snapshot():
    return s.snapshot(sources()+[s.rel(SELF),'tools/cpu07-10-backlog4-support.py',
        'cores/cpu08/rtl.f','cores/cpu08/verification/backlog7/frontend/README.md'])
def domains():
    return [(h,d,w) for h in (0,1,8) for d in (0,1,7) for w in (1,2)]
def cells():
    result={}
    for h,d,w in domains():
        key=f'hold={h}:delay={d}:width={w}'
        result['full-redirect/'+key]=1
        result['stale-response/'+key]=1
        result['surviving-target-dispatch/'+key]=4
    return result
def parse(text,code):
    s.positive(text,code)
    rows=re.findall(r'^CPU08_FRONTEND_CELL key=hold=(\d+):delay=(\d+):width=(\d+) full=(\d+) discarded=(\d+) accepted=(\d+) target=([0-9a-f]+) checks=(\d+) cycles=(\d+)$',text,re.M)
    if len(re.findall(r'^CPU08_FRONTEND_CELL ',text,re.M))!=len(rows):
        raise ValueError('Malformed or extra frontend cell marker')
    observed=[]
    for i,row in enumerate(rows):
        h,d,w,full,discarded,accepted,target,checks,cycles=row
        observed.append({'hold':int(h),'delay':int(d),'width':int(w),'full':int(full),
            'discarded':int(discarded),'accepted':int(accepted),'target':int(target,16),
            'checks':int(checks),'cycles':int(cycles)})
    if [(r['hold'],r['delay'],r['width']) for r in observed]!=domains():
        raise ValueError('Missing, repeated or reordered full-FIFO recovery cell')
    previous_checks=0;previous_cycles=0
    for i,r in enumerate(observed):
        if (r['full'],r['discarded'],r['accepted'],r['target'])!=(4,1,4,0x80010800+i*4096):
            raise ValueError('No exact full, stale-response or surviving-target witness')
        if r['checks']<=previous_checks or r['cycles']<=previous_cycles:
            raise ValueError('Nonmonotonic executable checker/cycle observations')
        previous_checks=r['checks'];previous_cycles=r['cycles']
    summaries=re.findall(r'^CPU08_FRONTEND_PASS cells=(\d+) full_redirects=(\d+) stale_discards=(\d+) accepted=(\d+) checks=(\d+) cycles=(\d+)$',text,re.M)
    if len(summaries)!=1:raise ValueError('Missing completed frontend campaign')
    values=list(map(int,summaries[0]))
    if values[:4]!=[18,18,18,72] or values[4]!=previous_checks+2 or values[5]!=previous_cycles:
        raise ValueError('Incomplete frontend campaign observations')
    return {'cells':observed,'summary':dict(zip(['cells','full_redirects','stale_discards','accepted','checks','cycles'],values))}
def negative(text,code,diagnostic):
    s.negative(text,code,diagnostic)
    if re.search(r'^CPU08_FRONTEND_(?:CELL|PASS)',text,re.M):
        raise ValueError('Negative completed a cell or claimed success')
def check(data=None,quiet=False):
    d=json.loads((OUT/'results.json').read_text()) if data is None else data
    b=d['build']
    if d.get('schema_version')!=1 or d.get('cpu')!=8 or d.get('status')!='pass' or d.get('requirements_closed')!=[] or d.get('scope')!=SCOPE or d.get('source_hashes')!=snapshot():
        raise ValueError('Stale or wrong frontend qualification identity')
    if b['cpu']!=8 or b['name']!=NAME or b['sources']!=sources() or b['top']!=TOP or b['include']!=INCLUDE or b['parameters']!=PARAMETERS:
        raise ValueError('Changed actual frontend build scope')
    s.check_build(b,snapshot())
    if not re.fullmatch('[a-f0-9]{64}',b['tool_sha256']):raise ValueError('Missing compiler identity')
    if [r['name'] for r in d['runs']]!=['positive']+[n for n,_,_ in NEGATIVES]:
        raise ValueError('Missing positive or named negative frontend execution')
    positive=d['runs'][0];text=s.check_run(positive,b,[])
    if parse(text,positive['exit_code'])!=d['observed']:raise ValueError('Changed frontend observations')
    for row,(name,mutation,diagnostic) in zip(d['runs'][1:],NEGATIVES):
        text=s.check_run(row,b,['+MUTATE='+mutation]);negative(text,row['exit_code'],diagnostic)
    if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']!=[]:
        raise ValueError('Missing frontend obligation or intended negative')
    if not quiet:print('PASS CPU8 frontend:18 full-FIFO redirects,18 separately delayed stale-fetch discards,72 exact target dispatches;2 intended checker negatives')
    return d
def run(a):
    OUT.mkdir(parents=True,exist_ok=True);before=snapshot()
    b=s.build(8,NAME,sources(),TOP,INCLUDE,a.verilator,a.jobs,before,OUT,PARAMETERS)
    positive,text=s.run_one(b,[],OUT,'positive');observed=parse(text,positive['exit_code']);runs=[positive]
    for name,mutation,diagnostic in NEGATIVES:
        row,text=s.run_one(b,['+MUTATE='+mutation],OUT,name);negative(text,row['exit_code'],diagnostic);runs.append(row)
    if snapshot()!=before:raise ValueError('Frontend inputs changed during execution')
    d={'schema_version':1,'cpu':8,'status':'pass','requirements_closed':[],
        'source_hashes':before,'build':b,'runs':runs,'observed':observed,
        'cells':cells(),'defined':len(cells()),'unhit':[],'scope':SCOPE}
    check(d,quiet=True);s.write(OUT/'results.json',d);check()
def self_test():
    d=check(quiet=True);variants=[]
    for key,value in [('status','open'),('requirements_closed',['CPU08-G007']),('source_hashes',{}),
                      ('scope','unbounded'),('observed',{}),('cells',{}),('defined',0),('unhit',['missing'])]:
        damaged=copy.deepcopy(d);damaged[key]=value;variants.append(damaged)
    for i in range(len(d['runs'])):
        for key,value in [('exit_code',42),('build_fingerprint','0'*64),('args',['wrong'])]:
            damaged=copy.deepcopy(d);damaged['runs'][i][key]=value;variants.append(damaged)
    for damaged in variants:
        try:check(damaged,quiet=True)
        except (ValueError,KeyError,TypeError):pass
        else:raise ValueError('Damaged frontend evidence accepted')
    text=s.raw(d['runs'][0]['log'])
    first=next(l for l in text.splitlines() if l.startswith('CPU08_FRONTEND_CELL '))
    malformed=[text.replace(first+'\n','',1),text.replace('full=4','full=3',1),
        text.replace('discarded=1','discarded=0',1),text.replace('accepted=4','accepted=3',1),
        text+'\n%Error: unrelated positive failure\n']
    for changed in malformed:
        try:parse(changed,0)
        except ValueError:pass
        else:raise ValueError('Incomplete full/recovery output accepted')
    for row,(_,_,diagnostic) in zip(d['runs'][1:],NEGATIVES):
        text=s.raw(row['log']);changed=text.replace(diagnostic,'UNRELATED_CHECKER')
        if changed==text:raise ValueError('Checker negative control was not armed')
        try:negative(changed,row['exit_code'],diagnostic)
        except ValueError:pass
        else:raise ValueError('Wrong frontend checker failure accepted')
    print('PASS CPU8 frontend damaged-evidence controls='+str(len(variants)+len(malformed)+len(NEGATIVES)))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test'])
    p.add_argument('--jobs',type=int,choices=[1,2],default=1)
    p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
    if a.action=='run':run(a)
    elif a.action=='check':check()
    else:self_test()
