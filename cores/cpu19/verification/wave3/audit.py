"""Reconstruct measured interactions and check the retained CPU19 evidence."""
from collections import Counter
from copy import deepcopy
from graphlib import TopologicalSorter
import hashlib
from itertools import product
import json
import re
from run3 import ARTIFACTS, LINUX, LOADS, ROOT, SEEDS, sources
from run import cell, one, report, require, rows, validate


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


def inherited(lines,seed,cells):
    require(len(lines)==43 and lines[-1]==f"W19_INHERITED_PASS seed={seed} pairs=21","workload count")
    programs = list(rows(lines,"W19_CELL","hart kernel n loops stores records requests cycles"))
    require(len(programs)==42,"missing workload")
    for j,r in enumerate(programs):
        h = j%2
        k = (j//6+3*h)%7
        n = (1,8,19)[j//2%3 if h==0 else 2-j//2%3]
        stores = [n,2*n,n,1,sum(i//8%3!=1 and (7*i+3)%11<6 for i in range(n)),n,1][k]
        require(r[:5]==(h,k,n,n if k==6 else (n+7)//8,stores) and r[7]==programs[j^1][7]
                and r[7]>r[6]>stores and r[7]>r[5]>r[3],"inherited stream")
        cells[f"G001.program.{seed}.{h}.{k}.{n}"]+=1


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


def phase(raw,prior):
    require(prior==report(prior["raw"],2,prior["tool"]) and prior["defined"]==2845,"prior campaign")
    require(set(raw)=={"pressure","inherited","loads","restart","proof"} and
            set(raw["pressure"])==set(raw["inherited"])==set(map(str,SEEDS)),"campaigns")
    cells = Counter()
    for n in SEEDS:
        inherited(raw["inherited"][str(n)],n,cells)
        pressure(raw["pressure"][str(n)],n,cells)
        lines = prior["raw"]["runs"][str(n)]["1"]
        for r in rows(lines,"N19_LOAD","pattern gap messages bytes flits hops cycles peak p50 p95 p99 max links busiest"):
            cell(cells,11,"synthetic",r[0],r[1],n=r[2])
        for s,d,count in rows(lines,"N19_EDGE","src dir flits"):
            cell(cells,11,"edge",s,d,n=count)
    restart(raw["restart"],cells)
    require(len(raw["loads"])==len(LOADS),"load sweep")
    costs = [application(run,cfg,cells) for run,cfg in zip(raw["loads"],LOADS)]
    require(all(costs[i]>costs[i+2] for i in range(0,12,3)) and costs[5]>costs[2],"load response")
    require(len(raw["proof"])==1 and re.fullmatch(
        r"W19_FORMAL_PASS depth=12 assertions=10 cover=7 killed=2 pyosys=[0-9.]+(?:post\d+)?",raw["proof"][0]),"controller proof")
    cells["G001.controller"]+=1
    return cells


def boots(data):
    require(data["linux"]=="6.12.60" and data["linux_sha256"]==LINUX and
            set(data["artifacts"])==set(ARTIFACTS) and
            all(re.fullmatch("[0-9a-f]{64}",v) for v in data["artifacts"].values()),"guest hashes")
    tools = data["compilers"]
    require(tools["compiler"].startswith("riscv64-linux-gnu-gcc ") and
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
        require(len(lines)==65,"kernel event count")
        summary = one(lines,"K19_PASS","leader cycles records grants transfers invalidations walks packets user")
        h0,cycles,total,grants,dirty,invalidations,walks,packets,user = summary
        require(h0==leader and user==0 and cycles<800000 and min(dirty,invalidations,walks)>0 and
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


def result(raw,guest,prior):
    cells = phase(raw,prior)
    cells.update(boots(guest))
    return dict(cpu=19,wave=3,status="pass",stage_graduation="checked",verification_closure="not_claimed",
                defined=len(cells),cells=dict(cells),unhit=[],wave2_cells=prior["defined"],
                wave2_sha256=hashlib.sha256(json.dumps(prior,sort_keys=True).encode()).hexdigest(),
                source_hashes=sources(),tool=prior["tool"],protocol_graph=protocol_graph(),raw=raw,guest=guest)


DETAILS = {
    "V007":"Joint request saturation, active home and blocked grant, plus serialized memory scoreboard and graph.",
    "V009":"Drained warm rotations, per-edge phase and VC coverage, stale forward and reverse replay.",
    "V011":"Packet and transaction accounting, per-edge and per-source counters, synthetic and coherent sweeps.",
    "G001":"Atomic and inherited programs, controller proof, live SMP retrain and two 32-hart Linux kernel probes."
}


def bind(original,record):
    ledger = deepcopy(original)
    path = ROOT+"verification/graduation.json"
    for row in ledger["requirements"]:
        key = row["id"].split("-")[1]
        if key not in DETAILS:
            continue
        group = sorted(k for k in record["cells"] if k.startswith(key+"."))
        require(group,"missing "+key)
        row.update(status="checked",open=[],evidence=[e for e in row["evidence"] if e["kind"]=="source"]+
                   [dict(kind="coverage",path=path,detail=DETAILS[key])])
        if key!="G001":
            row["interaction_evidence"] = [dict(interaction=row["required_interactions"][0],
                required_cells=group,hit_cells=group,path=path)]
    return ledger


def check(record,ledger,prior):
    validate(prior,ledger)
    require(record==result(record["raw"],record["guest"],prior),"record or source mismatch")
    require(ledger==bind(ledger,record),"interaction mapping")
    require(all(row["status"]=="checked" and not row["open"] for row in ledger["requirements"]),"stage rows")
