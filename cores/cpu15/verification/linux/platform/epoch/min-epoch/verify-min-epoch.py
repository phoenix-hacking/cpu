#!/usr/bin/env python3
import re
import sys
from pathlib import Path

def require(condition, message):
    if not condition:
        raise SystemExit(message)

def verified(directory):
    good=(directory/'good.log').read_text()
    bad=(directory/'bad.log').read_text()
    require((directory/'good.exit').read_text().strip()=='0' and
            (directory/'bad.exit').read_text().strip() in {'1','134'}, 'Expected positive exit 0 and specific simulator assertion failure')
    token=re.compile(r'^CHECKED CPU15_MIN_EPOCH cycles=(\d+) tags=1 recycles=(\d+)/(\d+) stale=0/0 events=(\d+)/(\d+) rounds=32$',re.M)
    results=token.findall(good)
    require(len(results)==1 and not re.search('%Fatal|%Error',good) and 'CPU15_MIN_EPOCH_OK' in good,
            'No unique genuine positive receipt')
    require('CPU15_MIN_EPOCH_BAD' in bad and 'CPU15_MIN_EPOCH_WRONG_DATA' in bad and 'CHECKED CPU15_MIN_EPOCH ' not in bad
            and not re.search(r'watchdog|UNSAFE_ACK|NONZERO_TAG',bad), 'Unexpected negative outcome')
    cycles,r0,r1,i0,i1=map(int,results[0])
    require(0<cycles<400000 and min(r0,r1)>=32 and min(i0,i1)>=100,'Missing architecture or recycle counter coverage')
    return cycles, (r0,r1), (i0,i1)

if __name__=='__main__':
    print('Verified CPU15 minimum-one-tag end-to-end with wrong signature rejected:',verified(Path(sys.argv[1])))
