import re
import sys
from pathlib import Path
def unique(p,s):
    rows=re.findall(p,s,re.M)
    if len(rows)!=1:raise ValueError(p)
    return rows[0]
def check(root):
    rows=[]
    for seed in (1,42):
        p=root/f'seed-{seed}'
        log=p.with_suffix('.log').read_text()
        assert p.with_suffix('.exit').read_text().strip()=='0' and not re.search(r'%Fatal|%Error|Assertion failed',log)
        unique(fr'^CPU15_IRQ_REPLAY_BEGIN seed={seed} width=6 profiles=1 epochs=1$',log)
        valid,owner=map(int,unique(r'^CPU15_IRQ_REPLAY_VALIDATION epoch=0 cycle=(\d+) token=(\d+)$',log))
        replay,root_token,younger=map(int,unique(r'^CPU15_IRQ_REPLAY_OVERLAP epoch=0 cycle=(\d+) replay=(\d+) branch=(\d+)$',log))
        gated=int(unique(r'^CPU15_SELECTIVE_FALLBACK_TIMER_OVERLAP root=(\d+) plan=0 context=0$',log))
        raised,taken=map(int,unique(r'^CPU15_IRQ_REPLAY_TAKEN raised=(\d+) taken=(\d+) pc=0000000080000100$',log))
        archived,next_id=map(int,unique(r'^CPU15_IRQ_REPLAY_RETRY old_id=(\d+) new_id=(\d+) value=9$',log))
        n=int(unique(r'^CPU15_IRQ_REPLAY_CASE profile=1 records=(\d+) predictions=1 uses=2 validations=1 replays=1 branches=1 duplicates=0 owners=47 warm_resets=0 epochs=1$',log))
        assert valid+1==replay==raised and taken==replay+2 and gated==root_token==owner<younger and archived<next_id
        assert n==40 and log.count('CPU15_IRQ_REPLAY_PASS cases=1 ')==1
        rows.append({'seed':seed,'raised_and_replay_cycle':replay,'taken_cycle':taken,'root_token':root_token,'younger_token':younger,'load_tag_before':archived,'load_tag_after':next_id,'records':n})
    return rows
if __name__=='__main__':
    print('VERIFIED_CPU15_SELECTIVE_FALLBACK_TIMER',check(Path(sys.argv[1])))
