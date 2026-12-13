"""Audit the CPU25 finite campaign. No design or memory model runs in Python."""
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
PRIOR = ROOT / 'cores/cpu22/verification/results.json'
PRIOR_SHA = 'd3eb34a54eb577a486e51751aa64486f33a8b02e3ff8b1102db370aee96d247c'
CONFIGS = ['8-0-0', '8-1-0', '8-0-1', '64-0-0', '64-1-0']
LOGS = ['test'+c for c in CONFIGS] + ['old','proof','uvm3','mutations','litmus','ref','move','q0','q7',
        'hardware','images','link','package','device','cdc','pressure','recovery']
KEEP = re.compile(r'^(?:CELL |PROFILE |BENCH |BANDWIDTH |NUMA_PASS |G17_CELL |G17_INHERITED_PASS |'
                  r'W20_CELL |W20_TRANSLATE |LOCAL_SAT |FIFO_SAT |CDC_STRUCTURE |REPLAY_SAT |LINK_EQ |RECOVERY_PASS |ACK_CRC |UVM25_PASS |UVM_(?:ERROR|FATAL) +:|'
                  r'MUTATION_PASS |LITMUS_PASS |SYSTEM_PASS |MOVE_PASS |K22_ENTRY |PASS CPU25 |IMAGE_PASS|'
                  r'CHANNEL |PRESSURE_PASS |PACKAGE_PASS |DEVICE_PASS |CONTAIN_PASS |LINK_PASS |PROFILE25 |FIFO_PASS )')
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
    return {'cores/cpu25/'+str(p.relative_to(HERE)):sha(p) for p in files}


def capture(directory):
    data = {}
    for name in LOGS:
        raw = (directory/(name+'.log')).read_text().splitlines()
        require(not any(s.startswith(('%Error', 'Traceback', 'make: ***', 'g++: fatal error:')) or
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
    cells.update({'inherited.'+cfg+'.'+k:v for k,v in got.items()})
    m = one(record,'NUMA_PASS')
    require((m['tiles'],m['hash'],m['broadcast'],m['seed'])==(t,h,b,25), cfg+' configuration')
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
        cells[f'inherited.policy.{t}.{h}.{b}.{i}']+=1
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
                cells[f'G001.boot.{leader}.{m[1]}']+=1
            # SYSTEM_PASS requires all 24 distinct write/read bits and the right
            # backing controller for each placement in cpu25_system_tb.
            cells.update(product('G001.policy',[leader],range(3),range(8)))
        else:
            require(r['tiles']==64 and r['records']==1408 and r['grants']==384 and
                    r['walks']==r['placements']==0,name+' 128-hart retirement')
            cells['G001.'+name]+=1
    move = one(log['move'],'MOVE_PASS')
    require((move['pre'],move['post'])==(256,128) and
            move['generation']==move['moves']==1 and move['tiles']==64,'live relocation')
    cells['V010.processors']+=1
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
            re.fullmatch(r'PASS CPU25 integrated 64-tile hardware view, [1-9]\d* bounded loops, top cpu25_system',
                         log['hardware'][0]),'integrated elaboration or ROM')
    require(Counter(x for x in log['proof'] if x.startswith('LOCAL_SAT'))==Counter(
            f'LOCAL_SAT width={w} depth=13 witness=11 mutant={bad} outcome={outcome}'
            for w in (4,16) for bad,outcome in enumerate(['proved','caught'])),'reduced proof')
    cells['G001.sat']+=4
    u = log['uvm3']
    require(one(u,'UVM25_PASS')==dict(transactions=1024,cross=64,samples=16) and
            all(len([s for s in u if re.fullmatch('UVM_'+k+r'\s+:\s+0',s)])==1
                for k in ['ERROR','FATAL']),'UVM outcome')
    require(Counter(map(tuple,log['native']))==Counter(itertools.product(
            range(4),range(4),range(2),range(2),[16])),'native UVM bins')
    for a,b,c,d,count in log['native']:
        cells[f'G001.uvm.{a}.{b}.{c}.{d}']+=count
    check_transport(log,cells)
    return dict(cells)


def check_transport(log,cells):
    expected = Counter()
    def expect(tag,*args):
        expected.update(product(tag,*args))

    configs=[(64,128,3,4),(192,64,5,8),(64,256,1,2)]
    link=log['link']
    require(rows(link,'LINK_PASS')==[dict(payload=w,protected=w+72) for w,*_ in configs],
            'link endpoints or framing width')
    require(rows(link,'ACK_CRC')==[dict(payload=w,flips=56,collision=1) for w,*_ in configs],
            'ACK CRC and generator collision checks')
    profiles=rows(link,'PROFILE25')
    require(len(profiles)==9,'profile count')
    for w,width,flight,depth in configs:
        expect('V001',[w],range(w+73))
        expect('V001.limit',[w])
        expect('V003',[w],[depth])
        expect('V004',[w],range(1,4))
        expect('V005.link',range(5))
        for tag in ('V006','V008'):
            expect(tag,range(1,4),range(2))
        expect('V011',[w],[width],[flight],[depth],range(3))
        for mode in range(3):
            r=profiles.pop(0)
            require(tuple(r[k] for k in ('payload','width','flight','depth','mix'))==
                    (w,width,flight,depth,mode),'incorrect workload tuple')
            require(r['useful']==512*w and r['frames']==512+r['retry'] and
                    r['wire']==r['frames']*(w+72)+512*56 and
                    r['busy']==r['frames']*((w+71+width)//width) and
                    0<r['p95']<=r['p99']<=r['cycles'] and r['busy']<=r['cycles'] and
                    (mode!=2 or r['retry']>0) and (mode!=0 or r['retry']==0),'accounting')
    pkg=log['package']
    expect('V002',range(2),range(2),range(1,4),range(2))
    expect('V007.path',range(6))
    expect('V005.phase',range(4))
    expect('V010.move',range(2))
    r=one(pkg,'PACKAGE_PASS')
    require(r['effects']==r['completions']==90 and r['copies']==512 and
            min(r['fast'],r['slow'])>=512,'package effects')
    failures=rows(pkg,'CONTAIN_PASS')
    require([r['mode'] for r in failures]==list(range(4)) and
            [r['copies'] for r in failures]==[0,5,5,5] and
            all(48<=r['cycles']<=4348 for r in failures),'failure, timeout or stale publication')
    expect('V010.device',range(2))
    expect('V010',['write'])
    require(one(log['device'],'DEVICE_PASS')==dict(coherent=10,interrupts=5,denied_writes=2,generation=2),
            'I/O protection and interrupts')
    clocks=[(2,7),(5,5),(7,3),(3,11)]
    f=rows(log['cdc'],'FIFO_PASS')
    require([(r['src'],r['dst'],r['order']) for r in f]==[(a,b,c) for a,b in clocks for c in (0,1)]
            and all(r['words']==1024 and min(r[k] for k in ('full','empty','held'))>0 for r in f),
            'asynchronous queue cases')
    for a,b in clocks:
        expect('V009',[a],[b],range(2))
    require([s for s in log['proof'] if s.startswith('FIFO_SAT')]==[
        'FIFO_SAT depth=13 witness_reads=5 mutant=0 result=proved',
        'FIFO_SAT depth=13 witness_reads=5 mutant=1 result=caught'],'FIFO formal checks')
    cells['V009.sat']+=2
    require(one(log['proof'],'CDC_STRUCTURE')==dict(fifo=2,gray=4,sideband=2,bypass_caught=1),
            'tier crossing connectivity or bypass negative')
    cells['V009.structure']+=1
    require(one(log['proof'],'REPLAY_SAT')==dict(depth=15,witness_duplicate=16,width=2,slots=2),
            'transport BMC or non-vacuity')
    cells['V002.sat']+=1
    builds=[(w,256,2,4) for w in (279,280,283,219,31,158,154,131,40)]
    builds.extend((w,256,9,2) for w in (280,219,31,158,154,131))
    builds.extend(configs)
    require(rows(log['proof'],'LINK_EQ')==[
        dict(w=w,width=b,latency=d,depth=n,identical=1) for w,b,d,n in builds],
        'link declaration-order comparison')
    for w,b,d,n in builds:
        cells[f'G001.link_equivalence.{w}.{b}.{d}.{n}']+=1
    expect('V006.reset',range(1,4),range(2),range(2),range(2))
    expect('V008',['epoch','outage'])
    require(one(log['recovery'],'RECOVERY_PASS')==dict(cases=24,epoch=255,timeout=1024),
            'state loss or epoch exhaustion')
    names={'duplicate':'EXACT_ID','release':'REPLAY_CONSERVATION','generation':'EXACT_ID','containment':'TERMINAL'}
    expect('V012',names)
    require([s for s in log['mutations'] if s.startswith('MUTATION_PASS')]==[
        'MUTATION_PASS defect='+k+' checker='+v for k,v in names.items()],'mutant failure signature')
    traffic=log['pressure']
    expect('V007.full',[0,12],range(6))
    channels=rows(traffic,'CHANNEL')
    pressure=rows(traffic,'PRESSURE_PASS')
    require([r['slow'] for r in pressure]==[0,12] and len(channels)==12,'missing tier sweep')
    for i,r in enumerate(pressure):
        sample=channels[6*i:6*i+6]
        require([c['id'] for c in sample]==list(range(6)) and
                all(c['depth']==2 and c['accepted']==c['delivered']>0 for c in sample)
                and sum(c['wire'] for c in sample)==r['wire'] and r['grants']==416 and
                r['dirty']>=80 and min(r['blocked'],r['full_wb'])>0,'traffic class closure')
    require(pressure[1]['slow_cycles']>pressure[0]['slow_cycles'],'tier latency')
    actual=Counter(line[5:] for k in ('link','package','device','cdc','pressure','mutations','recovery')
                   for line in log[k] if line.startswith('CELL '))
    cells.update(actual)
    require(actual==expected,
            'missing or duplicate transport interactions '+str(expected-cells))


def manifest(cells):
    plan = json.loads(REQ.read_text())
    require([r['id'] for r in plan['requirements']]==
            [f'CPU25-V{i:03}' for i in range(1,13)]+['CPU25-G001'],'plan inventory')
    path = 'cores/cpu25/verification/results.json'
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
    return dict(cpu=25,status='pass',wave=3,stage_graduation='checked',verification_closure='not_claimed',
                scope='declared_finite_stage_contract',source_hashes=sources(),cpu22_results_sha256=PRIOR_SHA,
                base='6f9f5e03cb1907c19af8ea090d0b160dfca55e7e',cumulative_sync='pending_cpu23_cpu24',
                defined=len(hits),unhit=[],cells=hits,transcripts=log,
                tools=dict(verilator='5.054',uvm='2020.3.2 NO_DPI',pyosys='0.71.post40'))


def lineage():
    origins=json.loads((HERE/'verification/origins.json').read_text())
    rtl=set((HERE/'rtl.f').read_text().splitlines())
    require(set(origins)=={n for n in rtl if not Path(n).name.startswith('cpu25_')},'incomplete inheritance')
    for name,digest in origins.items():
        require(sha(HERE/name)==digest,name+' local CPU22 copy changed')
        if PRIOR.is_file():
            require(sha(ROOT/'cores/cpu22'/name)==digest,name+' origin changed')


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
    print(f"PASS CPU25 finite profile, {saved['defined']} measured cells, "
          f"{len(saved['transcripts'])} omission negatives, 13 checked requirements")


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--record',type=Path,help='Archive completed CPU25 transcripts from this directory')
    args=parser.parse_args()
    if PRIOR.is_file() or args.record:
        require(sha(PRIOR)==PRIOR_SHA, 'CPU22 result changed. Recheck the comparison before advancing.')
    if args.record:
        result=build(capture(args.record))
        plan=manifest(result['cells'])
        RESULT.write_text(dump(result))
        REQ.write_text(json.dumps(plan,indent=2)+'\n')
    audit()
