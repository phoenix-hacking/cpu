"""Bind measurements from the SV scoreboards to the local CPU19 sources."""
import argparse
from collections import Counter
from itertools import product
from pathlib import Path
import hashlib
import json
import re
import subprocess
from faults import FAULTS, run_faults
from dependency import graph

SEEDS = (19,73)
OBJ = Path("obj_dir")
ARCHIVE = Path("verification/results.json")
ROOT = "cores/cpu19/"
NATIVE = re.compile(r"routes\.<from_node\[(\d+)\],to_node\[(\d+)\],message\[(\d+)\]>' (\d+)$")
TOPS = dict(fast="cpu19_tb",unit="cpu19_unit_tb",uvm="cpu19_uvm_top",system="cpu19_system_tb")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def hashes():
    files = [Path("Makefile"),Path("tops.mk"),*Path(".").glob("*.f")]
    for folder in ("rtl","tb","verification"):
        files.extend(p for p in Path(folder).rglob("*") if p.suffix in {".sv",".mk",".py"}
                     and not p.is_relative_to("verification/wave3")
                     and not p.is_relative_to("verification/kernel") and p.name!="wave3.mk")
    return {ROOT+str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def built(tier,top=None,sources=None):
    top = top or TOPS[tier]
    folder = OBJ/tier
    rows = (folder/f"V{top}__verFiles.dat").read_text().splitlines()
    expected = set(sources or Path(tier+".f").read_text().splitlines())
    seen = set()
    require(any(s.startswith("C ") and "--timing" in s and "--assert" in s and top in s
                and (tier!="uvm" or "--coverage-user" in s) for s in rows),"build options")
    for line in rows:
        if line.startswith("S "):
            file = line.split('"')[-2]
            if file in expected:
                size = Path(file).stat()
                fields = line.split()
                require(int(fields[1])==size.st_size and int(fields[5])*10**9+int(fields[6])==
                        size.st_mtime_ns <= (folder/"sim").stat().st_mtime_ns, "stale "+file)
                seen.add(file)
    require(seen==expected, f"{tier} missing {expected-seen}")


def execute(tier,*args):
    proc = subprocess.run([str(OBJ/tier/"sim"),*args],stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT,text=True,timeout=300)
    require(proc.returncode==0 and not any(x in proc.stdout for x in ("%Error","%Warning","%Fatal")),
            proc.stdout[-1200:])
    rows = [s for s in proc.stdout.splitlines() if s.startswith(("N19_","UVM_FATAL","UVM_ERROR"))]
    print(tier,*args,rows[-1],flush=True)
    return rows


def collect(wave,args):
    for tier in TOPS:
        if tier!="system" or wave==2:
            built(tier)
    data = {"unit":execute("unit"),"runs":{}}
    for n in SEEDS:
        data["runs"][str(n)] = runs = {}
        for mode in ((0,2) if wave==1 else (0,2,1)):
            runs[str(mode)] = execute("fast",f"+MODE={mode}",f"+SEED={n}")
        if wave==2:
            runs["system"] = execute("system",f"+SEED={n}")
    db = OBJ/"uvm/mesh.dat"
    db.unlink(missing_ok=True)
    data["uvm"] = execute("uvm","+verilator+coverage+file+"+str(db))
    data["native"] = sorted([list(map(int,m.groups())) for s in db.read_text().splitlines()
                             if (m:=NATIVE.search(s))])
    if wave==2:
        data["negative"]=run_faults(args.verilator,args.jobs)
    return data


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


def units(lines,wave,cells):
    cases = list(rows(lines,"N19_FRAME_CASE","vc length gap error"))
    expect = [(c,n,g,b) for c,n in product(range(4),range(1,5)) for g in range(n) for b in range(6)]
    require(cases==expect and "N19_FRAMES cases=240" in lines,"frame coverage")
    for t in cases:
        cell(cells,2,*t)
    handoffs = list(rows(lines,"N19_OWNER","vc length stall reuse"))
    require(handoffs==list(product(range(4),range(1,5),range(2),range(2))) and
            "N19_HANDOFF cases=64" in lines,"owner coverage")
    service = list(rows(lines,"N19_SERVICE","first width mix slots"))
    expected = [(p,w,m,3*(w,4*w,(w+1)//2+4*(w//2))[m]) for p,w,m in
                product(range(5),range(1,6),range(3))]
    require(service==expected and "N19_ROTATIONS cases=75 handovers=630" in lines,"service coverage")
    hol = list(rows(lines,"N19_HOL","depth blocked free split length early"))
    require(hol==[(d,x,y,p,w,p*w) for d,x,y,p,w in product((2,4),range(5),range(5),range(2),range(1,5))
                  if x!=y] and "N19_BLOCK cases=320" in lines,"head of line")
    require(len(lines)==704 and lines[-1]=="N19_UNIT_PASS fault=0","unit end")
    if wave==2:
        for t in handoffs:
            cell(cells,4,*t)
        for t in service:
            cell(cells,5,*t[:3])
        for t in hol:
            cell(cells,6,*t[:5])


def summary(lines,mode,seed,total,errors,flits,hops):
    r=one(lines,"N19_PASS","mode seed accepted delivered errors flits hops simultaneous occupancy stalls cycles")
    require(r[:7]==(mode,seed,total,total,errors,flits,hops) and r[7]>0 and 0<r[8]<=4 and
            0<r[10]<400000, "delivery accounting")
    return r


def routes(lines,seed,uvm=False):
    distance = list(rows(lines,"N19_HOP","h count cycles"))
    require(len(distance)==7 and f"N19_ROUTES cells=2048 seed={seed}" in lines,"route matrix")
    for h,n in enumerate((128,384,544,512,320,128,32)):
        expected=n*(4*h+9)//2
        require(distance[h][:2]==(h,n) and (distance[h][2]>=expected if uvm else distance[h][2]==expected),
                "route length")
    r=summary(lines,0,seed,2048,0,5120,12800)
    require((r[9]>0)==uvm,"endpoint service")
    if not uvm:
        require(len(lines)==9 and r[-1]==21512,"zero load duration")


def endpoint(lines,seed,cells,wave):
    errors = list(rows(lines,"N19_ERROR","full type"))
    require(errors==list(product(range(2),range(7))),"rejection matrix")
    wrap = list(rows(lines,"N19_WRAP","wraps diff delayed count"))
    require(wrap==[(w,d,b,16*w+1) for w,d,b in product((1,2),range(4),range(2))],"wrap matrix")
    require(len(lines)==31 and summary(lines,2,seed,435,14,898,1726)[9]>0,"rejection holds")
    for t in errors:
        cell(cells,8,*t)
    if wave==2:
        for w,d,b,n in wrap:
            cell(cells,10,w,d,b)


def stress(lines,seed,cells):
    measurements=list(rows(lines,"N19_LOAD","pattern gap messages bytes flits hops cycles peak p50 p95 p99 max links busiest"))
    require([(r[0],r[1]) for r in measurements]==list(product(range(4),(64,16,4,1))),"load matrix")
    for p,g,n,payload,flits,hops,cycles,peak,mid,tail,p99,worst,links,busiest in measurements:
        require((n,payload,flits)==(1536,30720,3840) and (p==0 or hops==(0,7680,9600,5760)[p])
                and 0<mid<=tail<=p99<=worst<16384 and 0<peak<=n and 0<busiest<=cycles and
                links==(48,15,24,24)[p] and busiest<=hops<=links*busiest, "load counters")
    credits=list(rows(lines,"N19_CREDIT","d credits action hits"))
    require([x[:3] for x in credits]==[(d,k,a) for d,k,a in product(range(4),range(5),range(4))
             if not ((k==0 and a>=2) or (k==4 and a%2))],"credit boundaries")
    for d,k,a,n in credits:
        cell(cells,3,d,k,a,n=n)
    edge=list(rows(lines,"N19_EDGE","src dir flits"))
    wanted=[(s,d) for s in range(16) for d,ok in enumerate((s%4!=0,s%4!=3,s>=4,s<12)) if ok]
    require([x[:2] for x in edge]==wanted and all(r[2]>0 for r in edge),"physical links")
    hops=sum(r[2] for r in edge)
    require(hops==sum(r[5] for r in measurements) and len(lines)==129,"link accounting")
    r=summary(lines,1,seed,24576,0,61440,hops)
    require(r[8]==4 and r[9]>0 and r[7]==sum(t[3] for t in credits if t[2]==3)
            and r[-1]==8+sum(t[6] for t in measurements),"simultaneous returns")


def system(lines,seed):
    r=one(lines,"N19_SYSTEM","seed tiles harts retired stores reads atomic cycles sent delivered requests probes dirty acks grants")
    n,tiles,harts,ret,stores,reads,atomic,cycles,sent,delivered,requests,probes,dirty,acks,grants=r
    require(len(lines)==1 and (n,tiles,harts,stores,atomic)==(seed,16,32,96,32) and
            reads>=requests>=96 and ret==864+2*(reads-96) and ret<cycles<30000 and
            sent==delivered==2*grants+probes+dirty+acks and dirty+acks==probes+grants and
            grants==requests+128 and 32<=dirty<=probes, "coherent program")


def controls(results,cells):
    require(set(results)==set(FAULTS),"mutants")
    for i,(name,(_,_,_,sig)) in enumerate(FAULTS.items(),1):
        trace,success,failure=results[name]
        conditions=("vc=0 launch=1 release=1 refund=1","vc=0 length=1 stall=0 reuse=0",
                    "source=5 blocked=0 free=1 depth=4 split=0","source=5 blocked=0 free=1 depth=4 split=1")
        require(trace==f"N19_TRACE fault={i} "+conditions[i-1] and success==f"N19_UNIT_PASS fault={i}"
                and re.fullmatch(r'\[\d+\] %Fatal: cpu19_unit_tb.sv:\d+: Assertion failed in cpu19_unit_tb\..+: '+sig,failure),
                "negative control "+name)
        cell(cells,12,name)


def report(raw,wave,tool):
    cells=Counter()
    require(tool.startswith("Verilator 5.054 ") and wave in (1,2),"toolchain")
    require(set(raw)=={"runs","unit","uvm","native"}|({"negative"} if wave==2 else set())
            and set(raw["runs"])=={str(n) for n in SEEDS},"campaigns")
    units(raw["unit"],wave,cells)
    for n in SEEDS:
        r=raw["runs"][str(n)]
        require(set(r)==({"0","2"} if wave==1 else {"0","2","1","system"}),"run list")
        routes(r["0"],n)
        endpoint(r["2"],n,cells,wave)
        if wave==2:
            stress(r["1"],n,cells)
            system(r["system"],n)
    routes(raw["uvm"],19,True)
    require(raw["uvm"][-3:]==["N19_UVM sent=2048 delivered=2048 bins=2048 agents=16",
                              "UVM_ERROR :    0","UVM_FATAL :    0"] and len(raw["uvm"])==12,"UVM summary")
    require(raw["native"]==[[a,b,k,1] for a,b,k in product(range(16),range(16),range(8))],"native cross")
    for a,b,k,count in raw["native"]:
        cell(cells,1,a,b,k,n=count)
    if wave==2:
        controls(raw["negative"],cells)
    return dict(cpu=19,wave=wave,status="pass",stage_graduation="open",verification_closure="not_claimed",
                tool=tool,xy_graph=graph(),source_hashes=hashes(),defined=len(cells),unhit=[],cells=dict(cells),raw=raw,
                raw_sha256=hashlib.sha256(json.dumps(raw,sort_keys=True).encode()).hexdigest())


def validate(record,ledger):
    require(record==report(record["raw"],2,record["tool"]),"evidence or source mismatch")
    rows=ledger["requirements"]
    require([r["id"] for r in rows]==[f"CPU19-V{v:03}" for v in range(1,13)]+["CPU19-G001"],"stage rows")
    for row in rows:
        key=row["id"].split("-")[1]
        group=sorted(k for k in record["cells"] if k.startswith(key+"."))
        if group:
            path=ROOT+str(ARCHIVE)
            require(row["status"]=="checked" and not row["open"] and len(row["required_interactions"])==1
                    and row["interaction_evidence"]==[dict(interaction=row["required_interactions"][0],
                        required_cells=group, hit_cells=group,path=path)] and
                    any(e["kind"]=="coverage" and e["path"]==path for e in row["evidence"]),"ledger "+key)
        else:
            require(key in ("V007","V009","V011","G001") and row["status"]=="checked" and
                    not row["open"] and any(e["kind"]=="coverage" and e["path"]==ROOT+"verification/graduation.json"
                    for e in row["evidence"]), "wave3 mapping "+key)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("action",choices=("wave1","wave2","check","mutate"))
    parser.add_argument("--verilator",default="verilator")
    parser.add_argument("--jobs",type=int,default=3)
    args=parser.parse_args()
    if args.action=="check":
        record=json.loads(ARCHIVE.read_text())
        validate(record,json.loads(Path("verification/requirements.json").read_text()))
    elif args.action=="mutate":
        built("unit")
        controls(run_faults(args.verilator,args.jobs),Counter())
        return
    else:
        wave=int(args.action[-1])
        target=OBJ/("wave1.json" if wave==1 else "results.json")
        target.unlink(missing_ok=True)
        initial=hashes()
        tool=subprocess.check_output([args.verilator,"--version"],text=True).strip()
        record=report(collect(wave,args),wave,tool)
        require(record["source_hashes"]==initial,"sources changed")
        target.write_text(json.dumps(record,sort_keys=True,indent=2)+"\n")
    print(f"CPU19 Wave {record['wave']} PASS, {record['defined']} measured cells, prior campaign")


if __name__=="__main__":
    main()
