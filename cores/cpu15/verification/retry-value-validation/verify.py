import re
import sys
from pathlib import Path
def unique(pattern, s):
    rows=re.findall(pattern,s,re.M)
    if len(rows)!=1: raise ValueError(pattern)
    return rows[0]
def verify(p):
    results=[]
    for seed in (1,42):
        q=p/'healthy'/f'seed-{seed}'
        log=q.with_suffix('.log').read_text()
        assert q.with_suffix('.exit').read_text().strip()=='0' and not re.search(r'%Fatal|%Error|Assertion failed',log)
        unique(fr'^CPU15_VALIDATE_RETIRE_BEGIN seed={seed} width=6 profiles=1 epochs=1$',log)
        old,new=map(int,unique(r'^CPU15_VALIDATE_RETIRE_DURABLE old=(\d+) fresh=(\d+) validated=9 written=9$',log))
        n=int(unique(r'^CPU15_VALIDATE_RETIRE_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',log))
        assert old<new and n==136 and log.count('CPU15_VALIDATE_RETIRE_PASS cases=1 ')==1
        results.append(dict(seed=seed,old=old,fresh=new,retirements=n))
    q=p/'mutant'/'seed-1'
    log=q.with_suffix('.log').read_text()
    assert q.with_suffix('.exit').read_text().strip()=='1' and '%Error: Exiting due' not in log
    unique(r'^CPU15_VALIDATE_RETIRE_BEGIN seed=1 width=6 profiles=1 epochs=1$',log)
    old,new=map(int,unique(r'^CPU15_VALIDATE_RETIRE_DURABLE old=(\d+) fresh=(\d+) validated=9 written=7$',log))
    assert old==results[0]['old'] and new==results[0]['fresh']
    failed=unique(r'^.*(?:%Fatal|FATAL):? .*CPU15_ACTIVE_ARCHITECTURE.*integer pc=0000000080000100 rd=\s*5/\s*5 value=0000000000000007/0000000000000009.*$',log)
    assert log.index('validated=9 written=7')<log.index(failed) and 'CPU15_VALIDATE_RETIRE_PASS' not in log
    return results
if __name__=='__main__':
    print('VERIFIED_CPU15_RETRY_VALUE',verify(Path(sys.argv[1])))
