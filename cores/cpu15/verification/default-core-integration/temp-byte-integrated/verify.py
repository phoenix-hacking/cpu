"""Verify the actual core temporary-byte behavior and byte-identical ablation traces."""
from hashlib import sha256
from pathlib import Path
import argparse,json,re

def verify(out, widths=(4,6)):
    results=[]
    full=[]
    for w in widths:
        for seed in (1,42):
            p=out/f'w{w}'/f'seed-{seed}'
            assert p.with_suffix('.exit').read_text().strip()=='0'
            log=p.with_suffix('.log').read_text()
            assert '%Fatal' not in log and '%Error' not in log
            assert re.search(fr'^CPU15_EVAL_BEGIN seed={seed} width={w}\b',log,re.M)
            obs=re.findall(r'^CPU15_TEMP_BYTE_OBS variant=(\d+) pseudo=(\d+) byte=(\d+) half=(\d+) word=(\d+) double=(\d+) known=(\d+) mixed=(\d+) evicted=(\d+) evictions=(\d+) poisoned_stores=(\d+) data_prefetch=(\d+)$',log,re.M)
            rows_obs=[tuple(map(int,x)) for x in obs]
            assert rows_obs==[(i,)+(0,)*11 if i<2 else (i,10,2,1,1,2,1,1,1,1,1,0) for i in range(4)]
            assert re.search(r'^CPU15_EVAL_PASS cases=4 records=52 comparisons=39 checks=[1-9]\d+$',log,re.M)
            rows=[x.split() for x in p.with_suffix('.trace').read_text().splitlines()]
            assert [(int(a),int(b),int(c)) for a,b,c,_ in rows] == [(4,b,c) for b in range(4) for c in range(13)]
            traces=[tuple(x[3] for x in rows[v*13:(v+1)*13]) for v in range(4)]
            assert all(t==traces[0] for t in traces)
            full.append(traces[0])
            results.append({'width':w,'seed':seed,'records':52,'comparisons':39,'mixed_forward_and_poison_loads':2,'observations_by_variant':rows_obs,'architectural_trace_sha256':sha256('\n'.join(traces[0]).encode()).hexdigest()})
    assert all(t==full[0] for t in full)
    return results

if __name__=='__main__':
    c=argparse.ArgumentParser();c.add_argument('out',type=Path);c.add_argument('--width',action='append',type=int,choices=(4,6));a=c.parse_args()
    print(json.dumps(verify(a.out,a.width or (4,6)),indent=2))
