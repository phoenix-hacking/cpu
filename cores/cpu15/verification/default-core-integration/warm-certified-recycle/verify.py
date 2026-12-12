"""Check finite held-timer warm reset, same-provider old duplicate, and qualified reuse."""
from pathlib import Path
import argparse,re,json
def rows(x,n):
 return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',r)} for r in re.findall(r'^'+n+r' (.+)$',x,re.M)]
def verify(x,w,s):
 assert '%Error' not in x and '%Fatal' not in x and 'Aborting' not in x
 assert rows(x,'CPU15_POLICY_RECOVERY_BEGIN')==[{'seed':s,'width':w,'profiles':1}]
 wr=rows(x,'CPU15_WARM_CERTIFIED_RECYCLE')
 irq=rows(x,'CPU15_RESET_TIMER_LEVEL_CHECKED')
 arc=rows(x,'CPU15_POLICY_RECOVERY_CASE')
 total=rows(x,'CPU15_POLICY_RECOVERY_PASS')
 assert len(wr)==len(irq)==len(arc)==len(total)==1
 a,b,c,t=wr[0],irq[0],arc[0],total[0]
 assert a['width']==b['width']==w and a['seed']==b['seed']==s
 assert 0<a['warm_local']<a['stale_cycle']<a['certificate']<a['fresh_tag_zero']<c['cycles']
 assert a['records']==c['architectural_records']==67 and a['recycles']==1
 assert a['warm_local']<b['rearm']<=b['irq'] and b['mret_count']==1 and c['duplicate_responses']==1
 assert c['target_state']==3 and c['prefetch_admissions']==c['canceled_prefetches']==1
 assert c['provider_accepted']==c['provider_returned'] and t['warm_resets']==1 and t['architectural_records']==67
 assert t['drain_trigger_returns']==t['drain_trigger_acknowledgements']==1
 return {'width':w,'seed':s,'timeline':a,'timer':b,'architectural_scope':c,'totals':t}
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('directory',type=Path);p.add_argument('--width',action='append',type=int,choices=(4,6))
 a=p.parse_args();rs=[]
 for w in a.width or (4,6):
  for s in (1,42):
   f=a.directory/f'w{w}'/f'seed-{s}'
   assert f.with_suffix('.exit').read_text().strip()=='0'
   rs.append(verify(f.with_suffix('.log').read_text(),w,s))
 print(json.dumps(rs,indent=2))
