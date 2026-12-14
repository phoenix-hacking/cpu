#!/usr/bin/env python3
"""Bridge CPU8 archived formal models to actual solver input files honestly."""
from __future__ import annotations
import argparse,copy,datetime,gzip,hashlib,importlib.util,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog7/proof-inputs'
s=importlib.util.spec_from_file_location('cpu08_input_proof',ROOT/'tools/cpu08-backlog7-proof.py');proof=importlib.util.module_from_spec(s);s.loader.exec_module(proof)
s=importlib.util.spec_from_file_location('cpu08_input_qualification',ROOT/'tools/cpu08-backlog7-formal-completion.py');qualified=importlib.util.module_from_spec(s);s.loader.exec_module(qualified)
NAMES=proof.MODELS+[f'cover-bit-{i:02d}' for i in range(13)]
SCOPE='Original raw solver inputs were written from the same normalized strings as the compressed archives by retained preparation code. Their first explicit hash observation was during query execution, not before every original query; completed original query names at that observation are recorded. A preserved final observation at the original execution location after all accepted original queries establishes unchanged original raw/archive correspondence and filesystem metadata over that observed interval. The resumed worktree restores byte-identical models from the frozen archives; its distinct filesystem metadata is recorded separately and is not represented as original execution metadata. Every new qualified query separately records actual raw/archive input identity immediately before and after its execution. Every accepted reused or new query is mapped to the actual BUILD pathname and exact decompressed digest; unaccepted monolithic attempts are excluded. Portable review does not require BUILD files.'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def digest(b):return hashlib.sha256(b).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def expected_models():
 out={}
 for n in NAMES:
  p=proof.OUT/(n+'.smt2.gz');payload=gzip.decompress(p.read_bytes())
  out[n]={'input_path':rel(proof.BUILD/(n+'.smt2')),'archive_path':rel(p),'raw_sha256':digest(payload),'archive_sha256':sha(p),'bytes':len(payload)}
 return out

def observe(phase):
 expected=expected_models();actual={};completed=[];prepared=read(proof.OUT/'prepared.json')
 for n,e in expected.items():
  p=ROOT/e['input_path'];payload=p.read_bytes();stat=p.stat()
  if digest(payload)!=e['raw_sha256'] or len(payload)!=e['bytes']:raise ValueError('Actual solver input differs from archived derivation: '+n)
  actual[n]=e|{'mtime_ns':stat.st_mtime_ns,'ctime_ns':stat.st_ctime_ns}
 for q in (proof.SPECS if phase=='during-query-execution' else qualified.ORIGINAL):
  path=proof.OUT/(q[0]+'-run.json')
  if path.exists():
   r=read(path)
   if r.get('input_fingerprint')==proof.base.fp(prepared['source_hashes']):
    try:proof.inspect_run(r,q)
    except (ValueError,KeyError,TypeError):continue
    completed.append(q[0])
 return {'phase':phase,'observed_utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'models':actual,'completed_queries':completed}
def start():
 p=OUT/'during-execution.json'
 if p.exists():raise ValueError('Preserve the original first observation')
 write(p,observe('during-query-execution'));print('RECORDED CPU8 raw/archive comparison during execution')
def finish_original_observation():
 p=OUT/'original-final-observation.json'
 if p.exists():raise ValueError('Preserve the recorded original final observation')
 d=observe('after-original-query-completion')|{'observation_root':str(ROOT)}
 if d['completed_queries']!=[q[0] for q in qualified.ORIGINAL]:raise ValueError('Original accepted query inventory is incomplete')
 write(p,d);print('RECORDED final original-model observation at its execution location')
def mapping():
 models=expected_models();rows=[]
 for q in qualified.ORIGINAL:
  p=proof.OUT/(q[0]+'-run.json');r=read(p);proof.inspect_run(r,q);e=models[q[1]]
  if r['command'][-1]!=e['input_path']:raise ValueError('Canonical solver used a different file path')
  rows.append({'query':q[0],'model':q[1],'command':r['command'],'receipt':rel(p),'receipt_sha256':sha(p),'log':rel(proof.OUT/(q[0]+'.log')),'log_sha256':r['log_sha256'],'input_path':e['input_path'],'raw_model_sha256':e['raw_sha256'],'model_archive_sha256':e['archive_sha256']})
 for q in qualified.SPECS:
  p=qualified.OUT/(q[0]+'-run.json');r=read(p);qualified.inspect_run(r,q);e=qualified.expected_input(q)
  if r['command'][-1]!=e['input_path']:raise ValueError('New qualified solver used a different file path')
  rows.append({'query':q[0],'model':qualified.model_paths(q)[1].stem,'command':r['command'],'receipt':rel(p),'receipt_sha256':sha(p),'log':rel(qualified.OUT/(q[0]+'.log')),'log_sha256':r['log_sha256'],'input_path':e['input_path'],'raw_model_sha256':e['raw_sha256'],'model_archive_sha256':e['archive_sha256'],'before':r['before'],'after':r['after']})
 return rows

def sources():
 ps={SELF,OUT/'README.md',proof.SELF,qualified.SELF,qualified.OUT/'results.json',proof.OUT/'prepared.json',OUT/'during-execution.json',OUT/'original-final-observation.json',OUT/'restored-observation.json'}|{proof.OUT/(n+'.smt2.gz') for n in NAMES}|{proof.OUT/(q[0]+'-run.json') for q in qualified.ORIGINAL}|{qualified.OUT/(q[0]+'-run.json') for q in qualified.SPECS}|{qualified.model_paths(q)[0] for q in qualified.SPECS}
 return {rel(p):sha(p) for p in sorted(ps)}
def cells():return {'raw-model/'+n:1 for n in NAMES}|{'partition-model/'+n:1 for n in qualified.PARTITIONS}|{'query-input/'+q[0]:1 for q in qualified.ORIGINAL+qualified.SPECS}|{'observation/timing-disclosed':1,'observation/final-unchanged-bytes':1,'observation/restored-byte-identity':1,'observation/original-and-resumed-locations':1}|{'before-and-after/'+q[0]:1 for q in qualified.SPECS}
def check(data=None,quiet=False):
 d=read(OUT/'results.json') if data is None else data;qualified.check(quiet=True)
 if d['cpu']!=8 or d['status']!='pass' or d['requirements_closed']!=[] or d['scope']!=SCOPE or d['source_hashes']!=sources():raise ValueError('Stale/wrong model-input audit')
 expected=expected_models();first=read(OUT/'during-execution.json');last=d['final_observation'];restored=d['restored_observation'];all_queries=[q[0] for q in proof.SPECS];accepted_original=[q[0] for q in qualified.ORIGINAL]
 if d['first_observation']!=first or first['phase']!='during-query-execution' or last['phase']!='after-original-query-completion' or restored['phase']!='after-qualified-query-completion':raise ValueError('Misstated observation timing')
 if last!=read(OUT/'original-final-observation.json') or restored!=read(OUT/'restored-observation.json') or not Path(last['observation_root']).is_absolute() or not Path(restored['observation_root']).is_absolute():raise ValueError('Missing original or resumed observation provenance')
 if not datetime.datetime.fromisoformat(first['observed_utc'])<=datetime.datetime.fromisoformat(last['observed_utc'])<=datetime.datetime.fromisoformat(restored['observed_utc']):raise ValueError('Reversed observation time')
 if first['completed_queries']!=[n for n in all_queries if n in first['completed_queries']] or last['completed_queries']!=accepted_original or restored['completed_queries']!=accepted_original:raise ValueError('Wrong observed completion inventory')
 for observation in [first,last,restored]:
  if set(observation['models'])!=set(expected):raise ValueError('Missing consumed model')
  for n,e in expected.items():
   row=observation['models'][n]
   if {k:row[k] for k in e}!=e or not isinstance(row['mtime_ns'],int) or not isinstance(row['ctime_ns'],int):raise ValueError('Raw/archive input identity mismatch')
 for n in NAMES:
  if first['models'][n]!=last['models'][n]:raise ValueError('Actual BUILD model metadata or bytes changed during observed interval')
 if d['queries']!=mapping() or d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']!=[]:raise ValueError('Missing/changed query consumption mapping')
 if not quiet:print('PASS CPU8 solver inputs:20 original raw/archive identities, '+str(len(qualified.PARTITIONS))+' exact derived models, '+str(len(qualified.ORIGINAL)+len(qualified.SPECS))+' accepted query mappings; original during/after, restored byte identity, and new before/after timing explicit')
 return d

def record():
 qualified.check(quiet=True);first=read(OUT/'during-execution.json');last=read(OUT/'original-final-observation.json');restored=observe('after-qualified-query-completion')|{'observation_root':str(ROOT)}
 write(OUT/'restored-observation.json',restored)
 d={'schema_version':1,'cpu':8,'status':'pass','requirements_closed':[],'source_hashes':sources(),'first_observation':first,'final_observation':last,'restored_observation':restored,'queries':mapping(),'cells':cells(),'defined':len(cells()),'unhit':[],'scope':SCOPE}
 check(d,quiet=True);write(OUT/'results.json',d);check()
 p=qualified.OUT/'proposed-rows.json';rows=read(p)
 entry={'kind':'formal','path':rel(OUT/'results.json'),'detail':SCOPE}
 if not any(e['path']==entry['path'] for e in rows[0]['evidence']):rows[0]['evidence'].append(entry)
 write(p,rows);print('BOUND CPU08-G008 proposal to actual-input audit')
def self_test():
 d=check(quiet=True);bad=[]
 for k,v in [('status','open'),('requirements_closed',['CPU08-G008']),('scope','pre-execution hashes for every query'),('source_hashes',{}),('queries',[]),('cells',{}),('defined',0),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[k]=v;bad.append(b)
 for which in ['first_observation','final_observation','restored_observation']:
  b=copy.deepcopy(d);b[which]['phase']='before-every-query';bad.append(b)
  b=copy.deepcopy(d);b[which]['models']['step']['raw_sha256']='0'*64;bad.append(b)
  b=copy.deepcopy(d);b[which]['models']['step']['ctime_ns']+=1;bad.append(b)
 for key,value in [('input_path','different.smt2'),('raw_model_sha256','0'*64),('receipt_sha256','0'*64),('command',[])]:
  b=copy.deepcopy(d);b['queries'][0][key]=value;bad.append(b)
 for b in bad:
  try:check(b,quiet=True)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Damaged input-consumption audit accepted')
 print('PASS CPU8 input-consumption damaged-record controls='+str(len(bad)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['observe','observe-original-final','record','check','self-test']);a=p.parse_args();{'observe':start,'observe-original-final':finish_original_observation,'record':record,'check':check,'self-test':self_test}[a.action]()
