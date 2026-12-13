"""Audit the CPU22 finite campaign. No design or memory model runs in Python."""
import argparse
import copy
import hashlib
import itertools
import json
from collections import Counter
from pathlib import Path
import re

HERE = Path(__file__).resolve().parents[1]
ROOT = HERE.parents[1]
RESULT = HERE / 'verification/results.json'
REQ = HERE / 'verification/requirements.json'
PRIOR = ROOT / 'cores/cpu21/graduation/results.json'
PRIOR_SHA = '0f54710c81862449846a8c610a493579507142ea76a4c20eed7b5dee965be1ca'
CONFIGS = ['8-0-0', '8-1-0', '8-0-1', '64-0-0', '64-1-0']
LOGS = ['test'+c for c in CONFIGS] + ['old','proof','uvm3','mutations','litmus','ref','move','q0','q7','hardware','images']
KEEP = re.compile(r'^(?:CELL |PROFILE |BENCH |BANDWIDTH |NUMA_PASS |G17_CELL |G17_INHERITED_PASS |'
                  r'W20_CELL |W20_TRANSLATE |LOCAL_SAT |UVM22_PASS |UVM_(?:WARNING|ERROR|FATAL) +:|'
                  r'MUTANT |LITMUS_PASS |SYSTEM_PASS |MOVE_PASS |K22_ENTRY |PASS CPU22 |IMAGE_PASS)')
CROSS = re.compile(r"matrix\.all_pairs\.<nodes\[(\d+)\],nodes\[(\d+)\],threads\[(\d+)\],operations\[(\d+)\]>' (\d+)$")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def dump(data):
    return json.dumps(data, indent=2, sort_keys=True)+'\n'


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def sources():
    files = [HERE/'Makefile', HERE/'verification.md', *HERE.glob('*.f'), HERE/'tops.mk']
    for folder in ['rtl','tb','verification','kernel']:
        files.extend(p for p in (HERE/folder).rglob('*')
                     if p.suffix in {'.sv','.svh','.py','.mk','.sh','.S','.c','.hex'} or p.name in ('pinned.json','origins.json'))
    return {'cores/cpu22/'+str(p.relative_to(HERE)):sha(p) for p in files}


def capture(directory):
    data = {}
    for name in LOGS:
        raw = (directory/(name+'.log')).read_text().splitlines()
        require(not any(s.startswith(('%Error', 'Traceback', 'make: ***')) or
                        ('%Fatal:' in s and not s.startswith('MUTANT ')) for s in raw), name+' failed')
        data[name] = [s for s in raw if KEEP.match(s)]
    data['native'] = [list(map(int, m.groups())) for s in (directory/'uvm.dat').read_text().splitlines()
                      if (m := CROSS.search(s))]
    return data


def rows(lines, label):
    return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)\b', line)}
            for line in lines if line.startswith(label+' ')]


def one(lines, label):
    values = rows(lines, label)
    require(len(values)==1, label+' multiplicity')
    return values[0]


def product(tag, *args):
    return {tag+'.'+'.'.join(map(str,values)) for values in itertools.product(*args)}


def memory(record, cfg, cells):
    t,h,b = map(int,cfg.split('-'))
    four = range(4)
    want = {f'V008.rom.{t}', f'V009.{t}'}
    for tag,count in [(1,8),(3,12),(4,8),(10,4),(11,6)]:
        want |= product(f'V{tag:03}',range(count))
    want |= product('V002',four,four,four,range(3))
    for tag in (5,6,7):
        want |= product(f'V{tag:03}',four,four)
    want |= product('V007.amo',(0,1,4,8,12,16,20,24,28),range(3),range(2))
    want |= product('V007.sc',range(2),range(3))
    if h:
        want |= product('V005.edge',four,range(2),four)
    got = Counter(s[5:] for s in record if s.startswith('CELL '))
    require(got==Counter(want), cfg+' missing or duplicate scenario')
    cells.update(got)
    m = one(record,'NUMA_PASS')
    require((m['tiles'],m['hash'],m['broadcast'],m['seed'])==(t,h,b,22), cfg+' configuration')
    require(m['completed']==m['local']+m['remote']==(8886 if t==8 else 12470)
            and m['moves']==22 and m['max']<=16000 and all(x>0 for k,x in m.items()
            if k not in ('hash','broadcast')),cfg+' count or service bound')
    p = one(record,'PROFILE')
    require(p['lock_samples']==12*t and 0<p['lock_p95']<=p['lock_p99']<=m['max']
            and 16<=p['peak_slots']<=64 and p['slot_cycles']>0, 'latency or occupancy')
    benches = rows(record,'BENCH')
    require([x['mode'] for x in benches]==list(range(6)), 'missing policy')
    for i,r in enumerate(benches):
        require(r['local']+r['remote']==r['checks']==128 and r['moves']==[0,1,1,0,4,0][i] and
                r['local']==[0,128,96,0,128,0][i] and 0<r['p95']<=r['p99']<=r['cycles'],'policy accounting')
        cells[f'V011.{t}.{h}.{b}.{i}']+=1
    bw = rows(record,'BANDWIDTH')
    require([(x['striped'],x['operations']) for x in bw]==[(0,128),(1,128)] and
            min(x['cycles'] for x in bw)>0,'bandwidth')
    return m


def inherited(stream,cells):
    pairs = []
    seeds = []
    vm = []
    walks = []
    expected = product('G001',range(2),range(7),(1,8,19))
    for line in stream:
        if line.startswith('G17_CELL '):
            x = one([line],'G17_CELL')
            require(min(x[k] for k in ('records','requests','cycles','loops'))>0,'empty inherited case')
            pairs.append(f"G001.{x['hart']}.{x['kernel']}.{x['n']}")
        if line.startswith('G17_INHERITED_PASS '):
            x = one([line],'G17_INHERITED_PASS')
            require(x['pairs']==21 and Counter(pairs)==Counter(expected),'inherited workload coverage')
            seeds.append(x['seed'])
            cells.update(pairs)
            pairs.clear()
        if line.startswith('W20_CELL '):
            vm.append(line.split()[1])
        if line.startswith('W20_TRANSLATE '):
            x = one([line],'W20_TRANSLATE')
            require(Counter(vm)==Counter(f'{k}_{i}' for k,n in
                     [('fence',36),('join',36),('perm',192),('walk',18),('warm',8)]
                     for i in range(n)),'VM coverage')
            require(x['queries']==x['completions']+x['kills']==540 and min(x.values())>0,'VM accounting')
            walks.append(x['seed'])
            cells.update('G001.vm.'+k for k in vm)
            vm.clear()
    require(not vm and not pairs and seeds==[1,42] and walks==[22,71,2026],'seed coverage')


def system(log,cells):
    for name in ['ref','move','q0','q7']:
        lines = log[name]
        r = one(lines,'SYSTEM_PASS')
        require(r['grants']==r['local']+r['remote'] and min(r[k] for k in
                ('columns','refresh','forwards','local','remote','cycles','records'))>0,name+' accounting')
        if name.startswith('q'):
            leader = int(name[-1])
            entries = [re.fullmatch(r'K22_ENTRY h=(\d) cycle=(\d+) pc=([0-9a-f]+)',s)
                       for s in lines if s.startswith('K22_ENTRY')]
            symbols = json.loads((HERE/'kernel/pinned.json').read_text())['symbols']
            require(r['tiles']==4 and r['leader']==leader and r['walks']>0 and r['placements']==24
                    and sorted(int(m[1]) for m in entries)==list(range(8)),name+' SMP placement')
            for m in entries:
                key = 'start_kernel' if int(m[1])==leader else 'smp_callin'
                require(int(m[3],16)==symbols[key] and 0<int(m[2])<r['cycles'],name+' entry')
                cells[f'V008.boot.{leader}.{m[1]}']+=1
            # SYSTEM_PASS requires all 24 distinct write/read bits and the right
            # backing controller for each placement in cpu22_system_tb.
            cells.update(product('V008.policy',[leader],range(3),range(8)))
        else:
            require(r['tiles']==64 and r['records']==1408 and r['grants']==384 and
                    r['walks']==r['placements']==0,name+' 128-hart retirement')
            cells['G001.'+name]+=1
    move = one(log['move'],'MOVE_PASS')
    require(move['pre']+move['post']==384 and min(move['pre'],move['post'])>0 and
            move['generation']==move['moves']==1 and move['tiles']==64,'live relocation')
    cells['V006.processors']+=1
    isa = one(log['litmus'],'LITMUS_PASS')
    require(isa['messages']==isa['harts']==8 and isa['amos']>=32 and isa['records']>=304
            and isa['remote']>0 and (isa['sb'] | isa['sb']>>4)&15==15,'ISA litmus')
    cells['V007.isa']+=1


def measure(log):
    require(set(log)==set(LOGS)|{'native'},'transcript inventory')
    cells = Counter()
    summaries = {c:memory(log['test'+c],c,cells) for c in CONFIGS}
    require(summaries['8-0-0']['probes']<summaries['8-0-1']['probes'],'broadcast comparison')
    inherited(log['old'],cells)
    system(log,cells)
    require(log['images']==['IMAGE_PASS'] and len(log['hardware'])==1 and
            re.fullmatch(r'PASS CPU22 integrated 64-tile hardware view, [1-9]\d* bounded loops, top cpu22_system',
                         log['hardware'][0]),'integrated elaboration or ROM')
    require(Counter(log['proof'])==Counter(
            f'LOCAL_SAT width={w} depth=13 witness=11 mutant={bad} outcome={outcome}'
            for w in (4,16) for bad,outcome in enumerate(['proved','caught'])),'reduced proof')
    cells['G001.sat']+=4
    u = log['uvm3']
    require(one(u,'UVM22_PASS')==dict(transactions=1024,cross=64,samples=16) and
            all(len([s for s in u if re.fullmatch('UVM_'+k+r'\s+:\s+0',s)])==1
                for k in ['ERROR','FATAL']),'UVM outcome')
    require(Counter(map(tuple,log['native']))==Counter(itertools.product(
            range(4),range(4),range(2),range(2),[16])),'native UVM bins')
    for a,b,c,d,count in log['native']:
        cells[f'G001.uvm.{a}.{b}.{c}.{d}']+=count
    reasons = dict(LOST='DOMAIN_CONSERVATION',EARLY='ORACLE_EARLY_ACK',
                   ROUTE='ORACLE_HOME',SKIP='EARLY_SHOOTDOWN')
    for s in log['mutations']:
        m = re.fullmatch(r'MUTANT tiles=(8|64) fault=(\w+) \[\d+\] %Fatal: .*: (\w+)',s)
        require(m and reasons.get(m[2])==m[3],'wrong mutation failure')
        cells[f'V012.{m[1]}.{m[2]}']+=1
    require(len(log['mutations'])==8 and all(cells[c]==1 for c in
            product('V012',(8,64),reasons)),'mutation multiplicity')
    return dict(cells)


def manifest(cells):
    plan = json.loads(REQ.read_text())
    require([r['id'] for r in plan['requirements']]==
            [f'CPU22-V{i:03}' for i in range(1,13)]+['CPU22-G001'],'plan inventory')
    path = 'cores/cpu22/verification/results.json'
    for row in plan['requirements']:
        key = row['id'].split('-')[1]+'.'
        hits = sorted(k for k,v in cells.items() if k.startswith(key) and v>0)
        require(hits, key+' empty')
        row['status']='checked'
        row['open']=[]
        row['evidence']=[x for x in row['evidence'] if x['kind']=='source'] + [
            dict(kind='coverage',path=path,detail='Finite checks and measured cells in validation.md, audited by verification/report.py.')]
        row['interaction_evidence']=[dict(interaction=x,required_cells=hits,hit_cells=hits,path=path)
                                     for x in row['required_interactions']]
    return plan


def build(log):
    hits = measure(log)
    return dict(cpu=22,status='pass',wave=3,stage_graduation='checked',verification_closure='not_claimed',
                scope='declared_finite_stage_contract',source_hashes=sources(),cpu21_results_sha256=PRIOR_SHA,
                defined=len(hits),unhit=[],cells=hits,transcripts=log,
                tools=dict(verilator='5.054',uvm='2020.3.2 NO_DPI',pyosys='0.71.post40'))


def lineage():
    origins = json.loads((HERE/'verification/origins.json').read_text())
    rtl = (HERE/'rtl.f').read_text().splitlines()
    require(set(origins)=={n for n in rtl if not Path(n).name.startswith('cpu22_')},'incomplete inheritance')
    require(len(origins)==76 and sum(e['adapted'] for e in origins.values())==8,'origin counts')
    for name,info in origins.items():
        require((sha(HERE/name)!=info['sha256'])==info['adapted'],name+' local copy status')
        if PRIOR.is_file():
            original = (ROOT/'cores/cpu21'/info['source']).resolve()
            require(original.is_relative_to(ROOT/'cores/cpu21') and sha(original)==info['sha256'],
                    name+' CPU21 origin changed')


def audit():
    lineage()
    saved = json.loads(RESULT.read_text())
    require(saved==build(saved['transcripts']),'stale source, prerequisite or measured cell')
    require(manifest(saved['cells'])==json.loads(REQ.read_text()),'requirements disagree with measured hits')
    # Deliberately remove one executed check from every campaign family.
    for k in saved['transcripts']:
        bad = copy.deepcopy(saved['transcripts'])
        bad[k].pop(0)
        try:
            measure(bad)
        except (ValueError,KeyError,IndexError):
            continue
        raise ValueError('accepted omitted evidence in '+k)
    print(f"PASS CPU22 finite profile, {saved['defined']} measured cells, "
          f"{len(saved['transcripts'])} omission negatives, 13 checked requirements")


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--record',type=Path,help='Archive completed CPU22 transcripts from this directory')
    args=parser.parse_args()
    if PRIOR.is_file() or args.record:
        require(sha(PRIOR)==PRIOR_SHA, 'CPU21 result changed. Recheck the comparison before advancing.')
    if args.record:
        result=build(capture(args.record))
        plan=manifest(result['cells'])
        RESULT.write_text(dump(result))
        REQ.write_text(json.dumps(plan,indent=2)+'\n')
    audit()
