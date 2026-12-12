from pathlib import Path
import argparse,json,re
def rows(x,n):
 return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',r)} for r in re.findall(r'^'+n+r' (.+)$',x,re.M)]
def verify(x,w,s):
 assert '%Error' not in x and '%Fatal' not in x and 'Aborting' not in x
 assert rows(x,'CPU15_TRIGGER_BEGIN')==[{'seed':s,'width':w}]
 v=rows(x,'CPU15_OLDER_STORE_FENCE_CASE');a=rows(x,'CPU15_TRIGGER_CASE');t=rows(x,'CPU15_TRIGGER_PASS')
 assert len(v)==len(a)==2 and len(t)==1
 assert all(t[0][k]==n for k,n in {'cases':2,'architectural_records':122,'trace_comparisons':61,'coherent_stores':22,'predictions':1,'prediction_replays':1}.items())
 for i,(c,r) in enumerate(zip(v,a)):
  assert c['case']==r['case']==i and c['records']==r['records']==61 and r['stores']==11
  assert c['stores_held']==1 and c['stall_cycles']==c['head_samples']==32 and c['younger_visible']==0
  assert 0<c['store_return']<=c['store_retire']<c['fence_retire']
  assert c['prediction']>c['fence_retire'] if i else c['prediction']==0
 return {'width':w,'seed':s,'cases':v,'totals':t[0]}
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('directory',type=Path);p.add_argument('--width',action='append',type=int,choices=(4,6))
 a=p.parse_args();rs=[]
 for w in a.width or (4,6):
  for seed in (1,42):
   f=a.directory/f'w{w}'/f'seed-{seed}'
   assert f.with_suffix('.exit').read_text().strip()=='0'
   rs.append(verify(f.with_suffix('.log').read_text(),w,seed))
 print(json.dumps(rs,indent=2))
