"""Check matching ENTRY and early EXPLORATION reset traces and rearm."""
from pathlib import Path
import argparse,json,re

def rows(txt,key):
 return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',s)}
    for s in  re.findall(r'^'+key+r' (.+)$',txt,re.M)]

def verify(txt,width,seed):
 assert '%Fatal' not in txt and '%Error' not in txt and 'Aborting' not in txt
 assert rows(txt,'CPU15_POLICY_RECOVERY_BEGIN')==[{'seed':seed,'width':width,'profiles':2}]
 scenario=rows(txt,'CPU15_RESET_TIMER_EARLY_CHECKED')
 irq=rows(txt,'CPU15_RESET_TIMER_LEVEL_CHECKED')
 case=rows(txt,'CPU15_POLICY_RECOVERY_CASE')
 totals=rows(txt,'CPU15_POLICY_RECOVERY_PASS')
 assert len(scenario)==len(irq)==len(case)==2 and len(totals)==1
 total=totals[0]
 for i,(r,h,c) in enumerate(zip(scenario,irq,case)):
  assert r['width']==h['width']==width and r['seed']==h['seed']==seed and r['profile']==h['profile']==c['profile']==i
  assert r['records']==c['architectural_records']==67 and r['stale']==c['duplicate_responses']==h['mret_count']==1
  assert c['target_state']==i+1 and c['pseudo']==c['prefetch_admissions']==c['canceled_prefetches']==0
  assert 0<r['restore']<r['later_trigger']<r['local_reset']<h['rearm']<=h['irq']
 expected={'cases':2,'architectural_records':134,'before_reset_records':40,'after_reset_records':94,'physical_writes':8,
  'coherent_stores':8,'entries':2,'captures':2,'acknowledgements':2,'restores':2,'warm_resets':2,
  'duplicate_responses':2,'canceled_prefetches':0,'drain_trigger_returns':0,'drain_trigger_acknowledgements':0}
 assert all(total.get(k)==v for k,v in expected.items())
 return {'width':width,'seed':seed,'scenario':scenario,'held_level':irq,'recovery_oracle':total}

if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('root',type=Path);p.add_argument('--width',action='append',type=int,choices=(4,6))
 a=p.parse_args();out=[]
 for w in a.width or (4,6):
  for seed in (1,42):
   x=a.root/f'w{w}'/f'seed-{seed}'
   assert x.with_suffix('.exit').read_text().strip()=='0'
   out.append(verify(x.with_suffix('.log').read_text(),w,seed))
 print(json.dumps(out,indent=2))
