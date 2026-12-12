from pathlib import Path
import re,sys
def unique(pattern,log):
    r=re.findall(pattern,log,re.M)
    if len(r)!=1:raise ValueError(pattern)
    return r[0]
p=Path(sys.argv[1])
for n in (1,42):
    b=p/'healthy'/f'seed-{n}'
    s=b.with_suffix('.log').read_text()
    assert b.with_suffix('.exit').read_text().strip()=='0' and not re.search(r'%Fatal|%Error|Assertion failed',s)
    unique(fr'^CPU15_STORE_VISIBILITY_BEGIN seed={n} width=4 profiles=1 epochs=1$',s)
    unique(r'^CPU15_STORE_VISIBILITY_PORT accepted=1 validated=12 external=12 addr=0000000080004040$',s)
    r=int(unique(r'^CPU15_STORE_VISIBILITY_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',s))
    assert r==136 and s.count('CPU15_STORE_VISIBILITY_PASS cases=1 ')==1
b=p/'mutant'/'seed-1'
s=b.with_suffix('.log').read_text()
assert b.with_suffix('.exit').read_text().strip()=='1'
unique(r'^CPU15_STORE_VISIBILITY_BEGIN seed=1 width=4 profiles=1 epochs=1$',s)
vis=unique(r'^CPU15_STORE_VISIBILITY_PORT accepted=1 validated=12 external=10 addr=0000000080004040$',s)
err=unique(r'^.*(?:%Fatal|FATAL):? .*CPU15_ACTIVE_STORE_ORACLE.*physical write differs from next independently decoded architectural store or bypasses validation.*$',s)
assert s.index(vis)<s.index(err) and 'CPU15_STORE_VISIBILITY_PASS' not in s and 'CPU15_ACTIVE_TRANSPORT_SEND' not in s
print('VERIFIED_CPU15_STORE_VISIBILITY healthy_retirements=272 exact_bus_mutant=1')
