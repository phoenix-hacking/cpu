#!/usr/bin/env python3
"""Run/recheck complete-core CPU2 recovery, ownership and controlled issue tests."""
from __future__ import annotations
import argparse,importlib.util,itertools,json,re,sys
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[3];STAGE=HERE.parents[1]
spec=importlib.util.spec_from_file_location('early3_evidence',ROOT/'tools/early3-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
FLAGS=['-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-DECLFILENAME']
TOP='cpu02_backlog3_tb';RESULT=HERE/'results.json'
IDS={'CPU02-V005':'kill','CPU02-V006':'fault','CPU02-V008':'owner','CPU02-V009':'resource','CPU02-V011':'timing','CPU02-G006':'experiment'}
def bench():
    s=(STAGE/'tb/cpu02_tb.sv').read_text().split('  initial begin : suite\n')[0].replace('module cpu02_tb;','module '+TOP+';')
    a='assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0;'
    b='assign i_rsp_valid = rst_n && i_pending && i_delay_left == 0 &&\n    !(b3_gate_response && i_saved_addr==b3_young_pc && b3_redirects==0 &&\n      !(b3_response_release_on_data && (b3_release_response || (d_rsp_valid&&d_rsp_ready))));'
    assert s.count(a)==1;s=s.replace(a,b)
    s=s.replace('(force_fast_i || !random_stalls || i_rng[1:0] != 0);','(force_fast_i || !random_stalls || i_rng[1:0] != 0) &&\n                       !(b3_gate_request && i_req_addr==b3_young_pc && b3_redirects==0);')
    s=s.replace('(!i_pending || (i_rsp_valid && i_rsp_ready))','(!i_pending || (!b3_no_turnover && i_rsp_valid && i_rsp_ready))')
    s=s.replace('    comparisons++;','    if(b3_perf_active)$display("CPU02_B3_TRACE mix=%0d event=%0d value=%h",b3_perf_mix,reference.order,observed);\n    comparisons++;')
    return s+(HERE/'cases.sv.inc').read_text()
def variant(mode):
    s=(STAGE/'rtl/cpu02_core.sv').read_text()
    if mode=='serial':
        a='(fetch_req_held_q || (!flush_front && fetch_req_pc_q[1:0] == 0 &&'
        b='(fetch_req_held_q || (!flush_front && !fetch_pending_q && !(if_q.valid || id_q.valid || ex_q.valid || mem_q.valid || wb_q.valid) && fetch_req_pc_q[1:0] == 0 &&'
    else:a="if_q.valid <= 1'b0; id_q.valid <= 1'b0;";b="if_q.valid <= 1'b0; // Deliberate negative: retain the younger ID owner."
    if s.count(a)!=1:raise ValueError('changed controlled variant anchor')
    return s.replace(a,b)
VARIANTS={'serial':'serial_issue_core.sv','bad-kill':'missing_id_kill.sv'}
def prepare():
    (HERE/(TOP+'.sv')).write_text(bench())
    for name,file in VARIANTS.items():(HERE/file).write_text(variant(name))
def files(mode):
    f=[E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]
    if mode!='core':f=[E.rel(HERE/VARIANTS[mode]) if p.endswith('/cpu02_core.sv') else p for p in f]
    return f+[E.rel(STAGE/'tb/cpu01_ref_pkg.sv'),E.rel(HERE/(TOP+'.sv'))]
def sources():
    p={ROOT/'tools/early3-evidence.py',STAGE/'rtl.f',STAGE/'tb/cpu02_tb.sv',STAGE/'verification.md',STAGE/'verification/contract.md'}
    p.update(HERE/n for n in ('cases.sv.inc','run.py','test_archive.py','README.md'))
    for mode in ('core','serial','bad-kill'):p.update(ROOT/f for f in files(mode))
    return {E.rel(x):E.sha(x) for x in sorted(p)}
FIELDS={'kill':['kind','young','position','pressure'],'fault':['kind','wb','young','latency'],'owner':['held','error','replace','latency'],'resource':['owner','contender','pressure','wb'],'timing':['mix','seed','schedule']}
def inventory():
    keys={
      'kill':itertools.product(range(6),range(4),range(4),range(3)),
      'fault':[(k,w,y,l) for k in range(2) for w in range(1 if k==0 else 2) for y in range(5) for l in range(2 if k==0 else 1)],
      'owner':itertools.product(range(2),repeat=4),
      'resource':itertools.product(range(2),range(5),range(4),range(2)),
      'timing':itertools.product(range(4),range(2),range(5))}
    return {'matrix='+name+' '+' '.join(f'{f}={v}' for f,v in zip(FIELDS[name],key)):1 for name,values in keys.items() for key in values}
def parse(text,code=0):
    E.positive(text,code);cells={};pending=None;total=0
    for line in text.splitlines():
        if line.startswith('PASS '):
            m=re.search(r' compared=(\d+)$',line)
            if not m or pending is not None:raise ValueError('missing paired program comparison receipt')
            pending=int(m[1]);continue
        if not line.startswith('CPU02_B3_CELL '):continue
        m=re.fullmatch(r'CPU02_B3_CELL (matrix=(\w+) (?:\w+=\d+ )*\w+=\d+) hits=1 (.+)',line)
        if not m or m[1] in cells or m[2] not in FIELDS:raise ValueError('invalid/duplicate interaction cell')
        key,name,tail=m.groups();v=dict((a,int(b)) for a,b in re.findall(r'(\w+)=(\d+)',key));t=dict((a,int(b)) for a,b in re.findall(r'(\w+)=(\d+)',tail))
        expected=17+int(v['pressure']!=0) if name=='kill' else 13 if name=='fault' else 12 if name=='owner' else 15 if name=='resource' else [121,163,121,180][v['mix']]
        if pending!=expected:raise ValueError('wrong exact per-program retirement comparisons')
        if name=='kill':
            mask=(28 if v['pressure']==0 else 12)|(3 if v['position']==0 else 1 if v['position']==1 else 0)
            if tail!=f'mask={mask}':raise ValueError('killed stage mask not observed')
        elif name=='fault':
            if set(t)!={'mask'} or not t['mask']&(8 if v['kind']==0 else 4) or bool(t['mask']&16)!=bool(v['wb']):raise ValueError('fault origin/WB coincidence mismatch')
        elif name=='owner':
            if set(t)!={'discards','turnover'} or t['discards']<3 or (t['turnover']!=0 if v['replace']==0 else t['turnover']<3):raise ValueError('missing owned/replacement response interactions')
        elif name=='resource':
            if set(t)!={'exstall','wbdrain'} or t['exstall']<1 or t['wbdrain']!=v['wb']:raise ValueError('missing actual loser/WB-drain interaction')
        else:
            if set(t)!={'events','empty','full'} or t['events']!=expected or t['empty']<1 or (v['schedule']==0 and v['mix']!=2 and t['full']<1):raise ValueError('missing identical-image/occupancy interaction')
        cells[key]=1;total+=pending;pending=None
    if cells!=inventory() or pending is not None or total!=12590 or re.findall(r'^CPU02_B3_PASS cells=(\d+) compared=(\d+)$',text,re.M)!=[('444','12590')]:raise ValueError('incomplete CPU2 campaign')
    return cells

def experiment(text,code=0):
    E.positive(text,code);rows={};traces={i:[] for i in range(3)}
    for l in text.splitlines():
        if l.startswith('CPU02_B3_TRACE '):
            m=re.fullmatch(r'CPU02_B3_TRACE mix=([0-2]) event=(\d+) value=([a-f0-9]+)',l)
            if not m:raise ValueError('invalid full-trace receipt')
            traces[int(m[1])].append((int(m[2]),m[3]))
        if l.startswith('CPU02_B3_EXPERIMENT '):
            m=re.fullmatch(r'CPU02_B3_EXPERIMENT mix=([0-2]) committed=99 cycles=(\d+) full=(\d+) memory_stalls=(\d+) gpr1=(\d+)',l)
            if not m or int(m[1]) in rows:raise ValueError('bad experiment receipt')
            k=int(m[1]);rows[k]=list(map(int,m.groups()[1:]))
    if set(rows)!={0,1,2} or [len(t) for t in traces.values()]!=[100,100,100] or text.count('CPU02_B3_EXPERIMENT_PASS cells=3 compared=300')!=1:raise ValueError('incomplete controlled experiment')
    for k,r in rows.items():
        if r[2:]!=[480 if k==2 else 0,[85,103,71][k]]:raise ValueError('wrong controlled work/limit result')
    return rows,traces
PLAN=[('positive','core',[],None),('negative-kill-observer','core',['+CORRUPT_KILL'],'CPU02_B3_KILL'),('negative-retirement','core',['+MUTATE_TRACE'],'Architectural retirement mismatch'),('negative-rtl-kill','bad-kill',[],'Architectural retirement mismatch'),('experiment-pipeline','core',['+EXPERIMENT_ONLY'],None),('experiment-serial','serial',['+EXPERIMENT_ONLY'],None),('repair','core',[],None)]
def reduce(record):
    counts=Counter();experiments={}
    if [b['name'] for b in record['builds']]!=['core','serial','bad-kill']:raise ValueError('wrong build inventory')
    for b in record['builds']:E.validate_build(b,2,b['name'],files(b['name']),TOP,FLAGS)
    builds={b['name']:b for b in record['builds']}
    if len(record['runs'])!=len(PLAN):raise ValueError('wrong run inventory')
    for r,(name,mode,args,negative) in zip(record['runs'],PLAN):
        text=E.validate_run(r,builds[mode],2,name,args)
        if negative:E.negative(text,r['exit_code'],negative)
        elif name.startswith('experiment-'):experiments[name]=experiment(text,r['exit_code'])
        else:counts.update(parse(text,r['exit_code']))
    a,at=experiments['experiment-pipeline'];b,bt=experiments['experiment-serial']
    if at!=bt:raise ValueError('controlled baseline changed the architectural retirement stream')
    for k in range(3):
        if not a[k][0]<b[k][0] or a[k][1]<1 or b[k][1]!=0:raise ValueError('controlled issue capacity experiment failed')
        counts[f'matrix=experiment mix={k}']=2
    return dict(sorted(counts.items())),{str(k):{'pipeline_cycles':a[k][0],'serial_cycles':b[k][0],'same_full_trace_events':len(at[k]),'same_memory_stall_cycles':a[k][2]} for k in range(3)}
def check(record=None):
    r=record if record is not None else json.loads(RESULT.read_text())
    if r.get('status')!='pass' or r.get('cpu')!=2 or r['source_hashes']!=sources() or (HERE/(TOP+'.sv')).read_text()!=bench():raise ValueError('stale CPU2 source identity')
    for name,file in VARIANTS.items():
        if (HERE/file).read_text()!=variant(name):raise ValueError('controlled variant differs from documented production delta')
    cells,experiments=reduce(r)
    if r['cells']!=cells or r['defined']!=447 or r['unhit']!=[] or r['experiments']!=experiments or r['requirements']!=list(IDS):raise ValueError('CPU2 report differs from raw evidence')
    print('PASS CPU02 backlog3: 444 measured cells, 3 identical-trace controlled experiments, exact checker/RTL negatives and repair')
    return r

def publish(r):
    path=STAGE/'verification/requirements.json';d=json.loads(path.read_text());report=E.rel(RESULT)
    for row in d['requirements']:
        if row['id'] not in IDS:continue
        cells=sorted(k for k in r['cells'] if k.startswith('matrix='+IDS[row['id']]+' '))
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=report,detail='Complete-core recovery/ownership/resource and identical-image timing products; live stage witnesses, independent ISA/accepted-transaction/byte-memory checking; controlled serial-issue baseline with identical endpoints and complete retirement streams; exact negatives and repair.')],interaction_evidence=[dict(interaction=i,path=report,required_cells=cells,hit_cells=cells) for i in row['required_interactions']])
    path.write_text(json.dumps(d,indent=2)+'\n')
def run(tool):
    prepare();bound=sources();builds=[E.build(2,n,tool,files(n),TOP,FLAGS) for n in ['core','serial','bad-kill']];mapping={b['name']:b for b in builds}
    runs=[E.run(2,n,mapping[b],a) for n,b,a,_ in PLAN]
    r=dict(schema_version=1,status='pass',cpu=2,source_hashes=bound,requirements=list(IDS),builds=builds,runs=runs,defined=447,unhit=[],scope='Six original requirement rows. No CPU2 full-stage graduation, reset-mask or sequential formal closure is claimed.')
    r['cells'],r['experiments']=reduce(r)
    if sources()!=bound:raise ValueError('sources changed during CPU2 campaign')
    RESULT.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');publish(check())
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('mode',choices=['run','check']);p.add_argument('--verilator',default='verilator');a=p.parse_args()
    if a.mode=='run':run(a.verilator)
    else:check()
