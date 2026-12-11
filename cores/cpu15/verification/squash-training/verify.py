import re
import sys
from pathlib import Path
def unique(pattern, s):
    rows=re.findall(pattern,s,re.M)
    if len(rows)!=1: raise ValueError(pattern)
    return rows[0]
def verify(p):
    rows=[]
    for seed in (1,42):
        q=p/'healthy'/f'seed-{seed}'
        s=q.with_suffix('.log').read_text()
        assert q.with_suffix('.exit').read_text().strip()=='0' and not re.search(r'%Fatal|%Error|Assertion failed',s)
        unique(fr'^CPU15_TRAIN_CHECK_BEGIN seed={seed} width=6 profiles=1 epochs=1$',s)
        old=int(unique(r'^CPU15_TRAIN_CHECK_KILLED token=(\d+) pc=0000000080000100$',s))
        same,fresh=map(int,unique(r'^CPU15_TRAIN_CHECK_TRAINED old_token=(\d+) fresh_token=(\d+) value=9$',s))
        n=int(unique(r'^CPU15_TRAIN_CHECK_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',s))
        assert old==same and fresh>old and n==136 and s.count('CPU15_TRAIN_CHECK_PASS cases=1 ')==1
        rows.append(dict(seed=seed,squashed_token=old,fresh_token=fresh,retirements=n))
    q=p/'mutant'/'seed-1'
    s=q.with_suffix('.log').read_text()
    assert q.with_suffix('.exit').read_text().strip()=='1'
    unique(r'^CPU15_TRAIN_CHECK_BEGIN seed=1 width=6 profiles=1 epochs=1$',s)
    unique(r'^.*(?:%Fatal|FATAL):? .*CPU15_TRAIN_CHECK_SQUASHED_TRAINED.*real wrong-value replay trained the killed load owner before retirement.*$',s)
    assert len(re.findall(r'%Fatal|^FATAL:',s,re.M))==1 and 'CPU15_TRAIN_CHECK_PASS' not in s
    return rows
if __name__=='__main__':
    print('VERIFIED_CPU15_SQUASH_TRAIN',verify(Path(sys.argv[1])))
