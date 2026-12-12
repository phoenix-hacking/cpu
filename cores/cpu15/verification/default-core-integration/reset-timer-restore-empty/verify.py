"""Check exact RESTORE-state zero-outstanding warm reset and held timer oracle results."""
from pathlib import Path
import argparse,json,re

def req(ok, msg):
    if not ok: raise ValueError(msg)

def record(text, key):
    rows = re.findall(r'^'+key+r' (.+)$', text, re.M)
    req(len(rows)==1, 'missing or duplicated '+key)
    return {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)', rows[0])}

def verify(text,width,seed):
    req('%Fatal' not in text and '%Error' not in text, 'native failure present')
    head = record(text, 'CPU15_POLICY_RECOVERY_BEGIN')
    req(head=={'seed':seed,'width':width,'profiles':1},'wrong elaboration or seed')
    x = record(text, 'CPU15_RESET_TIMER_RESTORE_EMPTY_CHECKED')
    y = record(text, 'CPU15_POLICY_RECOVERY_PASS')
    h = record(text, 'CPU15_RESET_TIMER_LEVEL_CHECKED')
    req(h['width']==width and h['seed']==seed and h['mret_count']==1, 'missing held-level trap return')
    req(x['local_reset']<h['rearm']<=h['irq']<=y['cycles'], 'wrong reset/rearm/interrupt ordering')
    req((x['width'],x['seed'],x['records'],x['stale'])==(width,seed,67,1), 'wrong exact cross product')
    req(0<x['drained_trigger']<x['restore']<x['local_reset']<=y['cycles'], 'wrong trigger/restore/reset ordering')
    for k,v in {
      'cases':1, 'architectural_records':67, 'before_reset_records':20,
      'after_reset_records':47, 'physical_writes':4, 'coherent_stores':4,
      'entries':1, 'captures':1, 'acknowledgements':1, 'restores':1,
      'warm_resets':1, 'duplicate_responses':1, 'canceled_prefetches':1,
      'drain_trigger_returns':0, 'drain_trigger_acknowledgements':0,
    }.items():
      req(y.get(k)==v,'wrong reset oracle summary: '+k)
    req(y['held_reset_cycles']==0 and y['owners']>0 and y['checks']>0, 'missing held provider/drain work')
    return {'scenario':x,'recovery_oracle':y,'held_level':h}

def main():
    cli=argparse.ArgumentParser()
    cli.add_argument('root',type=Path); cli.add_argument('--width',type=int,choices=(4,6),action='append')
    opt=cli.parse_args()
    out=[]
    for width in opt.width or (4,6):
      for seed in (1,42):
        p=opt.root/f'w{width}'/f'seed-{seed}'
        req(p.with_suffix('.exit').read_text().strip()=='0',f'width {width} seed {seed}: failed run')
        out.append(verify(p.with_suffix('.log').read_text(),width,seed))
    print(json.dumps(out,indent=2))
if __name__=='__main__': main()
