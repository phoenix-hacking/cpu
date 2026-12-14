#!/usr/bin/env python3
"""Close CPU02-V011's measured occupancy/stall cross without changing RTL."""
from __future__ import annotations
import argparse,copy,importlib.util,itertools,json,re,sys
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[4];STAGE=HERE.parents[2]
spec=importlib.util.spec_from_file_location('early3_timing',ROOT/'tools/early3-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
TOP='cpu02_backlog3_timing_tb';RESULT=HERE/'results.json';BASE='02271057f4e6cbc3337a518dc6f3d6b7bba51ef1'
FLAGS=['-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-DECLFILENAME','-Wno-BLKANDNBLK']
PAIRS=[(0,0),(0,1),(0,2),(1,0),(1,1),(1,2),(1,3),(1,5),(1,6),(1,7),(2,4)]
PLAN=[('timing-positive',[],None),('timing-negative-witness',['+CORRUPT_WITNESS'],'CPU02_TIMING_WITNESS'),('timing-negative-trace',['+MUTATE_TRACE'],'Architectural retirement mismatch'),('timing-repair',[],None)]
def bench():
    text=(STAGE/'tb/cpu02_tb.sv').read_text().split('  initial begin : suite\n')[0].replace('module cpu02_tb;','module '+TOP+';')
    replacements={
      'assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0;':'assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0 && !timing_block_irsp;',
      '(force_fast_i || !random_stalls || i_rng[1:0] != 0);':'(force_fast_i || !random_stalls || i_rng[1:0] != 0) && !timing_block_ireq;',
      'assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0;':'assign d_rsp_valid = rst_n && d_pending && d_delay_left == 0 && !timing_block_drsp;',
      '(force_fast_d || !random_stalls || d_rng[1:0] != 0);':'(force_fast_d || !random_stalls || d_rng[1:0] != 0) && !timing_block_dreq;'}
    for old,new in replacements.items():
        if text.count(old)!=1:raise ValueError('changed endpoint anchor')
        text=text.replace(old,new)
    return text+(HERE/'cases.sv.inc').read_text()
def files():return [E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]+[E.rel(STAGE/'tb/cpu01_ref_pkg.sv'),E.rel(HERE/(TOP+'.sv'))]
def sources():
    paths={ROOT/'tools/early3-evidence.py',STAGE/'rtl.f',STAGE/'tb/cpu02_tb.sv',STAGE/'verification.md',STAGE/'verification/contract.md',HERE/'run.py',HERE/'cases.sv.inc',HERE/'README.md'}
    paths.update(ROOT/p for p in files());return {E.rel(p):E.sha(p) for p in sorted(paths)}
def key(m,s,o,k):return f'mix={m} seed={s} occupancy={o} location={k}'
def inventory():return {key(m,s,o,k) for m,s,(o,k) in itertools.product(range(4),range(2),PAIRS)}
def diagnostic_review(text):
    if re.search(r'\bUVM_(?:ERROR|FATAL)\b',text):raise ValueError('unexpected UVM error/fatal in timing execution')
def validate_negative(text,code,marker):
    diagnostic_review(text);E.negative(text,code,marker)
def parse(text,code):
    E.positive(text,code);diagnostic_review(text)
    expected_order=list(itertools.product(range(4),range(2),range(7)))
    observations={};runs={};cells=Counter();total=0;pending=None;summary=False;finished=False
    # Prefixes must not hide a replayed or foreign simulator observation.
    for marker in re.finditer(r'\bCPU\d+_TIMING_(?:OBS|RUN|PASS)\b',text):
        if (marker.start() and text[marker.start()-1]!='\n') or not marker.group().startswith('CPU02_'):
            raise ValueError('prefixed or foreign timing marker')
    if text.count('Verilog $finish')!=1:raise ValueError('extra or hidden normal completion')
    for line in text.splitlines():
        if line.startswith('PASS '):
            match=re.fullmatch(r'PASS actual_occupancy_stall_trace +CPU02-V11 +retired=(\d+) cycles=\d+ ifetch=\d+ data=\d+ writes=\d+ istall=\d+ dstall=\d+ overlap=\d+ compared=(\d+)',line)
            if not match or pending is not None or summary or finished or len(runs)>=len(expected_order) or int(match[1])+1!=int(match[2]):raise ValueError('invalid or out-of-order independent comparison receipt')
            pending=(expected_order[len(runs)],int(match[2]))
        elif line.startswith('CPU02_TIMING_OBS '):
            match=re.fullmatch(r'CPU02_TIMING_OBS mix=([0-3]) seed=([01]) mode=([0-6]) occupancy=([0-2]) location=([0-7]) hits=([1-9]\d*)',line)
            if not match:raise ValueError('invalid observed occupancy/stall cell')
            m,s,t,o,k,h=map(int,match.groups());idx=(m,s,t,o,k)
            if pending is None or pending[0]!=(m,s,t) or summary or finished:raise ValueError('observation has no matching active independent run')
            if idx in observations or (o==0 and k>=3) or (o==1 and k==4):raise ValueError('duplicate/impossible occupancy/stall cell')
            observations[idx]=h
            if (o,k) in PAIRS:cells[key(m,s,o,k)]+=h
        elif line.startswith('CPU02_TIMING_RUN '):
            match=re.fullmatch(r'CPU02_TIMING_RUN mix=([0-3]) seed=([01]) mode=([0-6]) events=([1-9]\d*) compared=([1-9]\d*) identical=([01]) injected=([01])',line)
            if not match:raise ValueError('invalid completed run')
            m,s,t,events,compared,identical,injected=map(int,match.groups());idx=(m,s,t)
            if idx in runs or pending!=(idx,events) or summary or finished or events!=compared or events!=[83,179,443,95][m] or identical!=int(t!=0) or injected!=int(t!=0):raise ValueError('invalid or out-of-order identical-program result')
            runs[idx]=events;total+=compared;pending=None
        elif line.startswith('CPU02_TIMING_PASS '):
            if pending is not None or summary or finished or list(runs)!=expected_order or line!=f'CPU02_TIMING_PASS runs=56 compared={total}':raise ValueError('premature or incorrect campaign summary')
            summary=True
        elif 'Verilog $finish' in line:
            if not summary or pending is not None or finished:raise ValueError('normal completion precedes complete observed campaign')
            finished=True
    if pending is not None or not summary or not finished or list(runs)!=expected_order or set(cells)!=inventory():raise ValueError('incomplete observed product')
    for m,s,t in expected_order:
        if runs[m,s,t]!=runs[m,s,0]:raise ValueError('changed same-image retirement length')
        o,k={0:(0,0),1:(0,1),2:(0,2),3:(1,1),4:(1,2),5:(1,3),6:(2,4)}[t]
        if observations.get((m,s,t,o,k),0)==0:raise ValueError('schedule has no actual target-state witness')
        if t==0 and observations.get((m,s,t,1,0),0)==0:raise ValueError('baseline never filled pipeline')
        if t==5 and any(observations.get((m,s,t,1,k),0)==0 for k in [5,6,7]):raise ValueError('missing full ID/EX/MEM stall')
    return dict(sorted(cells.items())),total

def reduce(r):
    if len(r['builds'])!=1 or len(r['runs'])!=len(PLAN):raise ValueError('wrong run inventory')
    b=r['builds'][0];E.validate_build(b,2,'timing',files(),TOP,FLAGS);cells=Counter();comparisons=[]
    for receipt,(name,args,negative) in zip(r['runs'],PLAN):
        text=E.validate_run(receipt,b,2,name,args)
        if negative:validate_negative(text,receipt['exit_code'],negative)
        else:
            observed,total=parse(text,receipt['exit_code']);cells.update(observed);comparisons.append(total)
    if len(comparisons)!=2 or comparisons[0]!=comparisons[1]:raise ValueError('repair replay changed work')
    return dict(sorted(cells.items())),comparisons

def validate_binding(rows,r):
    row=next(x for x in rows if x['id']=='CPU02-V011');path=E.rel(RESULT);keys=sorted(r['cells'])
    expected=[dict(interaction=i,path=path,required_cells=keys,hit_cells=keys) for i in row['required_interactions']]
    if row['status']!='checked' or row['open'] or not any(e['kind']=='coverage' and e['path']==path for e in row['evidence']) or not all(e in row.get('interaction_evidence',[]) for e in expected):raise ValueError('V011 lacks required measured occupancy/stall supplement')

def check(binding=True,record=None):
    r=json.loads(RESULT.read_text()) if record is None else record
    if r.get('status')!='pass' or r.get('cpu')!=2 or r.get('base_revision')!=BASE or r['source_hashes']!=sources() or (HERE/(TOP+'.sv')).read_text()!=bench():raise ValueError('stale occupancy/stall supplement')
    cells,comparisons=reduce(r)
    if r['cells']!=cells or r['compared']!=comparisons or r['defined']!=88 or r['unhit'] or r['requirements']!=['CPU02-V011']:raise ValueError('report differs from raw observations')
    if binding:validate_binding(json.loads((STAGE/'verification/requirements.json').read_text())['requirements'],r)
    print(f'PASS CPU02 timing supplement: 88 observed occupancy/stall/mix/seed cells; 56 identical-image runs and {comparisons[0]} checked retirements per positive/repair campaign')
    return r

def bind(r):
    path=STAGE/'verification/requirements.json';data=json.loads(path.read_text());row=next(x for x in data['requirements'] if x['id']=='CPU02-V011');report=E.rel(RESULT);keys=sorted(r['cells'])
    row['evidence']=[e for e in row['evidence'] if e['path']!=report]+[dict(kind='coverage',path=report,detail='Supplement records actual pre-edge empty/full pipeline occupancy crossed with instruction request/response waits and full-pipeline data-request/ID/EX/MEM stalls, plus reachable partial-pipeline response waits. Four identical program mixes at two data seeds use seven timing profiles and an independent retirement/transaction/memory oracle. Missing witness and corrupted architectural trace controls fail exactly; unmodified repair repeats the product. Structurally impossible empty-data and full-delayed-data-response cells are documented and asserted.')]
    row['interaction_evidence']=[e for e in row['interaction_evidence'] if e['path']!=report]+[dict(interaction=i,path=report,required_cells=keys,hit_cells=keys) for i in row['required_interactions']]
    path.write_text(json.dumps(data,indent=2)+'\n')

def run(tool):
    (HERE/(TOP+'.sv')).write_text(bench());bound=sources();b=E.build(2,'timing',tool,files(),TOP,FLAGS)
    runs=[E.run(2,n,b,a) for n,a,_ in PLAN]
    r=dict(schema_version=1,status='pass',cpu=2,base_revision=BASE,source_hashes=bound,requirements=['CPU02-V011'],builds=[b],runs=runs,defined=88,unhit=[],scope='Measured occupancy/stall supplement for the original CPU02-V011; no additional closed row and no full-stage graduation claim.')
    r['cells'],r['compared']=reduce(r)
    if sources()!=bound:raise ValueError('sources changed during execution')
    RESULT.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check(False);bind(r);check()

def self_test():
    r=check();n=0
    def reject(fn):
        nonlocal n
        try:fn()
        except (ValueError,KeyError,TypeError,IndexError,StopIteration):n+=1;return
        raise ValueError('damaged supplement accepted')
    text=(ROOT/r['runs'][0]['log']).read_text();line=next(l for l in text.splitlines() if l.startswith('CPU02_TIMING_OBS ') and 'mode=1 occupancy=0 location=1' in l)
    for bad in [text.replace(line+'\n','',1),text+'\n'+line,text.replace(line,line.replace('occupancy=0','occupancy=1')),text.replace('identical=1','identical=0',1),text.replace('injected=1','injected=0',1),text.replace('events=83 compared=83','events=82 compared=82',1),re.sub(r'^PASS [^\n]+\n','',text,count=1,flags=re.M),text+'\n%Error: unrelated',text+'\nlogger: UVM_ERROR unrelated',text+'\nlogger: UVM_FATAL unrelated',text+'\nlogger: '+line]:
        reject(lambda:parse(bad,0))
    def after_finish(value,predicate):
        lines=value.splitlines();moved=[line for line in lines if predicate(line)];kept=[line for line in lines if not predicate(line)]
        at=next(i for i,line in enumerate(kept) if 'Verilog $finish' in line)+1
        return '\n'.join(kept[:at]+moved+kept[at:])+'\n'
    for bad in [after_finish(text,lambda l:l.startswith('CPU02_TIMING_OBS ')),
                after_finish(text,lambda l:l.startswith('CPU02_TIMING_PASS ')),
                text.replace(line,line.replace('seed=0','seed=1'),1),
                text.replace(line+'\n','',1).replace('CPU02_TIMING_RUN mix=0 seed=0 mode=0',line+'\nCPU02_TIMING_RUN mix=0 seed=0 mode=0',1)]:
        reject(lambda:parse(bad,0))
    for field,value in [('cpu',3),('status','failed'),('source_hashes',{}),('requirements',[]),('defined',87),('cells',{})]:
        damaged=copy.deepcopy(r);damaged[field]=value;reject(lambda:check(False,damaged))
    rows=json.loads((STAGE/'verification/requirements.json').read_text())['requirements'];report=E.rel(RESULT)
    for field in ['evidence','interaction_evidence']:
        damaged=copy.deepcopy(rows);row=next(x for x in damaged if x['id']=='CPU02-V011');row[field]=[e for e in row[field] if e['path']!=report];reject(lambda:validate_binding(damaged,r))
    for receipt,(_,_,marker) in zip(r['runs'],PLAN):
        if marker:
            text=(ROOT/receipt['log']).read_text();reject(lambda:validate_negative(text.replace(': '+marker,': unrelated '+marker),receipt['exit_code'],marker))
            reject(lambda:validate_negative(text+'\nlogger: UVM_ERROR unrelated\n',receipt['exit_code'],marker))
    print(f'PASS CPU02 timing supplement damaged-evidence controls={n}')

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--verilator',default='verilator');a=p.parse_args()
    if a.action=='run':run(a.verilator)
    elif a.action=='check':check()
    else:self_test()
