"""Reject specific damage to every Wave 3 family before checking equality."""
from copy import deepcopy
from run3 import ARCHIVE, BASE, PRIOR, read
import audit


def cases(record,ledger):
    raw = record["raw"]
    boots = record["guest"]["boots"]
    yield "joint pressure", lambda: raw["pressure"]["19"].__setitem__(-2,"P19_CLASS kind=7 stalled=0")
    yield "RMW matrix", lambda: raw["pressure"]["73"].__setitem__(1,raw["pressure"]["73"][0])
    yield "LR/SC", lambda: raw["pressure"]["19"].__setitem__(27,"P19_LRSC success=1 failure=6")
    yield "retrain cross", lambda: raw["restart"].pop(100)
    yield "epoch accounting", lambda: raw["restart"].__setitem__(-1,raw["restart"][-1].replace("18432","1"))
    yield "controller proof", lambda: raw["proof"].clear()
    yield "workload count", lambda: raw["inherited"]["19"].pop()
    yield "load sweep", lambda: raw["loads"].pop()
    yield "source service", lambda: raw["loads"][0].__setitem__(2,raw["loads"][0][3])
    yield "application metrics", lambda: raw["loads"][0].__setitem__(-1,raw["loads"][0][-1].replace("links=48","links=1"))
    yield "guest hashes", lambda: record["guest"]["artifacts"].pop("h15.hex")
    yield "boot orders", lambda: boots.pop()
    yield "entry PC or role", lambda: boots[1].__setitem__(0,boots[0][0])
    yield "kernel summary", lambda: boots[0].__setitem__(-1,boots[0][-1].replace("user=0","user=1"))
    yield "hart entry", lambda: boots[1].__setitem__(63,boots[1][63].replace("vector=2","vector=0"))
    yield "record or source", lambda: record["protocol_graph"].update(acyclic=False)
    yield "record or source", lambda: record["source_hashes"].pop("cores/cpu19/rtl/cpu19_home.sv")
    yield "interaction mapping", lambda: ledger["requirements"][8]["interaction_evidence"][0]["hit_cells"].pop()


def main():
    original,ledger,prior = read(ARCHIVE),read(BASE/"requirements.json"),read(PRIOR)
    audit.check(original,ledger,prior)
    rejected = 0
    for i,_ in enumerate(cases(original,ledger)):
        r,m = deepcopy(original),deepcopy(ledger)
        expected,damage = list(cases(r,m))[i]
        damage()
        try:
            audit.check(r,m,prior)
        except ValueError as exc:
            if expected not in str(exc):
                raise
            rejected+=1
        else:
            raise AssertionError("missed "+expected)
    print(f"CPU19 rejected {rejected} damaged Wave 3 records and mappings")


if __name__=="__main__":
    main()
