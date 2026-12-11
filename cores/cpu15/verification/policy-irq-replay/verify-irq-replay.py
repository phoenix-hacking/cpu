#!/usr/bin/env python3
import re
import sys
from pathlib import Path

def require(condition, message):
    if not condition:
        raise SystemExit(message)

def unique(pattern, text, seed):
    rows=re.findall(pattern,text,flags=re.MULTILINE)
    require(len(rows)==1,f"missing or duplicate checked marker for seed {seed}: {pattern}")
    return rows[0]

def verify(root):
    records=0
    schedule=[]
    for seed in (1,42):
        base=root/f"seed-{seed}"
        log=base.with_suffix(".log").read_text()
        require(base.with_suffix(".exit").read_text().strip()=="0",f"nonzero run exit for seed {seed}")
        require(not re.search(r"%Fatal|%Error|Assertion failed|Aborting",log),f"failed simulation for seed {seed}")
        unique(fr"^CPU15_IRQ_REPLAY_BEGIN seed={seed} width=6 profiles=1 epochs=1$",log,seed)
        validated, owner=map(int,unique(r"^CPU15_IRQ_REPLAY_VALIDATION epoch=0 cycle=(\d+) token=(\d+)$",log,seed))
        replay, older, younger=map(int,unique(r"^CPU15_IRQ_REPLAY_OVERLAP epoch=0 cycle=(\d+) replay=(\d+) branch=(\d+)$",log,seed))
        raised,taken,pc=unique(r"^CPU15_IRQ_REPLAY_TAKEN raised=(\d+) taken=(\d+) pc=([0-9a-fA-F]{16})$",log,seed)
        require(validated+1==replay==int(raised)<int(taken) and owner==older<younger and int(pc,16)==0x80000100,
                f"mismatched event order or precise boundary for seed {seed}")
        old_id,new_id=map(int,unique(r"^CPU15_IRQ_REPLAY_RETRY old_id=(\d+) new_id=(\d+) value=9$",log,seed))
        require(old_id<new_id,f"unqualified retry identity for seed {seed}")
        records+=int(unique(r"^CPU15_IRQ_REPLAY_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$",log,seed))
        require(log.count("CPU15_IRQ_REPLAY_PASS cases=1 ")==1,f"missing end-to-end reference check for seed {seed}")
        schedule.append((seed,validated,replay,int(taken),older,younger))
    return records,schedule

if __name__=='__main__':
    print("VERIFIED_CPU15_IRQ_REPLAY",verify(Path(sys.argv[1])))
