#!/usr/bin/env python3
import re
import sys
from pathlib import Path

def require(condition, message):
    if not condition:
        raise SystemExit(message)

def verify(directory):
    good=(directory/'good.log').read_text()
    bad=(directory/'bad.log').read_text()
    require((directory/'good.exit').read_text().strip()=='0' and (directory/'bad.exit').read_text().strip() in {'1','134'},
            'Expected positive exit 0 and exact simulator assertion failure')
    pattern=r'^CHECKED CPU15_WARM_EPOCH cycles=(\d+) tags=1 recycles=(\d+)/(\d+) stale=0/0 resets=1/0 overlap=(\d+) events=(\d+)/(\d+)$'
    results=re.findall(pattern,good,re.M)
    require(len(results)==1 and not re.search('%Fatal|%Error',good) and 'CPU15_WARM_EPOCH_OK' in good,
            'No unique genuine positive receipt')
    require('CPU15_WARM_EPOCH_BAD' in bad and 'CPU15_WARM_EPOCH_WRONG_DATA' in bad and 'CHECKED CPU15_WARM_EPOCH ' not in bad
            and not re.search(r'watchdog|UNSAFE_ACK|NONZERO_TAG|COVERAGE',bad), 'Unexpected negative outcome')
    cycles,r0,r1,overlap,i0,i1=map(int,results[0])
    require(0<overlap<cycles<350000 and min(r0,r1)>0 and min(i0,i1)>0,'Missing overlap, retirement or recycle coverage')
    return cycles, (r0,r1), overlap, (i0,i1)

if __name__=='__main__':
    print('Verified warm-reset/recycle edge and coherent restart:',verify(Path(sys.argv[1])))
