#!/usr/bin/env python3
"""Execute/validate exact production-RTL V007/V012 interaction products."""
from __future__ import annotations
import argparse, copy, importlib.util, itertools, json, re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];STAGE=ROOT/'cores/cpu02';OUT=STAGE/'verification/backlog4';TOP='cpu02_backlog4_matrix_tb'
spec=importlib.util.spec_from_file_location('backlog4_e',ROOT/'tools/backlog4-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
FLAGS=['-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-DECLFILENAME','-Wno-BLKANDNBLK']
def bench():
    s=(STAGE/'tb/cpu02_tb.sv').read_text().split('  initial begin : suite\n')[0].replace('module cpu02_tb;','module '+TOP+';')
    replacements={
      'assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0;':'assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0 && !matrix_block_ir;',
      '(force_fast_i || !random_stalls || i_rng[1:0] != 0);':'(force_fast_i || !random_stalls || i_rng[1:0] != 0) && !matrix_block_iq;',
      'assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0;':'assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0 && !matrix_block_dr;',
      '(force_fast_d || !random_stalls || d_rng[1:0] != 0);':'(force_fast_d || !random_stalls || d_rng[1:0] != 0) && !matrix_block_dq;'}
    for old,new in replacements.items():
        if s.count(old)!=1:raise ValueError('Changed production endpoint anchor')
        s=s.replace(old,new)
    return s+(OUT/'matrix.sv.inc').read_text()
def files():return [E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]+[E.rel(STAGE/'tb/cpu01_ref_pkg.sv'),E.rel(OUT/(TOP+'.sv'))]
def sources():
    names=files()+['tools/cpu02-backlog4-matrix.py','tools/backlog4-evidence.py','cores/cpu02/tb/cpu02_tb.sv','cores/cpu02/rtl.f',E.rel(OUT/'matrix.sv.inc'),E.rel(OUT/'matrix.md')]
    return {p:E.sha(ROOT/p) for p in sorted(set(names))}
def v7_inventory():
    cells=set()
    for m in range(32):
        cells.add((0,m,0))
        if m&4:cells.add((1,m,0))
        if m&8:
            stall=4+(2 if m&4 else 0)+(1 if m&6==6 else 0);cells.add((0,m,stall))
            if m&4:cells.add((0,m,stall+8))
        if m&12==12 and not m&16:cells.add((0,m,4))
    assert len(cells)==76
    return cells
def v12_inventory():
    cells={(r,m,i,d) for r,m,i,d in itertools.product(range(2),range(32),range(3),range(3)) if (not r or (m&4 and d==0)) and (not d or m&8) and (d!=2 or not m&16)}
    assert len(cells)==216
    return cells
def v7key(k):return 'redirect=%d mask=%d stall=%d'%k
def v12key(k):return 'redirect=%d mask=%d i=%d d=%d'%k
def markers(text):
    for m in re.finditer(r'\bCPU\d+_(?:MATRIX|RESET)_(?:RUN|CELL|WITNESS|PASS)\b',text):
        if (m.start() and text[m.start()-1]!='\n') or not m.group().startswith('CPU02_'):raise ValueError('Prefixed/foreign observed marker')
def parse_discovery(text,code):
    E.positive(text,code);markers(text);counts={};witnesses={};runs=[];total=0;pending=None;summary=False;finished=False
    expected=list(itertools.product(range(112),range(7)))
    for line in text.splitlines():
        if line.startswith('CPU02_RESET_WITNESS '):
            m=re.fullmatch(r'CPU02_RESET_WITNESS redirect=(\d+) mask=(\d+) i=(\d+) d=(\d+) seed=(\d+) profile=(\d+) tick=(\d+)',line)
            if not m or summary or finished:raise ValueError('Invalid reset witness')
            values=tuple(map(int,m.groups()));key=values[:4];value=values[4:]
            if key in witnesses or key not in v12_inventory() or value[:2]!=expected[len(runs)]:raise ValueError('Duplicate, impossible or misowned witness')
            witnesses[key]=value
        elif line.startswith('PASS '):
            m=re.fullmatch(r'PASS recovery_cross +CPU02-V0*7 +retired=(\d+) cycles=\d+ ifetch=\d+ data=\d+ writes=\d+ istall=\d+ dstall=\d+ overlap=\d+ compared=(\d+)',line)
            if not m or pending is not None or summary or finished or int(m[1])+1!=int(m[2]):raise ValueError('Missing independent checked run')
            pending=int(m[2]);total+=pending
        elif line.startswith('CPU02_MATRIX_RUN '):
            m=re.fullmatch(r'CPU02_MATRIX_RUN seed=(\d+) profile=(\d+) compared=(\d+)',line)
            if not m or pending is None or summary or finished:raise ValueError('Premature run receipt')
            seed,profile,comp=map(int,m.groups())
            if (seed,profile)!=expected[len(runs)] or comp!=total:raise ValueError('Run order/comparison mismatch')
            runs.append((seed,profile));pending=None
        elif line.startswith('CPU02_MATRIX_CELL '):
            m=re.fullmatch(r'CPU02_MATRIX_CELL redirect=(\d+) mask=(\d+) stall=(\d+) hits=([1-9]\d*)',line)
            if not m or runs!=expected or pending is not None or summary or finished:raise ValueError('Invalid matrix observation')
            r,mask,stall,hits=map(int,m.groups());key=(r,mask,stall)
            if key in counts or key not in v7_inventory():raise ValueError('Duplicate/impossible matrix cell')
            counts[key]=hits
        elif line.startswith('CPU02_MATRIX_PASS '):
            if line!=f'CPU02_MATRIX_PASS runs=784 compared={total}' or summary or finished or runs!=expected or pending is not None:raise ValueError('Incomplete campaign summary')
            summary=True
        elif 'Verilog $finish' in line:
            if not summary or finished:raise ValueError('Premature simulator completion')
            finished=True
    if set(counts)!=v7_inventory() or set(witnesses)!=v12_inventory() or not summary or not finished:raise ValueError('Unhit required interaction')
    return counts,witnesses,total
def witness_text(w):return ''.join(' '.join(map(str,k+w[k]))+'\n' for k in sorted(w))
def parse_reset(text,code,witnesses):
    E.positive(text,code);markers(text);cells={};pending=None;summary=False;finished=False
    for line in text.splitlines():
        if line.startswith('PASS '):
            m=re.fullmatch(r'PASS post_reset_register_and_memory_oracle +CPU02-V0*12 +retired=37 cycles=\d+ ifetch=\d+ data=2 writes=1 istall=\d+ dstall=\d+ overlap=\d+ compared=38',line)
            if not m or pending is not None or summary or finished:raise ValueError('Missing independent post-reset comparison')
            pending=True
        elif line.startswith('CPU02_RESET_CELL '):
            m=re.fullmatch(r'CPU02_RESET_CELL redirect=(\d+) mask=(\d+) i=(\d+) d=(\d+) zero_gprs=31 replay_tick=(\d+)',line)
            if not m or not pending or summary or finished:raise ValueError('Reset observation without completed oracle')
            values=tuple(map(int,m.groups()));key=values[:4]
            if key in cells or key!=sorted(witnesses)[len(cells)] or witnesses[key][2]!=values[4]:raise ValueError('Reset replay provenance/order mismatch')
            cells[key]=1;pending=None
        elif line.startswith('CPU02_RESET_PASS '):
            m=re.fullmatch(r'CPU02_RESET_PASS cases=216 compared=([1-9]\d*)',line)
            if not m or summary or finished or pending is not None or set(cells)!=v12_inventory() or int(m[1])<216*38:raise ValueError('Incomplete reset campaign')
            summary=True
        elif 'Verilog $finish' in line:
            if not summary or finished:raise ValueError('Premature reset finish')
            finished=True
    if not summary or not finished or set(cells)!=v12_inventory():raise ValueError('Missing reset cells')
    return cells
def reduce(r):
    b=r['build'];E.validate_build(b,2,'matrix',files(),TOP,FLAGS)
    plan=[('matrix-discovery',[],None),('matrix-reset',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt')],None),('matrix-negative-trace',['+MUTATE_TRACE'],'Architectural retirement mismatch'),('matrix-negative-reset',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt'),'+MUTATE_RESET'],'Architectural retirement mismatch'),('matrix-repair',[],None),('matrix-reset-repair',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt')],None)]
    if len(r['runs'])!=len(plan):raise ValueError('Wrong exact run inventory')
    counts=None;witnesses=None;total=None;reset=None
    for receipt,(name,args,marker) in zip(r['runs'],plan):
        text=E.validate_run(receipt,b,2,name,args)
        if marker:E.negative(text,receipt['exit_code'],marker);continue
        if name in ('matrix-discovery','matrix-repair'):
            c,w,t=parse_discovery(text,receipt['exit_code'])
            if counts is not None and (c!=counts or w!=witnesses or t!=total):raise ValueError('Repair differs from original campaign')
            counts,witnesses,total=c,w,t
        else:
            c=parse_reset(text,receipt['exit_code'],witnesses)
            if reset is not None and c!=reset:raise ValueError('Reset repair differs')
            reset=c
    if (OUT/'reset-witnesses.txt').read_text()!=witness_text(witnesses):raise ValueError('Changed executable reset witness table')
    return {'V007':{v7key(k):v for k,v in sorted(counts.items())},'V012':{v12key(k):v for k,v in sorted(reset.items())}},total
def check():
    r=json.loads((OUT/'matrix-results.json').read_text())
    if r['status']!='pass' or r['source_hashes']!=sources() or (OUT/(TOP+'.sv')).read_text()!=bench():raise ValueError('Stale matrix sources')
    cells,total=reduce(r)
    merged={label+'/'+k:v for label,c in cells.items() for k,v in c.items()}
    if r['requirements']!=cells or r['cells']!=merged or r['defined']!=292 or r['unhit'] or r['compared_per_campaign']!=total:raise ValueError('Report not reconstructed from observed cells')
    print(f'PASS CPU02 V007/V012: 76 stall/redirect cells,216 actual reset replays,{total} checked retirements per positive/repair campaign; exact negative controls')
    return r
def run(tool):
    (OUT/(TOP+'.sv')).write_text(bench());b=None
    try:
        b=json.loads((OUT/'matrix-build.json').read_text());E.validate_build(b,2,'matrix',files(),TOP,FLAGS)
        if E.sha(ROOT/'build/cpu02/backlog4-matrix/sim')!=b['binary_sha256']:b=None
    except (ValueError,KeyError,OSError):b=None
    if b is None:
        b=E.build(2,'matrix',tool,files(),TOP,FLAGS);(OUT/'matrix-build.json').write_text(json.dumps(b,indent=2)+'\n')
    def obtain(name,args):
        path=OUT/(name+'.json')
        try:
            receipt=json.loads(path.read_text());E.validate_run(receipt,b,2,name,args);return receipt
        except (ValueError,KeyError,OSError):
            receipt=E.run(2,name,b,args);path.write_text(json.dumps(receipt,indent=2)+'\n');return receipt
    first=obtain('matrix-discovery',[]);_,w,_=parse_discovery((ROOT/first['log']).read_text(),first['exit_code'])
    (OUT/'reset-witnesses.txt').write_text(witness_text(w));runs=[first]
    for name,args in [('matrix-reset',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt')]),('matrix-negative-trace',['+MUTATE_TRACE']),('matrix-negative-reset',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt'),'+MUTATE_RESET']),('matrix-repair',[]),('matrix-reset-repair',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt')])]:runs.append(obtain(name,args))
    r={'schema_version':1,'status':'pass','source_hashes':sources(),'build':b,'runs':runs,'defined':292,'unhit':[]}
    r['requirements'],r['compared_per_campaign']=reduce(r);r['cells']={label+'/'+k:v for label,c in r['requirements'].items() for k,v in c.items()}
    (OUT/'matrix-results.json').write_text(json.dumps(r,sort_keys=True,indent=2)+'\n');check()
def self_test():
    r=check();positive=(ROOT/r['runs'][0]['log']).read_text();reset=(ROOT/r['runs'][1]['log']).read_text();_,w,_=parse_discovery(positive,0);n=0
    def reject(fn):
        nonlocal n
        try:fn()
        except (ValueError,KeyError,IndexError,TypeError):n+=1;return
        raise ValueError('Damaged matrix accepted')
    cell=next(l for l in positive.splitlines() if l.startswith('CPU02_MATRIX_CELL '));wit=next(l for l in positive.splitlines() if l.startswith('CPU02_RESET_WITNESS '))
    for bad in [positive.replace(cell+'\n',''),positive+'\n'+cell,positive.replace(cell,cell.replace('hits=','hits=0')),positive.replace(wit+'\n',''),positive+'\n'+wit,re.sub(r'^PASS [^\n]+\n','',positive,count=1,flags=re.M),positive.replace('runs=784','runs=783'),positive+'\n%Error: unrelated',positive+'\nlogger: '+cell]:reject(lambda:parse_discovery(bad,0))
    cell=next(l for l in reset.splitlines() if l.startswith('CPU02_RESET_CELL '))
    for bad in [reset.replace(cell+'\n',''),reset+'\n'+cell,reset.replace('zero_gprs=31','zero_gprs=30',1),reset.replace('replay_tick=','replay_tick=9',1),re.sub(r'^PASS [^\n]+\n','',reset,count=1,flags=re.M),reset.replace('cases=216','cases=215'),reset+'\n%Error: unrelated']:reject(lambda:parse_reset(bad,0,w))
    for name,args,receipt in [('matrix-negative-trace',['+MUTATE_TRACE'],r['runs'][2]),('matrix-negative-reset',['+RESET_FILE='+E.rel(OUT/'reset-witnesses.txt'),'+MUTATE_RESET'],r['runs'][3])]:
        text=E.validate_run(receipt,r['build'],2,name,args)
        reject(lambda:E.negative(text.replace('Architectural retirement mismatch','unrelated failure'),receipt['exit_code'],'Architectural retirement mismatch'))
    print(f'PASS CPU02 matrix damaged-evidence controls={n}')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
    run(a.verilator) if a.action=='run' else check() if a.action=='check' else self_test()
