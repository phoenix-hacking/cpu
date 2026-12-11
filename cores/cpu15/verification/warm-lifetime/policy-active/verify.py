import re
import sys
from pathlib import Path
def check(root):
    result=[]
    for seed in (1,42):
        base=root/f'seed-{seed}'
        log=base.with_suffix('.log').read_text()
        assert base.with_suffix('.exit').read_text().strip()=='0' and not re.search(r'%Fatal|%Error|Assertion failed',log)
        assert log.count(f'CPU15_LIFETIME_ACTIVE_BEGIN seed={seed} width=6 profiles=2 epoch_bits=1')==1
        out=re.findall(r'^CPU15_LIFETIME_ACTIVE_CASE profile=(\d+) records=(\d+) predictions=2 validations=2 replays=(\d+) stale=1 warm_done=1 locked=1 owners=(\d+)$',log,re.M)
        v=[tuple(map(int,line)) for line in out]
        assert len(v)==2 and v[0][:3]==(0,54,0) and v[1][:3]==(1,52,2) and min(x[3] for x in v)>0
        assert len(re.findall(r'^CPU15_LIFETIME_ACTIVE_PASS cases=2 cycles=\d+ checks=\d+ records=106 predictions=4 uses=8 validations=4 replays=2 branches=4 warm_resets=2 duplicate_responses=2 owners=\d+ reused_owners=\d+ stores=8 coverage_hit=22 coverage_defined=26$',log,re.M))==1
        result.append(dict(seed=seed,retirements=106,match_profiles=1,wrong_profiles=1,terminal_locks=2,warm_success_before_limit=2,rejected_old_responses=2))
    return result
if __name__=='__main__':
    print('VERIFIED_CPU15_LIFETIME_ACTIVE',check(Path(sys.argv[1])))
