"""Verify the retained-trigger recovery ordering and byte-identical ablation traces."""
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
            obs=re.findall(r'^CPU15_RETAINED_TRIGGER_OBS variant=(\d+) roots=(\d+) restored=(\d+) blocked=(\d+) post_drain_predictions=(\d+) wrong_validations=(\d+) replays=(\d+) admission=(\d+) retained_return=(\d+) original_arch_token=(\d+) transport_token=(\d+) fresh_token=(\d+)$',log,re.M)
            rows_obs=[tuple(map(int,x)) for x in obs]
            assert [x[0] for x in rows_obs]==[0,3]
            x,y=rows_obs
            assert x[1:8]==(4,0,0,0,0,0,0) and x[8]>0 and x[9]==x[11]==0
            assert y[1:3]==(4,1) and y[3]>100 and y[4:7]==(1,1,1) and y[7]>y[8]>0
            assert 0<y[9]<y[11] and y[10]>0
            assert re.search(r'^CPU15_EVAL_PASS cases=2 records=78 comparisons=39 checks=[1-9]\d+$',log,re.M)
            rows=[x.split() for x in p.with_suffix('.trace').read_text().splitlines()]
            assert [(int(a),int(b),int(c)) for a,b,c,_ in rows] == [(4,b,c) for b in (0,3) for c in range(39)]
            traces=[tuple(x[3] for x in rows[v*39:(v+1)*39]) for v in range(2)]
            assert all(t==traces[0] for t in traces)
            full.append(traces[0])
            results.append({'width':w,'seed':seed,'records':78,'comparisons':39,'post_drain_wrong_prediction_replays':1,'observed_timing_by_variant':rows_obs,'architectural_trace_sha256':sha256('\n'.join(traces[0]).encode()).hexdigest()})
    assert all(t==full[0] for t in full)
    return results

if __name__=='__main__':
    c=argparse.ArgumentParser();c.add_argument('out',type=Path);c.add_argument('--width',action='append',type=int,choices=(4,6));a=c.parse_args()
    print(json.dumps(verify(a.out,a.width or (4,6)),indent=2))
