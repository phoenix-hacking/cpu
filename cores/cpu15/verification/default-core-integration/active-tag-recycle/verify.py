"""Validate finite full-core runahead tag exhaustion versus architectural trace."""
from pathlib import Path
import argparse,gzip,json,re
def rows(raw,marker):
 return [{k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',r)} for r in re.findall(r'^'+marker+r' (.+)$',raw,re.M)]
def verify(raw,width,seed):
 assert not re.search(r'%Fatal|%Error|Aborting|Watchdog',raw)
 assert rows(raw,'CPU15_TRIGGER_BEGIN')==[{'seed':seed,'width':width}]
 cells=rows(raw,'CPU15_ACTIVE_RECYCLE_CASE');exhaust=rows(raw,'CPU15_ACTIVE_RECYCLE_EXHAUSTED')
 barriers=rows(raw,'CPU15_ACTIVE_RECYCLE_CERTIFIED');arch=rows(raw,'CPU15_TRIGGER_CASE');tot=rows(raw,'CPU15_TRIGGER_PASS')
 assert [r['case'] for r in cells]==[0,1,2,3] and [r['case'] for r in arch]==[0,1,2,3]
 assert len(tot)==1 and all(tot[0][k]==v for k,v in {
    'cases':4,'architectural_records':244,'trace_comparisons':183,'coherent_stores':44,
    'entries':2,'restores':2,'predictions':2,'prediction_replays':2}.items())
 assert [r['case'] for r in exhaust]==[2,3] and [r['case'] for r in barriers]==[1,2,3]
 for i,(c,t) in enumerate(zip(cells,arch)):
  assert c['records']==t['records']==61 and c['cycles']==t['cycles'] and t['stores']==11
  assert c['recycles']==int(i!=0) and c['live_exhaustion']==c['entries']==c['restores']==int(i>=2)
  assert c['predicted']==i%2
  if i:assert barriers[i-1]['epoch']==1 and barriers[i-1]['active_seen']==int(i>=2)
  if i>=2:
   h,z=exhaust[i-2],barriers[i-1]
   assert h['epoch']==0 and h['provider_outstanding']>0 and 0<h['cycle']<z['cycle']<c['cycles']
   assert t['pseudo']>0 and t['prefetches']>0
 return {'width':width,'seed':seed,'cases':cells,'exhaustion':exhaust,'certificates':barriers,'totals':tot[0]}
def coverage(file,reported):
 raw=file.read_bytes() if file.exists() else gzip.decompress(file.with_suffix('.dat.gz').read_bytes())
 assert b'/'+b'workspace/' not in raw and b'/'+b'home/agent/' not in raw
 bins={}
 for row in raw.decode().splitlines():
  if not row.startswith("C '"):continue
  fields,n=row[3:].rsplit("' ",1)
  attrs=dict(x.split('\x02',1) for x in fields.split('\x01') if x)
  if attrs.get('t')!='covergroup' or not attrs.get('f','').endswith('cpu15_trigger_cov_pkg.sv'):continue
  name=(attrs['page'],attrs['B']);assert name not in bins
  bins[name]=(attrs.get('Bt')=='illegal',int(n))
 assert len(bins)==66 and sum(x for x,count in bins.values())==4
 assert not any(count for x,count in bins.values() if x)
 hit=sum(count>0 for x,count in bins.values() if not x)
 assert hit==reported and hit>=35
 return {'ordinary_declared':62,'ordinary_hit':hit,'illegal_hit':0}

if __name__=='__main__':
 p=argparse.ArgumentParser()
 p.add_argument('directory',type=Path);p.add_argument('--width',action='append',type=int,choices=(4,6))
 a=p.parse_args();out=[]
 for w in a.width or (4,6):
  for seed in (1,42):
   f=a.directory/f'w{w}'/f'seed-{seed}'
   assert f.with_suffix('.exit').read_text().strip()=='0'
   entry=verify(f.with_suffix('.log').read_text(),w,seed)
   entry['native_coverage']=coverage(f.with_suffix('.dat'),entry['totals']['coverage_hit'])
   out.append(entry)
 print(json.dumps(out,indent=2))
