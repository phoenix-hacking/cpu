import re
import sys
from pathlib import Path
def verify(p:Path):
    for width,last in [(1,1),(2,3)]:
        q=p/f'{width}-safe'
        want=[f'CPU15_LIFETIME_LAST epoch={last} bits={width}',f'CPU15_LIFETIME_LOCKED last={last} returned=1 stale=1',f'CPU15_LIFETIME_PASS bits={width} cold_reopened=1']
        if q.with_suffix('.exit').read_text().strip()!='0' or q.with_suffix('.log').read_text().splitlines()!=want:
            raise ValueError(f'healthy {width}-bit drain, lock, and cold recovery not demonstrated')
    q=p/'2-wrap'
    old,fatal=q.with_suffix('.log').read_text().splitlines()
    if q.with_suffix('.exit').read_text().strip()!='1' or old!='CPU15_LIFETIME_LAST epoch=3 bits=2' or not re.fullmatch(
        r'FATAL cpu15_lifetime_tb.sv:\d+: Assertion failed in cpu15_lifetime_tb.require: CPU15_LIFETIME_NO_WRAP_OR_ACK epoch=0 accepted=1 completed=1 stale=1',fatal):
        raise ValueError('wrong negative failure')
    print('VERIFIED_CPU15_WARM_EPOCH_GUARD healthy=2 exact_wrap_negative=1')
if __name__=='__main__':
    verify(Path(sys.argv[1]))
