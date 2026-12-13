"""Reconstruct Wave 3 coverage and tables from measured simulator events."""
import csv
from io import StringIO
from itertools import product, combinations
import hashlib
import json
import re
from run3 import ARTIFACTS, BASE, LINUX, SEEDS, digest, read, require, sources, validate
from run import fields, mapping
from faults import DEFECTS


def table(lines, tag, names):
    return [fields(line, tag, names) for line in lines if line.startswith(tag+" ")]


def number(row, names):
    return tuple(row[k] for k in names.split())


def key(cells, name, indices):
    label = name+"."+".".join(map(str,indices))
    require(label not in cells, "duplicate "+label)
    cells[label] = 1


def matrix(lines, tag, dimensions, tail, configs):
    rows = table(lines, tag, dimensions+" "+tail)
    require([number(r,dimensions) for r in rows]==list(configs), tag+" missing or misordered cases")
    return rows


def outcomes(family, layout):
    # Preserve each ordered pair. Swap publishes one, add-zero observes.
    writes = (((1,0),(1,0)), ((0,1),(0,1)), ((1,1),(0,0)))[family]
    for first in combinations(range(4),2):
        values = [0,0]
        results = [[],[]]
        for i in range(4):
            h = int(i not in first)
            op = len(results[h])
            address = (op ^ h) if layout else 0
            results[h].append(values[address])
            if writes[h][op]:
                values[address] = 1
        yield tuple(10*a+b for a,b in results)


def architecture(lines, seed, cells):
    require(len(lines)==110 and lines[-1]==f"W18_ARCH_PASS seed={seed} ordered=54 reservations=36 replay=18 restart=1",
            "architectural campaign")
    for r in matrix(lines,"W18_REPLAY","peer mode layout","fetches retired cycles",
                    product((1,2),range(3),range(3))):
        require(r["retired"]==1 and r["fetches"]==1+int(r["layout"]<2) and 0<r["cycles"]<4000,
                "load replay")
        key(cells,"V008.replay",(seed,*number(r,"peer mode layout")))
    for r in matrix(lines,"W18_ORDER","family peer mode layout","a b cycles",
                    product((2,1,0),(1,2),range(3),range(3))):
        require(number(r,"a b") in outcomes(r["family"],r["layout"]) and 0<r["cycles"]<4000, "RMW return")
        key(cells,"V008.order",(seed,*number(r,"family peer mode layout")))
    for r in matrix(lines,"W18_LRSC","peer mode layout irq","fail next cycles",
                    product((1,2),range(3),range(3),range(2))):
        require(r["fail"]==int(r["irq"] or r["layout"]!=2) and r["next"]==0 and 0<r["cycles"]<4000,
                "reservation result")
        key(cells,"V008.lrsc",(seed,*number(r,"peer mode layout irq")))
    restart = table(lines,"W18_SYSTEM_RESET","seed attempts post epoch cycles")
    require(len(restart)==1 and number(restart[0],"seed post epoch")== (seed,16,19) and
            16<restart[0]["attempts"]<=32 and 0<restart[0]["cycles"]<4000, "live restart")
    key(cells,"V009.system",(seed,))


def inherited(lines, seed, cells):
    require(len(lines)==43 and lines[-1]==f"W18_INHERITED_PASS seed={seed} pairs=21", "inherited")
    rows=table(lines,"W18_CELL","hart kernel n loops stores records requests cycles")
    require(len(rows)==42, "missing workload")
    for j,r in enumerate(rows):
        h=j%2
        k=(j//6+3*h)%7
        n=(1,8,19)[j//2%3 if h==0 else 2-j//2%3]
        stores=[n,2*n,n,1,sum(i//8%3!=1 and (7*i+3)%11<6 for i in range(n)),n,1][k]
        require(number(r,"hart kernel n stores loops")== (h,k,n,stores,n if k==6 else (n+7)//8)
                and r["cycles"]==rows[j^1]["cycles"] and r["cycles"]>r["requests"]>stores and
                r["cycles"]>r["records"]>r["loops"], "inherited stream")
        key(cells,"G001.program",(seed,h,k,n))


def measures(raw):
    return matrix(raw["protocol"],"W18_MEASURE","map slots window workload",
                  "useful cycles requests misses probes dirty invalidations blocked peak p99 worst",
                  product(range(2),(32,16),(1,8),range(5)))


def phase(raw):
    cells={}
    require(set(raw)=={"protocol","architecture","inherited","proof","negative"} and
            raw["architecture"].keys()==raw["inherited"].keys()=={str(s) for s in SEEDS}, "campaign list")
    for n in SEEDS:
        architecture(raw["architecture"][str(n)],n,cells)
        inherited(raw["inherited"][str(n)],n,cells)
    lines=raw["protocol"]
    require(len(lines)==303 and "W18_RESET_PASS cases=78" in lines and
            "W18_ATOM_PASS cases=3456 reservation=180 mismatch=6" in lines and
            lines[-1]=="W18_PROTOCOL_PASS experiments=40", "protocol summaries")
    configs = (x for x in product(range(2),range(2),range(7),range(3)) if x[1]!=0 or x[2]!=3)
    for r in matrix(lines,"W18_RESET","map dirty phase late","accepted completed",configs):
        require(r["accepted"]==r["completed"]==8,"lost accepted operation")
        key(cells,"V009.reset",number(r,"map dirty phase late"))
    for r in matrix(lines,"W18_RES","map peer layout action size","success",
                    product(range(2),(1,2),range(3),range(5),range(3))):
        require(r["success"]==int(r["layout"]==2 and r["action"] in (0,3,4)),"SC result")
        key(cells,"V008.res",number(r,"map peer layout action size"))
    for r in matrix(lines,"W18_ATOM","map","ops issued probes transfers stale",[(0,),(1,)]):
        require(r["ops"]==1728*(1+r["map"]) and r["issued"]==5748 and r["stale"]==36 and
                r["probes"]>=r["transfers"]>=1728, "incomplete AMOs")
        key(cells,"V008.amo",(r["map"],))
        cells[f"V008.amo.{r['map']}"]=1728
    for r in measures(raw):
        lock=r["workload"]==4
        require(r["requests"]== (288 if lock else 256) and r["useful"]==(32 if lock else 256)
                and 0<r["peak"]<=r["window"] and 0<r["p99"]<=r["worst"]<=512 and
                r["dirty"]<=r["probes"]==r["invalidations"] and r["cycles"]>r["requests"]
                and 0<r["misses"]<=r["requests"], "performance accounting")
        if r["workload"]==0:
            require(r["peak"]==r["window"] and r["misses"]==(32 if r["slots"]==32 else 256),"private sweep")
        if r["workload"]==2:
            require(r["peak"]==1 and r["dirty"]==255 and (r["blocked"]>0)==(r["window"]==8),"migration")
        key(cells,"G001.perf",number(r,"map slots window workload"))
    require(raw["negative"].keys()==DEFECTS.keys(),"mutants")
    for name, failure in raw["negative"].items():
        require(re.fullmatch(r'\[\d+\] %Fatal: cpu18_protocol_tb.sv:\d+: Assertion failed in cpu18_protocol_tb\..+: '+
                             DEFECTS[name][-1]+r'( h=\d+ addr=[0-9a-f]+)?',failure), name+" signature")
        key(cells,"G001.reject",(name,))
    require(raw["proof"]=="W18_FORMAL_PASS depth=12 assertions=10 cover=7 pyosys=0.71.post40","endpoint proof")
    cells["G001.endpoint"]=1
    return cells


def boots(data):
    cells = {}
    require(data["linux"]=="6.12.60" and data["linux_sha256"]==LINUX and
            data["artifacts"].keys()==set(ARTIFACTS) and
            all(re.fullmatch("[0-9a-f]{64}",x) for x in data["artifacts"].values()), "guest hashes")
    tools = data["compilers"]
    require(tools["compiler"].startswith("riscv64-linux-gnu-gcc ") and
            tools["linker"].startswith("GNU ld ") and "DTC " in tools["dtc"], "guest toolchain")
    symbols = data["symbols"]
    base = symbols["_start"]
    require(base==0xffffffff80000000 and base<symbols["__bss_start"]<symbols["__bss_stop"]<=base+0xc00000
            and all(base<=v<=symbols["__bss_stop"] for v in symbols.values()) and
            data["artifacts"]["symbols.json"]==hashlib.sha256(
                (json.dumps(symbols,sort_keys=True)+"\n").encode()).hexdigest(), "guest symbol map")
    require(len(data["boots"])==2, "both mappings required")
    for mode, lines in enumerate(data["boots"]):
        leader = mode*15
        require(len(lines)==33, "kernel event count")
        summary = fields(lines[-1],"K18_PASS","leader hash cycles records grants transfers invalidations user")
        require(number(summary,"leader hash user")== (leader,mode,0) and
                0<summary["transfers"]<=summary["invalidations"]<=summary["grants"]<summary["records"]
                and 0<summary["cycles"]<1000000, "SMP summary")
        entries = {}
        for line in lines[:16]:
            found = re.fullmatch(r"K18_ENTRY h=(\d+) cycle=(\d+) pc=([0-9a-f]{16})",line)
            require(found, "kernel entry")
            hart, cycle = map(int,found.groups()[:2])
            name = "start_kernel" if hart==leader else "smp_callin"
            require(hart in range(16) and hart not in entries and int(found[3],16)==symbols[name]
                    and (hart==leader or leader in entries), "entry PC or role")
            entries[hart] = cycle
        records = 0
        for h, line in enumerate(lines[16:-1]):
            r = fields(line,"K18_HART","hart m s entry visit relocation vector stop")
            require(number(r,"hart m entry relocation vector")== (h,16,entries[h],1,2) and
                    0<r["entry"]<r["visit"]<r["stop"]<summary["cycles"] and r["s"]>0,
                    "hart entry, relocation, vector or exit")
            records += r["m"]+r["s"]
            key(cells,"G001.kernel",(mode,h))
        require(summary["records"]==records, "kernel retirement accounting")
    return cells


def csv_text(raw):
    rows = measures(raw)
    output = StringIO()
    writer = csv.writer(output,lineterminator="\n")
    writer.writerow([*rows[0], "name","useful_per_cycle","messages","line_bytes","messages_per_miss"])
    for r in rows:
        name = ("private","read_shared","migration","false_sharing","lock")[r["workload"]]
        messages = 2*(r["requests"]+r["probes"])+r["dirty"]
        payload = 16*(r["requests"]+r["dirty"])
        writer.writerow([*r.values(),name,'%.6f'%(r["useful"]/r["cycles"]),messages,payload,
                         '%.6f'%(messages/r["misses"])])
    return output.getvalue()


def result(raw,guest,verilator):
    prior = read(BASE/"results.json")
    validate(prior)
    require(prior["tool"]==verilator and prior["defined"]==2383, "prior waves")
    cells = {**phase(raw), **boots(guest)}
    inputs = sources()
    inputs["cores/cpu18/verification/results.json"] = digest(BASE/"results.json")
    inputs["cores/cpu18/verification/measurements.csv"] = hashlib.sha256(csv_text(raw).encode()).hexdigest()
    return dict(cpu=18, wave=3, status="pass", defined=len(cells), cells=cells, unhit=[],
                stage_graduation="checked", verification_closure="not_claimed",
                graduation_scope="declared_finite_stage_contract", source_hashes=inputs,
                wave2_cells=prior["defined"],raw=raw,guest=guest,verilator=verilator)


PATH = "cores/cpu18/verification/graduation.json"
INTERACTIONS = {
    "V008":"Acquire/release/fence × shared line × false sharing × interrupt/replay.",
    "V009":"Reset scope × dirty owner × pending probe/ack/data × late old response.",
    "G001":"Inherited workloads, endpoint proof, fault detection, directory measurements and 16-hart kernel entries."
}


def check(record,requirements):
    require(record==result(record["raw"],record["guest"],record["verilator"]), "Wave 3 or source mismatch")
    require(digest(BASE/"measurements.csv")==record["source_hashes"]["cores/cpu18/verification/measurements.csv"],
            "measurement export")
    rows = requirements["requirements"]
    require([r["id"] for r in rows]==[f"CPU18-V{i:03}" for i in range(1,13)]+["CPU18-G001"],"ledger order")
    mapping(read(BASE/"results.json"), requirements)
    for row in rows:
        name = row["id"].split("-")[1]
        if name in INTERACTIONS:
            keys = sorted(k for k in record["cells"] if k.startswith(name+"."))
            title = INTERACTIONS[name]
            require(keys and row["required_interactions"]==[title] and row["interaction_evidence"]==
                    [dict(interaction=title,required_cells=keys,hit_cells=keys,path=PATH)] and
                    any(e["kind"]=="coverage" and e["path"]==PATH for e in row["evidence"]),
                    "missing interaction evidence "+name)
