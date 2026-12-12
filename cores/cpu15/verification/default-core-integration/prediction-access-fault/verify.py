"""Check real coherent data errors and precise fresh-owner fault retirement."""
from pathlib import Path
import argparse,json,re
def rows(x,n):
 return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',r)} for r in re.findall(r'^'+n+r' (.+)$',x,re.M)]
def verify(x,w,s):
 assert '%Error' not in x and '%Fatal' not in x and 'Aborting' not in x
 assert rows(x,'CPU15_TRIGGER_BEGIN')==[{'seed':s,'width':w}]
 q=rows(x,'CPU15_PRED_FAULT_CASE');a=rows(x,'CPU15_TRIGGER_CASE');t=rows(x,'CPU15_TRIGGER_PASS')
 assert [z['case'] for z in q]==[0,1] and [z['case'] for z in a]==[0,1] and len(t)==1
 assert all(t[0][k]==n for k,n in {'cases':2,'architectural_records':62,'trace_comparisons':31,'coherent_stores':8,'predictions':1,'prediction_replays':1,'entries':0}.items())
 assert q[0]['discarded']==q[0]['replay_cycle']==0 and q[0]['provider_errors']==1
 assert q[1]['provider_errors']==2 and 0<q[1]['discarded']<q[1]['fault_token'] and 0<q[1]['replay_cycle']<q[1]['trap_cycle']
 for x,y in zip(q,a):
  assert x['traps']==1 and x['records']==y['records']==31 and x['stores']==y['stores']==4
  assert x['trap_cycle']<=y['cycles'] and x['fault_token']>0
 return {'width':w,'seed':s,'cases':q,'totals':t[0]}
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('directory',type=Path);p.add_argument('--width',action='append',type=int,choices=(4,6))
 a=p.parse_args();rs=[]
 for w in a.width or (4,6):
  for s in (1,42):
   f=a.directory/f'w{w}'/f'seed-{s}'
   assert f.with_suffix('.exit').read_text().strip()=='0'
   rs.append(verify(f.with_suffix('.log').read_text(),w,s))
 print(json.dumps(rs,indent=2))
