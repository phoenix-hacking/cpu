"""Verify the actual core same-bank refill arbitration and byte-identical ablation traces."""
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
            obs=re.findall(r'^CPU15_BANK_COLLISION_OBS variant=(\d+) reject_overlap=(\d+) accepted=(\d+) rejects=(\d+) root_return=(\d+) overlap_cycle=(\d+) wrong_path=(\d+)$',log,re.M)
            rows_obs=[tuple(map(int,x)) for x in obs]
            assert [x[0] for x in rows_obs]==list(range(4))
            for variant,overlap,accepted,rejects,ret,collision,wrong_path in rows_obs:
                assert wrong_path==0 and ret>0
                if variant<2:
                    assert (overlap,accepted,rejects,collision)==(0,0,0,0)
                else:
                    assert (overlap,accepted,rejects)==(1,0,1) and collision==ret+1
            assert re.search(r'^CPU15_EVAL_PASS cases=4 records=52 comparisons=39 checks=[1-9]\d+$',log,re.M)
            rows=[x.split() for x in p.with_suffix('.trace').read_text().splitlines()]
            assert [(int(a),int(b),int(c)) for a,b,c,_ in rows] == [(4,b,c) for b in range(4) for c in range(13)]
            traces=[tuple(x[3] for x in rows[v*13:(v+1)*13]) for v in range(4)]
            assert all(t==traces[0] for t in traces)
            full.append(traces[0])
            results.append({'width':w,'seed':seed,'records':52,'comparisons':39,'coincident_refill_rejections':2,'observed_timing_by_variant':rows_obs,'architectural_trace_sha256':sha256('\n'.join(traces[0]).encode()).hexdigest()})
    assert all(t==full[0] for t in full)
    return results

if __name__=='__main__':
    c=argparse.ArgumentParser();c.add_argument('out',type=Path);c.add_argument('--width',action='append',type=int,choices=(4,6));a=c.parse_args()
    print(json.dumps(verify(a.out,a.width or (4,6)),indent=2))
