from pathlib import Path
import json,re,sys
p=Path(sys.argv[1]); mode=sys.argv[2]
seeds=(1,42) if mode=='healthy' else (1,)
out=[]
for seed in seeds:
 f=p/f'seed-{seed}';raw=f.with_suffix('.log').read_text();rc=int(f.with_suffix('.exit').read_text())
 assert raw.splitlines().count(f'CPU15_TRIGGER_BEGIN seed={seed} width=4')==1
 if mode=='healthy':
  assert rc==0 and not re.search(r'%Fatal|%Error|Aborting',raw)
  hits=re.findall(r'^CPU15_EXACT_TRAIN_DISCARDED case=1 token=(\d+) cycle=(\d+)$',raw,re.M)
  post=re.findall(r'^CPU15_EXACT_TRAIN_FRESH_OBS case=1 old=(\d+) fresh=(\d+) value=9 cycle=(\d+)$',raw,re.M)
  assert len(hits)==len(post)==1
  old,first=map(int,hits[0]);same,new,last=map(int,post[0])
  assert same==old and new>old and last>first>0
  totals=re.findall(r'^CPU15_TRIGGER_PASS (.+)$',raw,re.M);assert len(totals)==1
  t={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',totals[0])}
  assert t['cases']==2 and t['architectural_records']==122 and t['coherent_stores']==22 and t['prediction_replays']==1
  out.append({'seed':seed,'discarded':old,'fresh':new,'replay_cycle':first,'retirement_cycle':last,'retirements':122})
 else:
  assert rc in (1,134) and 'CPU15_TRIGGER_PASS' not in raw
  hits=re.findall(r'^\[(\d+)\] %Fatal: (?:[^ ]*/)?cpu15_squash_training_four_tb\.sv:(\d+): Assertion failed in [^:]+: CPU15_EXACT_TRAIN_KILLED case=1 cycle=(\d+) discarded load trained before fresh retirement$',raw,re.M)
  assert len(hits)==1
  assert re.findall(r'^CPU15_TRIGGER_CASE case=(\d+) ',raw,re.M)==['0']
  assert len([l for l in raw.splitlines() if '%Fatal:' in l or '%Error:' in l])==2
  out.append({'seed':seed,'exit':rc,'case':1,'checker':'CPU15_EXACT_TRAIN_KILLED','tick':int(hits[0][0])})
print(json.dumps(out,indent=2))
