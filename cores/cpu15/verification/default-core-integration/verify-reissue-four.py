#!/usr/bin/env python3
import re
import sys
from pathlib import Path

def check(root):
    results=[]
    for seed in (1,42):
        base=root/f"seed-{seed}"
        log=base.with_suffix(".log").read_text()
        def req(test, message):
            if not test:raise ValueError(f"seed {seed}: {message}")
        req(base.with_suffix(".exit").read_text().strip()=='0' and not re.search(r'%Fatal|%Error', log), 'nonzero or fatal')
        req(log.count(f"CPU15_SELECTIVE_EXECUTE_BEGIN seed={seed} width=4 profiles=1 epochs=1")==1,'wrong fixture or duplicate begin')
        waits=re.findall(r'^CPU15_SELECTIVE_EXECUTE_WAIT cycle=(\d+) deferral=(\d+)$',log,re.M)
        if waits:
            ww=[tuple(map(int,x)) for x in waits]
            req(len(ww)<=4 and [f[1] for f in ww]==list(range(len(ww))) and
                [f[0] for f in ww]==list(range(ww[0][0],ww[0][0]+len(ww))),'unbounded or non-consecutive wait')
        req(log.count('CPU15_SELECTIVE_EXECUTE_PRECONDITION value=1 root_ready=1 settled=1 plan=1 context=1')==1,'safety preconditions were not observed')
        ms=re.findall(r'^CPU15_SELECTIVE_EXECUTE_MASK cycle=(\d+) root=(\d+) replay_count=3 retain_count=(\d+)$',log,re.M)
        req(len(ms)==1 and int(ms[0][2])>=2,'incorrect mask')
        issue=re.findall(r'^CPU15_SELECTIVE_EXECUTE_ISSUE repaired=(\d+) kept=(\d+) reissued=2 kept_issues=1$',log,re.M)
        req(len(issue)==2 and len({int(k) for row in issue for k in row})==4 and
            min(int(k) for row in issue for k in row)>int(ms[0][1]),'no actual targeted reissue or kept result')
        rows=re.findall(r'^CPU15_SELECTIVE_EXECUTE_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',log,re.M)
        req(len(rows)==1 and int(rows[0])>0 and log.count('CPU15_SELECTIVE_EXECUTE_PASS cases=1 ')==1,'no full architectural oracle')
        results.append((seed,int(rows[0]),len(waits),tuple(map(int,ms[0])),issue))
    return results
if __name__=='__main__':
    print("VERIFIED_CPU15_BOUNDED_SELECTIVE_EXECUTE",check(Path(sys.argv[1])))
