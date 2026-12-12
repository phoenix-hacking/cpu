from pathlib import Path
import re
import sys
root=Path(sys.argv[1])
for seed in (1,42):
    p=root/f'seed-{seed}'
    content=p.with_suffix('.log').read_text()
    assert p.with_suffix('.exit').read_text().strip()=='0' and '%Fatal' not in content and '%Error' not in content,seed
    assert content.count(f'CPU15_SELECTIVE_FALLBACK_BEGIN seed={seed} width=6 profiles=1 epochs=1')==1,seed
    old=re.findall(r'^CPU15_SELECTIVE_FALLBACK_INCLUSIVE ordinary_prediction=1 held=0 selective=0 token=(\d+)$',content,re.M)
    fresh=re.findall(r'^CPU15_SELECTIVE_FALLBACK_FRESH_ROOT old=(\d+) new=(\d+) value=9$',content,re.M)
    assert len(old)==1 and len(fresh)==1 and fresh[0][0]==old[0] and int(fresh[0][1])>int(old[0]),seed
    rows=re.findall(r'^CPU15_SELECTIVE_FALLBACK_CASE profile=1 records=(\d+) predictions=1 uses=\d+ validations=1 replays=1 branches=1 duplicates=0 owners=\d+ warm_resets=0 epochs=1$',content,re.M)
    assert len(rows)==1 and int(rows[0])>0 and content.count('CPU15_SELECTIVE_FALLBACK_PASS cases=1 ')==1,seed
    print('VERIFIED_CPU15_INCLUSIVE_FALLBACK',seed,*fresh[0],rows[0])
