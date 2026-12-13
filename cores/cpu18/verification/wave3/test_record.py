"""Damage one archived obligation at a time and require a specific rejection."""
from copy import deepcopy
from run3 import ARCHIVE, BASE, read
from audit import check


def damage(rows, tag, old, new):
    i = next(i for i,line in enumerate(rows) if line.startswith(tag+" ") and old in line)
    rows[i] = rows[i].replace(old,new,1)


def cases(record, requirements):
    raw = record["raw"]
    def fault(tag, old, new, lines):
        return lambda: damage(lines, tag, old, new)
    arch = raw["architecture"]["18"]
    protocol = raw["protocol"]
    boot = record["guest"]["boots"][1]
    yield "load replay", fault("W18_REPLAY","fetches=2","fetches=1",arch)
    yield "RMW return", fault("W18_ORDER","a=01 b=11","a=00 b=00",arch)
    yield "reservation result", fault("W18_LRSC","fail=1","fail=0",arch)
    yield "live restart", fault("W18_SYSTEM_RESET","epoch=19","epoch=18",arch)
    yield "lost accepted", fault("W18_RESET","completed=8","completed=7",protocol)
    yield "SC result", fault("W18_RES","success=1","success=0",protocol)
    yield "incomplete AMOs", fault("W18_ATOM","stale=36","stale=35",protocol)
    yield "private sweep", fault("W18_MEASURE","misses=32","misses=31",protocol)
    yield "migration", fault("W18_MEASURE","dirty=255","dirty=254",protocol)
    yield "inherited", lambda: raw["inherited"]["73"].pop(0)
    yield "signature", lambda: raw["negative"].update(bad_add=raw["negative"]["accept_stale"])
    yield "endpoint proof", lambda: raw.update(proof="")
    yield "kernel event count", lambda: boot.pop(2)
    yield "entry PC", fault("K18_ENTRY","h=15 ","h=14 ",boot)
    yield "hart entry", fault("K18_HART","vector=2","vector=0",boot)
    yield "SMP summary", fault("K18_PASS","user=0","user=1",boot)
    yield "guest symbol map", lambda: record["guest"]["symbols"].update(start_kernel=0)
    yield "source mismatch", lambda: record["source_hashes"].pop("cores/cpu18/rtl/cpu18_core.sv")
    yield "source mismatch", lambda: record["cells"].pop("G001.endpoint")
    yield "ledger order", lambda: requirements["requirements"].pop()
    yield "interaction evidence", lambda: requirements["requirements"][7]["interaction_evidence"][0]["hit_cells"].pop()


def main():
    record, ledger = read(ARCHIVE), read(BASE/"requirements.json")
    check(record,ledger)
    n = 0
    for i,_ in enumerate(cases(record,ledger)):
        copy, rows = deepcopy(record), deepcopy(ledger)
        reason, mutate = list(cases(copy,rows))[i]
        mutate()
        try:
            check(copy,rows)
        except ValueError as exc:
            if reason not in str(exc):
                raise
            n += 1
        else:
            raise AssertionError("accepted damaged evidence: "+reason)
    print(f"CPU18 Wave 3 rejected {n} damaged records")


if __name__=="__main__":
    main()
