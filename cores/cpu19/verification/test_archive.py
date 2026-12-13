"""Independent rejection tests for the archived mesh evidence."""
from copy import deepcopy
import json
from pathlib import Path
from run import ARCHIVE, validate


def flip(lines,prefix,old,new):
    i=next(i for i,line in enumerate(lines) if line.startswith(prefix) and old in line)
    lines[i]=lines[i].replace(old,new,1)


def cases(record,ledger):
    data=record["raw"]
    r=data["runs"]["19"]
    unit=data["unit"]
    yield "native cross", lambda: data["native"].pop()
    yield "native cross", lambda: data["native"][0].__setitem__(3,0)
    yield "UVM summary", lambda: data["uvm"].__setitem__(-1,"UVM_FATAL :    1")
    yield "frame coverage", lambda: flip(unit,"N19_FRAME_CASE","length=4","length=5")
    yield "owner coverage", lambda: flip(unit,"N19_OWNER","reuse=1","reuse=0")
    yield "service coverage", lambda: flip(unit,"N19_SERVICE","slots=3","slots=2")
    yield "head of line", lambda: flip(unit,"N19_HOL","early=0","early=1")
    yield "route length", lambda: flip(r["0"],"N19_HOP","count=32","count=31")
    yield "rejection matrix", lambda: flip(r["2"],"N19_ERROR","full=1","full=0")
    yield "wrap matrix", lambda: flip(r["2"],"N19_WRAP","delayed=1","delayed=0")
    yield "physical links", lambda: flip(r["1"],"N19_EDGE","src=0 ","src=1 ")
    yield "credit boundaries", lambda: flip(r["1"],"N19_CREDIT","action=3","action=2")
    yield "load counters", lambda: flip(r["1"],"N19_LOAD","bytes=30720","bytes=0")
    yield "delivery accounting", lambda: flip(r["1"],"N19_PASS","delivered=24576","delivered=24575")
    yield "coherent program", lambda: flip(r["system"],"N19_SYSTEM","harts=32","harts=31")
    yield "coherent program", lambda: flip(r["system"],"N19_SYSTEM","atomic=32","atomic=31")
    yield "negative control", lambda: data["negative"]["merged_reply"].__setitem__(2,"timeout")
    yield "mutants", lambda: data["negative"].pop("tail_stuck")
    yield "campaigns", lambda: data["runs"].pop("73")
    yield "source mismatch", lambda: record["source_hashes"].pop("cores/cpu19/rtl/cpu19_router.sv")
    yield "source mismatch", lambda: record["xy_graph"].update(acyclic=False)
    yield "ledger", lambda: ledger["requirements"][0]["interaction_evidence"][0]["hit_cells"].pop()
    yield "premature closure", lambda: ledger["requirements"][6].update(status="checked")


def main():
    original=json.loads(ARCHIVE.read_text())
    ledger=json.loads(Path("verification/requirements.json").read_text())
    validate(original,ledger)
    rejected=0
    for i,_ in enumerate(cases(original,ledger)):
        r,m=deepcopy(original),deepcopy(ledger)
        expected,damage=list(cases(r,m))[i]
        damage()
        try:
            validate(r,m)
        except ValueError as exc:
            if expected not in str(exc):
                raise
            rejected+=1
        else:
            raise AssertionError("missed "+expected)
    print(f"CPU19 rejected {rejected} damaged records and mappings")


if __name__=="__main__":
    main()
