#!/usr/bin/env python3
"""Run/check CPU3 FENCE.I against cached, buffered and in-flight old code."""
from __future__ import annotations
import argparse,importlib.util,itertools,json,re
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[3];STAGE=HERE.parents[1]
spec=importlib.util.spec_from_file_location('early3_evidence',ROOT/'tools/early3-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
TOP='cpu03_backlog3_tb';RESULT=HERE/'results.json';FLAGS=['-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PROCASSINIT','-Wno-DECLFILENAME','-Wno-BLKSEQ']
def bench():
    s=(STAGE/'verification/backlog2/core_tb.sv').read_text().split('  task automatic record_cell(')[0].replace('cpu03_backlog2_core_tb',TOP)
    s=s.replace('sd[p]=saved_data[p];se[p]=saved_error[p];', '''if(p==0&&b3_active&&b3_rep==2&&saved_addr[p]==32'(b3_target)&&!b3_released)
      sv[p]=sv[p]&&(b3_timing==0?dbg.maintenance:dut.system_i.maintenance_q==3);
    sd[p]=saved_data[p];se[p]=saved_error[p];''')
    s=s.replace("current_matrix==10&&retired.pc==32'(stop_pc)","current_matrix==10&&retired.pc==32'(b3_target)&&retired.rd_wdata==21")
    s=s.replace('logic [15:0] decode_in;','logic [15:0] decode_in=0;').replace('error_i_addr,error_d_addr,fault_pc,fault_tval;','error_i_addr=0,error_d_addr=0,fault_pc,fault_tval;')
    s=s.replace("remaining[p]<=p==0&&qa[p]==32'(second_base)?second_delay:delay;","remaining[p]<=p==1&&b3_rep!=0&&!dw?13:(p==0&&qa[p]==32'(second_base)?second_delay:delay);")
    return s+(HERE/'cases.sv.inc').read_text()
def mutation():
    s=(STAGE/'rtl/cpu03_cache.sv').read_text();a='if (invalidate_q) valid_q[scan_q] <= 0;'
    if s.count(a)!=2:raise ValueError('cache maintenance anchors changed')
    return s.replace(a,'if (invalidate_q && !READ_ONLY) valid_q[scan_q] <= 0;')
def files(mode):
    f=[E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]
    if mode=='bad-invalidate':f=[E.rel(HERE/'missing_icache_invalidate.sv') if p.endswith('/cpu03_cache.sv') else p for p in f]
    return f+[E.rel(STAGE/'tb/cpu03_ref_pkg.sv'),E.rel(HERE/(TOP+'.sv'))]
def sources():
    p={ROOT/'tools/early3-evidence.py',STAGE/'rtl.f',STAGE/'verification/backlog2/core_tb.sv',STAGE/'verification.md',STAGE/'verification/contract.md'}
    p.update(HERE/n for n in ('run.py','test_archive.py','README.md','cases.sv.inc'))
    for mode in ('core','bad-invalidate'):p.update(ROOT/f for f in files(mode))
    return {E.rel(x):E.sha(x) for x in sorted(p)}
def inventory():return {f'kind={k} representation={r} timing={t}':1 for k,r,t in itertools.product(range(3),range(3),range(2))}
def parse(text,code=0):
    E.positive(text,code);cells={};compared=0
    for l in text.splitlines():
        if not l.startswith('CPU03_B3_CELL '):continue
        m=re.fullmatch(r'CPU03_B3_CELL (kind=([0-2]) representation=([0-2]) timing=([01])) hits=1 compared=(\d+) stores=1 fences=1 new=1 old=([01])',l)
        if not m or m[1] in cells:raise ValueError('invalid/duplicate FENCE.I interaction')
        if int(m[5])!=[18,25,26][int(m[3])] or int(m[6])!=int(m[3]=='0'):raise ValueError('incorrect old/new instruction retirement witness')
        cells[m[1]]=1;compared+=int(m[5])
    if cells!=inventory() or compared!=414 or re.findall(r'^CPU03_B3_PASS cells=(\d+) compared=(\d+)$',text,re.M)!=[('18','414')]:raise ValueError('incomplete FENCE.I product')
    return cells
PLAN=[('positive','core',[],None),('negative-observation','core',['+CORRUPT_FENCE'],'CORE_RETIRE'),('negative-invalidate','bad-invalidate',[],'CORE_RETIRE'),('repair','core',[],None)]
def reduce(record):
    if [b['name'] for b in record['builds']]!=['core','bad-invalidate'] or len(record['runs'])!=len(PLAN):raise ValueError('wrong exact build/run inventory')
    builds={b['name']:b for b in record['builds']};cells=Counter()
    for b in builds.values():E.validate_build(b,3,b['name'],files(b['name']),TOP,FLAGS)
    for r,(name,mode,args,neg) in zip(record['runs'],PLAN):
        t=E.validate_run(r,builds[mode],3,name,args)
        if neg:E.negative(t,r['exit_code'],neg)
        else:cells.update(parse(t,r['exit_code']))
    return dict(sorted(cells.items()))
def check(record=None):
    r=json.loads(RESULT.read_text()) if record is None else record
    if r.get('status')!='pass' or r.get('cpu')!=3 or r['source_hashes']!=sources() or (HERE/(TOP+'.sv')).read_text()!=bench() or (HERE/'missing_icache_invalidate.sv').read_text()!=mutation():raise ValueError('stale CPU3 source/variant')
    if r['cells']!=reduce(r) or r['defined']!=18 or r['unhit']!=[] or r['requirements']!=['CPU03-V010']:raise ValueError('CPU3 report differs from raw evidence')
    print('PASS CPU03 backlog3: 18 FENCE.I interactions, 414 comparisons, actual stale-invalidation rejection and repaired replay');return r

def publish(r):
    p=STAGE/'verification/requirements.json';d=json.loads(p.read_text());path=E.rel(RESULT);cells=sorted(r['cells'])
    for row in d['requirements']:
        if row['id']!='CPU03-V010':continue
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=path,detail='Full-core self-modifying code: compressed halfword, upper-halfword replacement and whole-word replacement against cached, buffered and in-flight old representations at two fence timings; independent retirement and backing-memory checks; live nonvacuity witnesses; missing-invalidation RTL and observation negatives, then unmodified repair replay.')],interaction_evidence=[dict(interaction=i,path=path,required_cells=cells,hit_cells=cells) for i in row['required_interactions']])
    p.write_text(json.dumps(d,indent=2)+'\n')
def run(tool):
    (HERE/(TOP+'.sv')).write_text(bench());(HERE/'missing_icache_invalidate.sv').write_text(mutation());bound=sources()
    builds=[E.build(3,n,tool,files(n),TOP,FLAGS) for n in ['core','bad-invalidate']];mapping={b['name']:b for b in builds}
    runs=[E.run(3,n,mapping[b],a) for n,b,a,_ in PLAN]
    r=dict(schema_version=1,cpu=3,status='pass',source_hashes=bound,requirements=['CPU03-V010'],builds=builds,runs=runs,defined=18,unhit=[],scope='CPU03-V010 only; no physical, full-stage or sequential formal signoff is asserted.')
    r['cells']=reduce(r)
    if sources()!=bound:raise ValueError('CPU3 sources changed during execution')
    RESULT.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');publish(check())
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('mode',choices=['run','check']);p.add_argument('--verilator',default='verilator');a=p.parse_args()
    if a.mode=='run':run(a.verilator)
    else:check()
