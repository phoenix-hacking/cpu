"""Rebuild the finite full-platform obligations from measured summaries."""
from collections import Counter
from copy import deepcopy
from graphlib import TopologicalSorter
from itertools import product
from pathlib import Path
from statistics import median
import argparse
import hashlib
import json
import re

from measure import G, OBJ, SEEDS, VM_SEEDS, MIX, LOADS, SOURCES, TOPS, built
from mutate import CASES
from guest import digest

ARCHIVE = G/'results.json'
PIN = G/'kernel/pinned.json'
PRIOR = [Path('verification/results.json'), Path('verification/wave3/results.json')]
PREFIX = 'cores/cpu21/'
ORIGIN = G/'upstream.json'


def read(path):
    return json.loads(path.read_text())


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sources():
    files = set(PRIOR + [Path('rtl.f'), Path('tb/cpu21_history.sv'), Path('rtl/mesh/cpu21_mesh_cache.sv'),
                         Path('verification/hierarchy.mk'), *map(Path, SOURCES)])
    files.update(p for p in G.rglob('*') if p.is_file() and p != ARCHIVE and
                 p.suffix in {'.py','.sv','.svh','.sh','.dts','.c','.mk','.f','.json'})
    core = Path('rtl.f').read_text().splitlines()
    require(len(SOURCES) == len(set(SOURCES)) and SOURCES[:len(core)] == core, 'platform file list')
    require(set(SOURCES)-set(core)-{'rtl/mesh/cpu21_mesh_arb.sv'} == set(read(ORIGIN)['rtl']),
            'inherited RTL inventory')
    require(all(p.resolve() == Path.cwd()/p for p in files), 'nonlocal source')
    return {PREFIX+str(p): digest(p) for p in sorted(files)}


def rows(lines,tag,names):
    names=names.split()
    pattern = re.compile(tag+"".join(" "+name+r"=(\d+)" for name in names))
    for line in lines:
        if line.startswith(tag+" "):
            m = pattern.fullmatch(line)
            require(m,line)
            yield tuple(map(int,m.groups()))


def one(lines,tag,names):
    r=list(rows(lines,tag,names))
    require(len(r)==1,"expected one "+tag)
    return r[0]


def cell(cells,v,*indices,n=1):
    require(n>0,"empty cell")
    name=f"V{v:03}."+".".join(str(x) for x in indices)
    cells[name]+=n


def protocol_graph():
    # An arc A -> B says that A may remain occupied until B accepts.
    # A directed edge includes its reserved receiver FIFO slot. The
    # elastic register never waits for unreserved receiver capacity.
    graph = {}

    def waits(a,b):
        graph.setdefault(a,set())
        graph.setdefault(b,set()).add(a)

    for c,s,t in product(range(4),range(16),range(16)):
        path = [(c,"in",s)]
        x,y = s%4,s//4
        while x!=t%4:
            step = x+(1 if x<t%4 else -1)
            path.append((c,4*y+x,4*y+step))
            x = step
        while y!=t//4:
            step = y+(1 if y<t//4 else -1)
            path.append((c,4*y+x,4*step+x))
            y = step
        path.append((c,t,"out"))
        for left,right in zip(path,path[1:]):
            waits(left,right)
    require(len(graph)==320 and sum(map(len,graph.values()))==720,"network resources")
    for t in range(16):
        home = ("home",t)
        reply = ("reply",t)
        bridge = ("reserved",t)
        waits((0,t,"out"),home)
        waits(home,(1,"in",t))
        waits(home,(3,"in",t))
        waits(home,(2,t,"out"))
        waits((1,t,"out"),reply)
        waits((3,t,"out"),bridge)
        waits(bridge,reply)
        waits(reply,(2,"in",t))
        # A home can wait for a bank, and a reserved bank can wait
        # for the held arbiter. Neither holds a return against a network
        # sink. Controller responses have dedicated, always-ready slots.
        waits(home,('bank',t))
        waits(('bank',t),'arb')
        waits('response',('slot',t))
    waits('arb','controller')
    for ch in range(2):
        waits('controller',('command',ch))
        waits(('command',ch),'response')
    order = list(TopologicalSorter(graph).static_order())
    require(len(order)==405 and sum(map(len,graph.values()))==901, 'resource inventory')
    return dict(resources=len(order),dependencies=sum(map(len,graph.values())),acyclic=True)


def pressure(lines,seed,cells):
    require(len(lines)==37 and list(rows(lines,"P19_RMW","lane fn"))==
            list(product(range(3),(0,1,4,8,12,16,20,24,28))),"RMW matrix")
    require(one(lines,"P19_LRSC","success failure")== (2,6),"LR/SC")
    counts = list(rows(lines,"P19_CLASS","kind stalled"))
    require([k for k,n in counts]==list(range(8)) and all(n>0 for k,n in counts),"joint pressure")
    result = one(lines,"P19_PASS","seed requests packets full stalled joint evictions dirty clean irq worst cycles")
    n,requests,packets,full,held,joint,evicted,dirty,clean,irq,worst,cycles = result
    # 98 single-operation probes precede the measured traffic. Only the
    # stress window contributes class hits, stalls, and home activity.
    require(n==seed and requests==16*48 and 0<joint<=min(full,held)<=max(full,held)<cycles<200000
            and 0<evicted<=dirty+clean and min(clean,dirty,irq)>0 and 0<worst<8192 and
            sum(k for _,k in counts)<packets and packets>3*requests+2*(dirty+clean)+irq,
            "home service")
    for k,n in counts:
        cell(cells,7,"full","pending","blocked",k,n=n)
    for lane,fn in rows(lines,"P19_RMW","lane fn"):
        cells[f"G001.rmw.{lane}.{fn}"]+=1
    cells["G001.lrsc"]+=8


def restart(lines,cells):
    pairs = [(s,d) for s in range(16) for d,ok in enumerate((s%4!=0,s%4!=3,s>=4,s<12)) if ok]
    expected = [(s,d,c,p,2) for (s,d),c,p in product(pairs,range(4),range(6))]
    require(list(rows(lines,"R19_PHASE","src dir vc phase sides"))==expected and len(lines)==1153,
            "retrain cross")
    turns,n,f,r,cycles = one(lines,"R19_PASS","rotations packets old_flits old_credits cycles")
    require(turns==2304 and n==2*turns and f==r==8*turns and n<cycles<120*turns,"epoch accounting")
    for s,d,c,p,sides in expected:
        for side in range(sides):
            cell(cells,9,"mesh",s,d,c,p,min(p+1,4),side)


def application(lines,config,cells):
    seed,p,gap,turn = config
    nodes = list(rows(lines,"S19_NODE","src served worst w e n s"))
    require(len(lines)==17 and [r[0] for r in nodes]==list(range(16)) and
            all(n==8 and 0<w<8192 for _,n,w,*_ in nodes),"source service")
    names = "seed pattern gap cycles packets hops links busiest peak area full maxq p50 p95 p99 max turns"
    m = one(lines,"S19_LOAD",names)
    _,_,_,cycles,packets,hops,links,busy,peak,area,full,maxq,mid,tail,p99,worst,turns = m
    edges = [v for r in nodes for v in r[3:]]
    for s,_,_,w,e,n,south in nodes:
        require((s%4 or not w) and (s%4!=3 or not e) and (s>=4 or not n) and (s<12 or not south),
                "boundary traffic")
    require(m[:3]==config[:3] and turns==int(bool(turn)) and packets==(638 if p==2 else 608)
            and hops==sum(edges) and busy==max(edges)<cycles and
            links==sum(v>0 for v in edges)==(48,30,24,16)[p-1] and 0<peak<=16
            and 128<=area<=peak*cycles and 0<mid<=tail<=p99<=worst==max(r[2] for r in nodes)
            and 0<maxq<=4 and (maxq==4)==(full>0) and cycles<60000,"application metrics")
    if p==2 and gap==1:
        require(full>0 and peak==16,"hotspot saturation")
    if turn:
        cells["G001.live_retrain"]+=turns
    else:
        cell(cells,11,"smp",p,gap,n=128)
    return cycles


def bank(lines, adaptive):
    row = one(lines, 'G20_BANK', 'adaptive accesses hits issued fills useful trained canceled late unused')
    enabled, accesses, hits, issued, fills, useful, trained, canceled, late, unused = row
    require(enabled==adaptive and 0<hits<accesses and useful<=min(hits,fills) and
            fills+late+canceled==issued and 0<=fills-useful-unused<=64 and trained<=accesses+fills and
            (min(issued,fills,trained)>0 if adaptive else issued==fills==trained==0),
            'full-platform bank totals')
    return accesses


def boots(data):
    pinned = read(PIN)
    require(set(data)=={'artifacts','symbols','compilers','boots'} and
            pinned['linux']=='6.12.60' and data['artifacts']==pinned['artifacts'] and
            data['symbols']==pinned['symbols'], 'guest image or symbols')
    tools = data["compilers"]
    require(tools==pinned["compilers"] and tools["compiler"].startswith("riscv64-linux-gnu-gcc ") and
            tools["linker"].startswith("GNU ld ") and "DTC " in tools["dtc"],"guest toolchain")
    symbols = data["symbols"]
    base = symbols["_start"]
    require(base==0xffffffff80000000 and base<symbols["__bss_start"]<symbols["__bss_stop"]<=base+0xc00000
            and all(base<=v<=symbols["__bss_stop"] for v in symbols.values()) and
            data["artifacts"]["symbols.json"]==hashlib.sha256(
                (json.dumps(symbols,sort_keys=True)+"\n").encode()).hexdigest(),"guest symbol map")
    require(len(data["boots"])==2,"boot orders")
    cells = Counter()
    for leader,lines in zip((0,31),data["boots"]):
        accesses = bank(lines,1)
        require(len(lines)==67 and lines[32].startswith("G20_BANK ") and
                lines[33].startswith('G21_DRAM '), "kernel bank or DRAM record")
        dram(lines, int(leader!=0), accesses, full=True)
        lines = lines[:32]+lines[34:]
        require(len(lines)==65,"kernel event count")
        summary = one(lines,"K19_PASS","leader cycles records grants transfers invalidations walks packets user")
        h0,cycles,total,grants,dirty,invalidations,walks,packets,user = summary
        require(grants==accesses and h0==leader and user==0 and cycles<1500000 and min(dirty,invalidations,walks)>0 and
                walks<grants and packets>=3*grants+2*max(dirty,invalidations),"kernel summary")
        entries = {}
        for line in lines[:32]:
            found = re.fullmatch(r"K19_ENTRY h=(\d+) cycle=(\d+) pc=([0-9a-f]{16})",line)
            require(found,"kernel entry")
            h,cycle = map(int,found.groups()[:2])
            symbol = "start_kernel" if h==leader else "smp_callin"
            require(h in range(32) and h not in entries and int(found[3],16)==symbols[symbol] and
                    (h==leader or leader in entries),"entry PC or role")
            entries[h] = cycle
        records = 0
        for h,line in enumerate(lines[32:-1]):
            hart,m,s,enter,visit,faults,vectors,stop = one([line],"K19_HART","hart m s entry visit relocation vector stop")
            require((hart,m,enter,faults,vectors)==(h,16,entries[h],1,2) and 0<enter<visit<stop<cycles and s>0,
                    "hart entry, relocation, vector or exit")
            records+=m+s
            cells[f"G001.kernel.{leader}.{h}"]+=1
        require(total==records,"retirement count")
    return cells


def measurements(cases):
    """Compare each hart with its direct-map, spread-placement peer of the same policy."""
    out = []
    for i,lines in enumerate(cases):
        def times(case):
            return [c for h,n,c in rows(case,'G20_HART','h loads endcycle')]
        end=times(lines)
        spread=times(cases[2+i%2])
        b=one(lines,'G20_BANK','adaptive accesses hits issued fills useful trained canceled late unused')
        _,accesses,hits,issued,fills,useful,trained,canceled,late,unused=b
        m=one(lines,'G20_MIX','spread adaptive cycles records packets reads walks p50 p95 p99 worst walk50 walk99')
        lost=accesses-hits
        ratios=[v/ref for v,ref in zip(end,spread)]
        d=one(lines,'G21_DRAM',DRAM)
        out.append(dict(map=d[0], live_retrain=bool(MIX[i][2]), transactions=d[1],
                        demand=d[2], speculative=d[3], writebacks=d[4], spread=m[0], adaptive=m[1], total_cycles=m[2], last_retirement=max(end),
                        reads_p50_p95_p99=list(m[7:10]),walks_p50_p99=list(m[11:13]),misses=lost,
                        home_mpki=round(1000*lost/m[3],3),
                        retirements_per_1000_cycles=round(1000*m[3]/m[2],3),
                        useful_per_issue=round(useful/issued,6) if issued else None,
                        outstanding_residents=fills-useful-unused,
                        median_finish_ratio=round(median(ratios),6),
                        hart_finish_ratio=[round(r,6) for r in ratios]))
    return out


DRAM = 'map completed reads spec wb ch0 ch1 peak refresh checked'


def dram(lines, mapping, grants, full=False):
    mode,n,reads,spec,wb,c0,c1,peak,refresh,checked = one(lines,'G21_DRAM',DRAM)
    require(mode==mapping and n==reads+spec+wb and 0<reads<=checked==grants and
            c0+c1==2*n and c0%2==c1%2==0 and 1<=peak<=min(8,n) and refresh>0,
            'DRAM conservation or grant check')
    if full:
        _,access,hits,_,fills,*_ = one(lines,'G20_BANK',
            'adaptive accesses hits issued fills useful trained canceled late unused')
        require(access-hits==reads and spec==fills and min(c0,c1,wb)>0, 'bank versus DRAM')
    return reads,spec,wb,peak


def mixed(cases,cells):
    require(len(cases)==len(MIX),'mixed matrix')
    for (spread,adaptive,rotate),lines in zip(MIX,cases):
        accesses = bank(lines,adaptive)
        reads,spec,wb,peak = dram(lines,rotate,accesses,full=True)
        require(peak==8 and 0<wb<=32 and bool(spec)==bool(adaptive),'mixed high water or evictions')
        m = one(lines,'G20_MIX','spread adaptive cycles records packets reads walks p50 p95 p99 worst walk50 walk99')
        _,_,cycles,retired,packets,loads,walks,p50,p95,p99,worst,w50,w99 = m
        require(m[:2]==(spread,adaptive) and retired==2624 and loads==1664 and
                walks>=384 and accesses==loads+walks+32 and packets>3*accesses and
                0<p50<=p95<=p99<=worst<cycles and 0<w50<=w99<cycles,'mixed traffic')
        harts = list(rows(lines,'G20_HART','h loads endcycle'))
        require(len(lines)==35+rotate and [h for h,n,c in harts]==list(range(32)) and
                all(n==48 and 0<c<=cycles-7 for h,n,c in harts),'mixed retirement')
        if rotate:
            start,end,epoch=one(lines,'G21_RETRAIN','request endcycle epoch')
            require(0<start<end<cycles and epoch==20,'live DRAM retraining')
            cells[f'G001.rotate.{adaptive}']+=1
        for h,n,c in harts:
            cells[f'G001.mixed.{spread}.{adaptive}.{rotate}.{h}']+=n


def inherited(data,cells):
    require(set(data)=={'vm','helper','programs','peer','claim','sc','bank'},'inherited groups')
    def cross(lines,groups):
        expected = [f'W20_CELL {key}_{i}' for key,n in groups.items() for i in range(n)]
        require(sorted(lines)==sorted(expected),'inherited cross')
        for s in expected:
            cells['G001.'+s.split()[1]]+=1
    require(len(data['vm'])==3 and len(data['programs'])==len(data['peer'])==2,'inherited seeds')
    for seed,lines in zip(VM_SEEDS,data['vm']):
        cross(lines[:-1],dict(fence=36,join=36,perm=192,walk=18,warm=8))
        a = one(lines,'W20_TRANSLATE','seed queries completions kills reads stalls restarts merged pwc')
        require(a[:5]==(seed,540,506,34,914) and a[5]>0 and a[6:]==(38,39,1),'VM accounting')
    cross(data['helper'][:-1],dict(pointer=16,policy=32))
    require(data['helper'][-1]=='W20_HELPER checked=60 chains=16 transitions=32','pointer helper')
    for seed,lines in zip((1,42),data['programs']):
        require(len(lines)==43 and lines[-1]==f'G17_INHERITED_PASS seed={seed} pairs=21','program count')
        actual=[]
        for h,k,n,loops,stores,records,requests,cycles in rows(lines,'G17_CELL',
                'hart kernel n loops stores records requests cycles'):
            require(min(loops,records,requests,cycles)>0,'program progress')
            actual.append((h,k,n))
            cells[f'G001.program.{h}.{k}.{n}']+=1
        require(sorted(actual)==list(product(range(2),range(7),(1,8,19))),'program coverage')
    for seed,lines in zip(VM_SEEDS,data['peer']):
        r=one(lines,'N19_SYSTEM','seed tiles harts retired stores reads atomic cycles sent delivered requests probes dirty acks grants')
        require(len(lines)==2 and r[:7]==(seed,16,32,864,96,96,32) and 0<r[7]<60000 and
                r[8:]==(990,990,96,159,127,256,224),'peer publish and acknowledgement')
        require(min(dram(lines,1,224))>0,'peer memory traffic')
        cells[f'G001.peer.{seed}']+=32
    expected=[(t,m,int(m==0),int(m==1),int(m>=2)) for t,m in product((0,7),range(4))]
    require(len(data['claim'])==8 and
            list(rows(data['claim'],'G20_CLAIM','tag mode useful late canceled'))==expected,'claim timing')
    for t,m,*_ in expected:
        cells[f'G001.claim.{t}.{m}']+=1
    require(len(data['bank'])==1 and one(data['bank'],'B21_PASS',
            'accesses dirty requests stalls wrong_key')==(32,16,49,196,1),'dirty persistence and bad reply')
    cases=[(tag,delay,1) for tag,delay in product((0,7),(3,12))]
    require(len(data['sc'])==4 and list(rows(data['sc'],'G21_SC','tag stall resumed'))==cases,
            'failed SC with pending prefetch')
    for tag,delay,_ in cases:
        cells[f'G001.sc.{tag}.{delay}']+=1
    cells['G001.dirty_reloads']=16
    cells['G001.wrong_key']=1


def phase(raw):
    require(set(raw)=={'fabric','load','mix','inherit','controls','uvm'},'campaigns')
    cells=Counter()
    f=raw['fabric']
    require(set(f)=={'pressure','restart','proof','bank_proof','arb_proof'} and len(f['pressure'])==2,'fabric')
    for seed,lines in zip(SEEDS,f['pressure']):
        pressure([s for s in lines if s.startswith('P19_')],seed,cells)
        require(len(lines)==38 and min(dram(lines,1,860))>0,'pressure memory activity')
    restart(f['restart'],cells)
    require(f['proof']=='W19_FORMAL_PASS depth=12 assertions=10 cover=7 killed=2 pyosys=0.71.post40',
            'retrain proof')
    require(f['bank_proof']=='B21_FORMAL_PASS policies=2 transition=2 witness=7 pyosys=0.71.post40',
            'bank protocol proof')
    cells['G001.retrain_proof']=1
    cells['G001.bank_proof']=2
    require(f['arb_proof']=='A21_FORMAL_PASS transition=2 witness=5 homes=16 pyosys=0.71.post40',
            'arbiter proof')
    cells['G001.arb_proof']=1
    require(len(raw['controls'])==len(CASES),'negative count')
    for (_,top,_,_,reason),failure in zip(CASES,raw['controls']):
        monitor='cpu21_smp_full_bank' if reason=='G21_PHANTOM_CLAIM' else top
        require('%Fatal: '+monitor+'.sv:' in failure and failure.endswith(': '+reason),
                'wrong negative control '+reason)
        cells['G001.mutant.'+reason]=1
    inherited(raw['inherit'],cells)
    require(len(raw['uvm'])==2,'UVM policy pair')
    for mode,run in enumerate(raw['uvm']):
        lines=run['lines']
        require(len(lines)==3 and [s.split() for s in lines[1:]]==
                [['UVM_ERROR',':','0'],['UVM_FATAL',':','0']], 'UVM report')
        b=one(lines,'G21_UVM','adaptive accesses hits useful late canceled writes evictions')
        require(b[:7]==(mode,5120,1280+256*mode,256*mode,256*mode,768*mode,256)
                and b[7]==255+mode,'UVM bank totals')
        required=[[m,t,d,s,32] for m,t,d,s in product(range(5),range(2),range(2),range(2))]
        require(run['native']==required,'native UVM bins')
        for m,t,d,s,n in required:
            cells[f'G001.uvm.{mode}.{m}.{t}.{d}.{s}']=n
    require(len(raw['load'])==len(LOADS),'load matrix')
    costs=[]
    for lines,cfg in zip(raw['load'],LOADS):
        costs.append(application([s for s in lines if s.startswith('S19_')],cfg,cells))
        reads,spec,wb,peak=dram(lines,1,128)
        require(len(lines)==18 and reads==(1 if cfg[1]==2 else 16) and spec==wb==0,'AMO lines')
    require(all(costs[i]>costs[i+2] for i in range(0,12,3)) and costs[5]>costs[2],'load response')
    mixed(raw['mix'],cells)
    return cells


def result(raw,guest):
    counts=phase(raw)
    counts.update(boots(guest))
    previous=[read(p) for p in PRIOR]
    require(all(p['status']=='pass' and not p['unhit'] for p in previous),'prior waves')
    pin=read(ORIGIN)
    require(pin['commit']=='46077ea05b6de0e71741d06e32e227945e36b2f9','wrong upstream revision')
    return dict(cpu=21,wave=3,status='pass',stage_graduation='checked',verification_closure='not_claimed',
                defined=len(counts),cells=dict(counts),unhit=[],source_hashes=sources(),
                verilator=previous[1]['verilator'],cpu20_commit=pin['commit'],
                cpu20_graduation_sha256=pin['graduation'],prior_cells=[p['defined'] for p in previous],
                protocol_graph=protocol_graph(),raw=raw,guest=guest,measurements=measurements(raw['mix']),
                run_sha256=hashlib.sha256(json.dumps([raw,guest],sort_keys=True).encode()).hexdigest())


def verify(record):
    require(record==result(record['raw'],record['guest']),'stale or inconsistent graduation record')


def negatives(record):
    def change(lines,tag,field,value):
        i=next(i for i,s in enumerate(lines) if s.startswith(tag+' '))
        old=lines[i]
        lines[i]=re.sub(r'\b'+field+r'=\d+',field+'='+str(value),old)
        require(lines[i]!=old,'control failed to change '+field)
    edits=[
        lambda r:r['raw']['fabric']['pressure'].pop(),
        lambda r:change(r['raw']['fabric']['pressure'][0],'P19_CLASS','stalled',0),
        lambda r:r['raw']['fabric']['restart'].pop(10),
        lambda r:change(r['raw']['fabric']['restart'],'R19_PASS','old_credits',0),
        lambda r:r['raw']['fabric'].update(proof='unproved'),
        lambda r:r['raw']['fabric'].update(bank_proof='unproved'),
        lambda r:r['raw']['fabric'].update(arb_proof='unproved'),
        lambda r:r['raw']['controls'].__setitem__(1,r['raw']['controls'][0]),
        lambda r:r['raw']['inherit']['claim'].pop(),
        lambda r:r['raw']['inherit']['sc'].pop(),
        lambda r:r['raw']['inherit']['vm'][1].pop(2),
        lambda r:r['raw']['inherit']['programs'].pop(),
        lambda r:r['raw']['inherit']['helper'].pop(7),
        lambda r:change(r['raw']['inherit']['bank'],'B21_PASS','wrong_key',0),
        lambda r:change(r['raw']['inherit']['peer'][1],'N19_SYSTEM','delivered',989),
        lambda r:r['raw']['uvm'][1]['native'].pop(),
        lambda r:change(r['raw']['uvm'][0]['lines'],'G21_UVM','writes',0),
        lambda r:r['raw']['load'].pop(),
        lambda r:change(r['raw']['load'][-1],'S19_LOAD','turns',0),
        lambda r:r['raw']['mix'][0].pop(5),
        lambda r:change(r['raw']['mix'][1],'G20_MIX','walks',0),
        lambda r:change(r['raw']['mix'][3],'G20_BANK','fills',0),
        lambda r:change(r['raw']['mix'][4],'G21_RETRAIN','epoch',19),
        lambda r:change(r['raw']['mix'][5],'G21_DRAM','spec',0),
        lambda r:change(r['raw']['mix'][1],'G21_DRAM','checked',0),
        lambda r:change(r['raw']['mix'][0],'G21_DRAM','peak',7),
        lambda r:r['guest']['artifacts'].update({'h15.hex':'0'*64}),
        lambda r:r['guest']['boots'].pop(),
        lambda r:change(r['guest']['boots'][0],'G21_DRAM','ch1',0),
        lambda r:change(r['guest']['boots'][1],'G21_DRAM','wb',0),
        lambda r:change(r['guest']['boots'][1],'K19_PASS','user',1),
        lambda r:change(r['guest']['boots'][0],'K19_HART','relocation',0),
        lambda r:change(r['guest']['boots'][1],'K19_HART','vector',0),
        lambda r:r['measurements'][0]['hart_finish_ratio'].pop(),
        lambda r:r['source_hashes'].popitem(),
        lambda r:r['cells'].popitem()
    ]
    for i,edit in enumerate(edits):
        damaged=deepcopy(record)
        edit(damaged)
        try:
            verify(damaged)
        except ValueError:
            continue
        raise ValueError(f'graduation record accepted damage {i}')
    return len(edits)


def measured():
    for tier in TOPS:
        built(tier)
    return {name:read(OBJ/f'g21-{name}.json') for name in ('fabric','load','mix','inherit','controls','uvm')}


def upstream(stage,record):
    """Only the repository audit needs the previous stage."""
    pin=read(ORIGIN)
    for name in ('graduation','verification/wave3'):
        require(digest(stage/name/'results.json')==pin[name],'CPU20 evidence drift '+name)
    for local,(remote,expected) in pin['rtl'].items():
        require((stage/remote).resolve().is_relative_to(stage.resolve()) and
                digest(stage/remote)==expected,'CPU20 origin mismatch '+local)
    other=read(stage/'graduation/results.json')
    require(other['cpu']==20 and other['stage_graduation']=='checked' and other['status']=='pass',
            'CPU20 graduation')
    for key in ('artifacts','symbols','compilers'):
        require(other['guest'][key]==record['guest'][key],'guest mismatch '+key)
    for file in (G/'kernel').iterdir():
        if file.is_file() and file.suffix in ('.c','.py','.sh','.json','.dts'):
            require(digest(file)==digest(stage/file),'guest source mismatch '+str(file))
    raw=record['raw']
    older=read(stage/'verification/wave3/results.json')['raw']
    for key,source in [('vm','vm'),('programs','inherited'),('helper','helper')]:
        require(raw['inherit'][key]==older[source],'CPU20 trace mismatch '+key)
    require(raw['inherit']['claim']==other['raw']['claim'][0],'prefetch attribution')
    for key in ('restart','proof'):
        require(raw['fabric'][key]==other['raw']['fabric'][key],'CPU20 fabric mismatch '+key)
    for a,b in zip(raw['uvm'],other['raw']['uvm']):
        require(a['native']==b['native'],'CPU20 native cross mismatch')
    for current,original in zip(raw['load'],other['raw']['load']):
        # The new memory timing may change latency, order, and route counts.
        # Compare stimulus, completed packet count and retraining.
        def work(lines):
            s=next(s.split() for s in lines if s.startswith('S19_LOAD '))
            return s[1:4]+[s[5],s[-1]]
        require(work(current)==work(original),'CPU20 load profile mismatch')
    print(f"CPU21 matches CPU20 {pin['commit'][:7]} guest, {len(pin['rtl'])} origins, VM, programs, "
          "prefetch, UVM bins, retraining, proof and load profiles")


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('action',choices=('check','record','compare','kernel','upstream','metrics','uvm'))
    parser.add_argument('cpu20_stage',type=Path,nargs='?')
    args=parser.parse_args()
    if args.action=='record':
        built('g21')
        record=result(measured(),read(OBJ/'g21-guest.json'))
    else:
        record=read(ARCHIVE)
    verify(record)
    if args.action=='metrics':
        print(json.dumps(record['measurements'],indent=2))
        return
    if args.action=='upstream':
        require(args.cpu20_stage is not None,'supply the CPU20 stage')
        upstream(args.cpu20_stage,record)
        return
    failures=negatives(record)
    if args.action=='compare':
        require(measured()==record['raw'],'CPU21 platform replay mismatch')
    if args.action=='uvm':
        built('guvm')
        require(read(OBJ/'g21-uvm.json')==record['raw']['uvm'],'UVM replay mismatch')
    if args.action=='kernel':
        built('g21')
        require(read(OBJ/'g21-guest.json')==record['guest'],'CPU21 kernel replay mismatch')
    if args.action=='record':
        ARCHIVE.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
    print(f"CPU21 G001 PASS, prior waves {record['prior_cells']}, {record['defined']} graduation cells, "
          f"{failures} damaged records rejected, both 32-hart early Linux boot orders")


if __name__=='__main__':
    main()
