import re
import sys
from pathlib import Path
def verify(p):
    max64=2**64-1
    last=f'CPU15_LIFETIME_LAST epoch={max64} bits=64'
    expect=[last,f'CPU15_LIFETIME_LOCKED last={max64} returned=1 stale=1','CPU15_LIFETIME_PASS bits=64 cold_reopened=1']
    assert (p/'safe.exit').read_text().strip()=='0'
    assert (p/'safe.log').read_text().splitlines()==expect
    assert (p/'wrap.exit').read_text().strip()=='1'
    old,exact=(p/'wrap.log').read_text().splitlines()
    assert old==last and re.fullmatch(r'FATAL cpu15_lifetime_near_max_tb.sv:\d+: Assertion failed in cpu15_lifetime_near_max_tb.require: CPU15_LIFETIME_NO_WRAP_OR_ACK epoch=0 accepted=1 completed=1 stale=1',exact)
    print('VERIFIED_CPU15_SEEDED_64BIT_WARM_EPOCH_LIMIT safe=1 exact_wrap_negative=1')
if __name__=='__main__':
    verify(Path(sys.argv[1]))
