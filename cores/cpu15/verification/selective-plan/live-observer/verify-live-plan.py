#!/usr/bin/env python3
import re
import sys
from pathlib import Path

def verify(root):
    records=0
    cases=[]
    for seed in (1,42):
        stem=root/f"seed-{seed}"
        log=stem.with_suffix(".log").read_text()
        if stem.with_suffix(".exit").read_text().strip()!="0" or re.search(r'%Fatal|%Error|Assertion failed',log):
            raise ValueError(f"native observer failed for seed {seed}")
        if log.count(f"CPU15_SELECTIVE_LIVE_BEGIN seed={seed} width=6 profiles=1 epochs=1")!=1:
            raise ValueError(f"unexpected profile or seed {seed}")
        plans=re.findall(r'^CPU15_SELECTIVE_LIVE_MASK cycle=(\d+) root=(\d+) replay_count=3 retain_count=(\d+)$',log,re.M)
        if len(plans)!=1 or int(plans[0][2])<2:
            raise ValueError(f"missing distinct core-observed mask for seed {seed}")
        # Copied fixture's diagnostic branch count now records plan observations.
        rows=re.findall(r'^CPU15_SELECTIVE_LIVE_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',log,re.M)
        if len(rows)!=1 or int(rows[0])==0 or log.count('CPU15_SELECTIVE_LIVE_PASS cases=1 ')!=1:
            raise ValueError(f"missing core architectural oracle for seed {seed}")
        records+=int(rows[0]);cases.append((seed,*map(int,plans[0])))
    print("VERIFIED_REAL_POLICY_WINDOW ticks_owner_retained",cases,"architectural_records",records)
if __name__=="__main__":
    verify(Path(sys.argv[1]))
