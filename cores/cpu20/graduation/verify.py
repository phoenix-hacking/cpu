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
import sys

from measure import G, OBJ, SEEDS, MIX, LOADS, SOURCES, built
from guest import digest

sys.path.insert(0, str(Path('verification/wave3').resolve()))
import run3

ARCHIVE = G/'results.json'
PIN = G/'kernel/pinned.json'
PRIOR = run3.ARCHIVE
PREFIX = 'cores/cpu20/'


def read(path):
    return json.loads(path.read_text())


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sources():
    local = [p for p in G.rglob('*') if p.is_file() and
             p.suffix in {'.py','.sv','.svh','.sh','.dts','.c','.mk','.f'}]
    bound={**run3.sources(), **{PREFIX+str(f): digest(f) for f in sorted(local+[PRIOR,PIN])}}
    require(len(set(SOURCES))==len(SOURCES) and SOURCES[:len(Path('rtl.f').read_text().splitlines())]
            == Path('rtl.f').read_text().splitlines(), 'platform file list order')
    for name in SOURCES:
        require(name.startswith(('rtl/','graduation/rtl/')) and name.endswith('.sv')
                and Path(name).resolve().is_relative_to(Path.cwd()) and PREFIX+name in bound,
                'external or unbound platform input '+name)
    return bound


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
    order = list(TopologicalSorter(graph).static_order())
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
        require(len(lines)==66 and lines[32].startswith("G20_BANK "), "bank record")
        lines = lines[:32]+lines[33:]
        require(len(lines)==65,"kernel event count")
        summary = one(lines,"K19_PASS","leader cycles records grants transfers invalidations walks packets user")
        h0,cycles,total,grants,dirty,invalidations,walks,packets,user = summary
        require(grants==accesses and h0==leader and user==0 and cycles<800000 and min(dirty,invalidations,walks)>0 and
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


def mixed(cases, cells):
    require(len(cases)==len(MIX), 'mixed matrix')
    metrics = []
    for (spread,adaptive), lines in zip(MIX,cases):
        accesses = bank(lines,adaptive)
        harts = list(rows(lines,'G20_HART','h loads endcycle'))
        summary = one(lines,'G20_MIX','spread adaptive cycles records packets reads walks p50 p95 p99 worst walk50 walk99')
        placement,mode,cycles,retired,packets,reads,walks,p50,p95,p99,worst,w50,w99 = summary
        require(len(lines)==34 and (placement,mode)==(spread,adaptive) and
                (retired,reads)==(32*82,32*(48+4)) and accesses==reads+walks+32 and
                walks==400 and packets==(9584 if spread else 9680) and packets>3*accesses and 0<p50<=p95<=p99<=worst<cycles
                and 0<w50<=w99<cycles, 'mixed traffic totals')
        require([h for h,n,c in harts]==list(range(32)) and
                all(n==48 and 0<c<cycles for h,n,c in harts), 'mixed completion')
        require(7<=cycles-max(c for h,n,c in harts)<=9,'mixed drain interval')
        for h,n,c in harts:
            cells[f'G001.mixed.{spread}.{adaptive}.{h}']+=n
        if adaptive:
            base_harts,base = metrics[-1]
            # The final eight idle clocks may begin later if either of
            # the two speculative entries still has to be serviced.
            require(harts==base_harts and summary[3:]==base[3:] and 0<=cycles-base[2]<=2,
                    'changed completion times, demand latency or traffic under prediction')
        metrics.append((harts,summary))
    require(metrics[0][1][8]>metrics[2][1][8], 'insufficient interference')
    require(all(contested[2]>spread[2] for contested,spread in zip(metrics[0][0],metrics[2][0])),
            'unexpected per-hart contention result')


def measurements(cases):
    """Fixed capacity and work. The comparison is against the spread placement."""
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
        out.append(dict(spread=m[0], adaptive=m[1], total_cycles=m[2], last_retirement=max(end),
                        reads_p50_p95_p99=list(m[7:10]),walks_p50_p99=list(m[11:13]),misses=lost,
                        home_mpki=round(1000*lost/m[3],3),
                        retirements_per_1000_cycles=round(1000*m[3]/m[2],3),
                        useful_per_issue=round(useful/issued,6) if issued else None,
                        outstanding_residents=fills-useful-unused,
                        median_finish_ratio=round(median(ratios),6),
                        hart_finish_ratio=[round(r,6) for r in ratios]))
    return out


def phase(raw):
    require(set(raw)=={'fabric','load','mix','alias','claim','uvm'},'missing campaign')
    data=raw['fabric']
    counts=Counter()
    require(set(data)=={'pressure','restart','proof'} and len(data['pressure'])==2,'pressure seeds')
    for i,seed in enumerate(SEEDS):
        pressure(data['pressure'][i],seed,counts)
    restart(data['restart'],counts)
    require(re.fullmatch(r'W19_FORMAL_PASS depth=12 assertions=10 cover=7 killed=2 pyosys=[0-9.]+(?:post\d+)?',
                         data['proof']), 'controller proof')
    counts['G001.controller']=1
    require('%Fatal:' in raw['alias'] and 'cpu20_full_bank.sv' in raw['alias'] and
            raw['alias'].endswith(': G20_MIRROR'),'wrong full-tag mutation failure')
    counts['G001.tag_mutation']=1
    cases, failure = raw['claim']
    expected = [(tag,mode,int(mode==0),int(mode==1),int(mode>=2))
                for tag,mode in product((0,7),range(4))]
    require(len(cases)==8 and list(rows(cases,'G20_CLAIM','tag mode useful late canceled'))==expected,
            'accepted prefetch claim cases')
    require('%Fatal:' in failure and 'cpu20_full_bank.sv' in failure and
            failure.endswith(': G20_PHANTOM_CLAIM'),'wrong unaccepted request failure')
    for tag,mode,*_ in expected:
        counts[f'G001.claim.{tag}.{mode}']=1
    counts['G001.claim_mutation']=1
    require(len(raw['uvm'])==2,'UVM policy pair')
    for mode,run in enumerate(raw['uvm']):
        lines=run['lines']
        require(len(lines)==3 and [s.split() for s in lines[1:]]==
                [['UVM_ERROR',':','0'],['UVM_FATAL',':','0']], 'UVM report')
        require(one(lines,'G20_UVM','adaptive accesses hits useful late canceled writes')==
                (mode,5120,1280+256*mode,256*mode,256*mode,768*mode,256),'UVM totals')
        required=[[m,t,d,s,32] for m,t,d,s in product(range(5),range(2),range(2),range(2))]
        require(run['native']==required,'bank UVM coverage')
        for m,t,d,s,n in required:
            counts[f'G001.uvm.{mode}.{m}.{t}.{d}.{s}']=n
    require(len(raw['load'])==len(LOADS),'application matrix')
    costs=[application(lines,cfg,counts) for lines,cfg in zip(raw['load'],LOADS)]
    require(all(costs[i]>costs[i+2] for i in range(0,12,3)) and costs[5]>costs[2],'load response')
    mixed(raw['mix'],counts)
    return counts


def result(raw,guest,prior):
    counts=phase(raw)
    counts.update(boots(guest))
    pinned=read(PIN)
    return dict(cpu=20,wave=3,status='pass',stage_graduation='checked',verification_closure='not_claimed',
                defined=len(counts),cells=dict(counts),unhit=[],source_hashes=sources(),
                cpu19_commit=pinned['cpu19_commit'],cpu19_graduation_sha256=pinned['cpu19_graduation_sha256'],
                prior_cells=[read(run3.bank.ARCHIVE)['defined'],prior['defined']],
                protocol_graph=protocol_graph(),raw=raw,guest=guest,measurements=measurements(raw['mix']),
                run_sha256=hashlib.sha256(json.dumps([raw,guest],sort_keys=True).encode()).hexdigest())


def verify(record,prior):
    require(record==result(record['raw'],record['guest'],prior),'stale or inconsistent graduation record')


def negatives(record,prior):
    # Reconstruct with damaged inputs. A failure to parse is not the same
    # as passing an incomplete run through an otherwise permissive audit.
    def replace(lines,idx,pattern,value):
        lines[idx],n=re.subn(pattern,value,lines[idx],count=1)
        require(n==1,'control did not modify a field')
    edits=[
        lambda r:r['raw']['fabric']['pressure'].pop(),
        lambda r:replace(r['raw']['fabric']['pressure'][0],28,r'stalled=\d+','stalled=0'),
        lambda r:r['raw']['fabric']['restart'].pop(10),
        lambda r:replace(r['raw']['fabric']['restart'],-1,'old_credits=18432','old_credits=0'),
        lambda r:r['raw']['fabric'].update(proof='unproved'),
        lambda r:r['raw'].update(alias='%Fatal: unrelated'),
        lambda r:r['raw']['claim'][0].pop(),
        lambda r:r['raw']['claim'].__setitem__(1,r['raw']['alias']),
        lambda r:r['raw']['uvm'][1]['native'].pop(),
        lambda r:replace(r['raw']['uvm'][0]['lines'],0,'writes=256','writes=0'),
        lambda r:r['raw']['load'].pop(),
        lambda r:replace(r['raw']['load'][-1],-1,'turns=1','turns=0'),
        lambda r:r['raw']['mix'][0].pop(5),
        lambda r:replace(r['raw']['mix'][1],-1,r'walks=\d+','walks=0'),
        lambda r:replace(r['raw']['mix'][3],0,r'fills=\d+','fills=0'),
        lambda r:replace(r['raw']['mix'][1],0,r'late=\d+','late=999999'),
        lambda r:replace(r['raw']['mix'][1],1,r'endcycle=\d+','endcycle=1'),
        lambda r:r['guest']['artifacts'].update({'h15.hex':'0'*64}),
        lambda r:r['guest']['boots'].pop(),
        lambda r:replace(r['guest']['boots'][1],-1,'user=0','user=1'),
        lambda r:replace(r['guest']['boots'][0],33,'relocation=1','relocation=0'),
        lambda r:replace(r['guest']['boots'][1],50,'vector=2','vector=0'),
        lambda r:r['measurements'][0]['hart_finish_ratio'].pop(),
        lambda r:r['source_hashes'].popitem(),
        lambda r:r['cells'].popitem()
    ]
    for i,edit in enumerate(edits):
        damaged=deepcopy(record)
        edit(damaged)
        try:
            verify(damaged,prior)
        except ValueError:
            continue
        raise ValueError(f'graduation record accepted damage {i}')
    return len(edits)


def measured():
    for name in ('platform','pressure','restart','load','full_uvm'):
        built(name)
    raw={name:read(OBJ/f'g001-{name}.json') for name in ('fabric','load','mix','claim','uvm')}
    raw['alias']=(OBJ/'g001-alias.txt').read_text().strip()
    return raw


def upstream(path, record):
    """Repository-only comparison. No other stage is needed to run the DUT."""
    pin=read(PIN)
    require(digest(path)==pin['cpu19_graduation_sha256'], 'changed CPU19 graduation archive')
    other=read(path)
    require(other['cpu']==19 and other['stage_graduation']=='checked' and other['status']=='pass',
            'missing CPU19 graduation')
    for key in ('artifacts','linux','linux_sha256','symbols','compilers'):
        require(pin[key]==other['guest'][key], 'CPU19 guest mismatch '+key)
    raw=record['raw']
    fabric=raw['fabric']
    for key,observed in [('pressure',dict(zip(map(str,SEEDS),fabric['pressure']))),
                         ('restart',fabric['restart']),('loads',raw['load']),('proof',[fabric['proof']])]:
        require(observed==other['raw'][key], 'CPU19 common profile mismatch '+key)
    print("CPU20 matches the pinned CPU19 guest, both pressure seeds, 13 load runs, retraining and proof")


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('action',choices=('check','record','compare','kernel','prior','upstream','metrics'))
    parser.add_argument('cpu19_record',type=Path,nargs='?')
    args=parser.parse_args()
    prior=read(PRIOR)
    run3.archive_checks(prior)
    if args.action=='prior':
        require(read(OBJ/'wave2.json')==read(run3.bank.ARCHIVE) and read(OBJ/'wave3.json')==prior,
                'prior replay drift')
        return
    if args.action=='record':
        record=result(measured(),read(OBJ/'mesh-linux.json'),prior)
    else:
        record=read(ARCHIVE)
    verify(record,prior)
    if args.action=='metrics':
        print(json.dumps(record['measurements'],indent=2))
        return
    if args.action=='upstream':
        require(args.cpu19_record is not None,'supply the CPU19 graduation record')
        upstream(args.cpu19_record,record)
        return
    failures=negatives(record,prior)
    if args.action=='compare':
        require(measured()==record['raw'],'CPU20 platform replay mismatch')
    if args.action=='kernel':
        built('platform')
        require(read(OBJ/'mesh-linux.json')==record['guest'],'CPU20 kernel replay mismatch')
    if args.action=='record':
        ARCHIVE.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
    print(f"CPU20 prior waves PASS, {record['prior_cells']} cells")
    print(f"CPU20 G001 PASS, {record['defined']} cells, {failures} damaged records rejected, "
          "32 harts, both early Linux boot orders, no user mode")


if __name__=='__main__':
    main()
