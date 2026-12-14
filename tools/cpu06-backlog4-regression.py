#!/usr/bin/env python3
"""Retain and portably revalidate every original CPU06 manifest campaign."""
from __future__ import annotations
import argparse, copy, gzip, hashlib, json, re, subprocess, sys
from collections import Counter
from pathlib import Path
import advanced, evidence
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu06/verification/backlog4/regression'
SELF='tools/cpu06-backlog4-regression.py'
def rel(p):return Path(p).relative_to(ROOT).as_posix()
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def fp(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def write(p,v):p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(v,indent=2,sort_keys=True)+'\n')
def archive(p,name):
 target=OUT/name;data=Path(p).read_bytes();target.write_bytes(gzip.compress(data,mtime=0))
 return {'path':rel(target),'sha256':sha(target),'raw_sha256':hashlib.sha256(data).hexdigest()}
def raw(v):
 p=ROOT/v['path']
 if sha(p)!=v['sha256']:raise ValueError('compressed archive changed')
 data=gzip.decompress(p.read_bytes())
 if hashlib.sha256(data).hexdigest()!=v['raw_sha256']:raise ValueError('uncompressed archive changed')
 return data.decode()
def coverage_bins(text,sources):
 output={kind:{} for kind in ('ordinary','ignore','illegal')}
 for line in text.splitlines():
  if not line.startswith("C '"):continue
  key,number=line[3:].rsplit("' ",1);count=int(number)
  details=dict(part.split('\x02',1) for part in key.split('\x01') if '\x02' in part)
  if details.get('t')!='covergroup':continue
  source=Path(details.get('f',''))
  filename=rel(source) if source.is_absolute() and source.is_relative_to(ROOT) else source.as_posix()
  if filename not in sources:continue
  kind=details.get('Bt','ordinary');name=filename+'::'+details.get('h','')
  if kind not in output or count<0 or not details.get('h') or name in output[kind]:raise ValueError('malformed or duplicate functional bin')
  if kind=='illegal' and count:raise ValueError('illegal functional bin hit')
  output[kind][name]=count
 if not output['ordinary']:raise ValueError('missing environment covergroups')
 return output
def canonical_build_command(data,tier,b,jobs=1):
 c=data['tiers'][tier];tool=b['inputs']['tool']['path'];tool_path=Path(tool)
 if not tool_path.is_absolute():tool_path=ROOT/tool_path
 command=[str(tool_path),'--binary','--timing','--assert','-j',str(jobs)]
 if tier=='uvm':
  uvm=b['inputs']['uvm_home'];home=Path(uvm);home=home if home.is_absolute() else ROOT/home
  command+=['--coverage','--trace','--output-groups','64','--output-groups-size','33554432',
   '-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD',
   '+define+UVM_NO_DPI',f'+incdir+{home}/src',f'{home}/src/uvm_pkg.sv']
 else:command+=['-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY']
 command+=[f'-G{k}={v}' for k,v in c.get('parameters',{}).items()]
 command+=[*c['sources'],'--top-module',c['top'],'--Mdir',f'build/cpu06/{tier}','-o',c['binary']]
 return command

def capture():
 data=advanced.read_manifest(6);advanced.report(data);OUT.mkdir(parents=True,exist_ok=True)
 r={'schema_version':1,'cpu':6,'status':'pass','kind':'complete-original-manifest-regression',
    'runner_hashes':{n:sha(ROOT/n) for n in (SELF,'tools/advanced.py','tools/evidence.py')},
    'manifest_sha256':sha(ROOT/'cores/cpu06/verification/sources.json'),
    'canonical_command':['python3','tools/advanced.py','regress','--cpu','6','--jobs','1'],
    'base_revision':subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),'builds':{},'runs':[]}
 for tier,c in data['tiers'].items():
  binary=advanced.binary_path(6,tier,c);b=evidence.check_build(binary)
  r['builds'][tier]={'manifest':b,'manifest_archive':archive(Path(str(binary)+'.build.json'),tier+'-build.json.gz'),
   'input_archive':archive(Path(str(binary)+'.inputs.json'),tier+'-inputs.json.gz'),
   'build_log':archive(ROOT/f'build/cpu06/{tier}-build.log',tier+'-build.log.gz'),
   'generation_and_link_command':canonical_build_command(data,tier,b),
   'command_provenance':'Reconstructed exactly from the executed source-bound advanced.py build path and canonical --jobs 1 invocation; raw compiler/link output retained.'}
 for run in data['runs']:
  name=run['name'];log=ROOT/f'build/cpu06/results/{name}.log';binary=advanced.binary_path(6,run['tier'],data['tiers'][run['tier']])
  command,coverage=advanced.run_command(data,run,binary);proof=evidence.validate_run(log,coverage,binary)
  values=advanced.validate_log(data,run,log.read_text())
  v={'contract':run,'provenance':proof,'observations':values,'log':archive(log,name+'.log.gz'),
     'provenance_archive':archive(Path(str(log)+'.run.json'),name+'-run.json.gz')}
  if coverage:v['coverage']=archive(coverage,name+'.dat.gz')
  if proof['command']!=command:raise ValueError('canonical run command changed')
  r['runs'].append(v)
 r['summary']=archive(ROOT/'build/cpu06/results/summary.json','summary.json.gz')
 write(OUT/'results.json',r);check(r)

def check(r=None):
 if r is None:r=json.loads((OUT/'results.json').read_text())
 data=advanced.read_manifest(6)
 if r['schema_version']!=1 or r['cpu']!=6 or r['status']!='pass' or r['kind']!='complete-original-manifest-regression':raise ValueError('wrong campaign identity')
 if r['runner_hashes']!={n:sha(ROOT/n) for n in (SELF,'tools/advanced.py','tools/evidence.py')}:raise ValueError('stale campaign validator')
 if r['manifest_sha256']!=sha(ROOT/'cores/cpu06/verification/sources.json') or [v['contract'] for v in r['runs']]!=data['runs']:raise ValueError('missing/duplicated/altered original run')
 if r['canonical_command']!=['python3','tools/advanced.py','regress','--cpu','6','--jobs','1']:raise ValueError('wrong campaign command')
 if set(r['builds'])!=set(data['tiers']):raise ValueError('missing complete inherited/unit/platform tier')
 for tier,item in r['builds'].items():
  b=item['manifest'];captured=json.loads(raw(item['manifest_archive']));start=json.loads(raw(item['input_archive']))
  if b!=captured or start['inputs']!=b['inputs'] or start['input_fingerprint']!=b['input_fingerprint']:raise ValueError('build/input receipt mismatch')
  expected_sources={rel(p):sha(p) for p in evidence._sources(6,tier)}
  if b['inputs']['source_hashes']!=expected_sources or b['inputs']['cpu']!=6 or b['inputs']['tier']!=tier:raise ValueError('stale authoritative sources')
  if b['input_fingerprint']!=fp(b['inputs']):raise ValueError('invalid compiler input fingerprint')
  identity={k:b[k] for k in ('binary','binary_sha256','input_fingerprint')}
  if b['build_fingerprint']!=fp(identity) or not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']):raise ValueError('missing binary binding')
  if b['binary']!=f'build/cpu06/{tier}/'+data['tiers'][tier]['binary']:raise ValueError('wrong built target')
  # External tool and pinned UVM dependencies are retained as content hashes;
  # portable verification does not require reinstalling those build tools.
  if not re.fullmatch('[0-9a-f]{64}',b['inputs']['tool']['sha256']) or 'Verilator' not in b['inputs']['tool']['version']:raise ValueError('missing compiler identity')
  deps=b['inputs']['dependency_hashes']
  if tier=='uvm' and(len(deps)<100 or any(not re.fullmatch('[0-9a-f]{64}',v) for v in deps.values())):raise ValueError('missing pinned UVM dependency snapshot')
  log=raw(item['build_log'])
  if not log or '%Error:' in log or 'make: ***' in log or not re.search(r'-o '+re.escape(data['tiers'][tier]['binary'])+r'\b',log):raise ValueError('build did not produce declared linked executable')
  # Compare the complete command after relocating only the captured root.
  command=item['generation_and_link_command'];origin=Path(command[0]).parents[4]
  expected=canonical_build_command(data,tier,b)
  relocated=[x.replace(str(ROOT),str(origin)) for x in expected]
  if command!=relocated:raise ValueError('wrong complete canonical compiler/link command')
 totals={kind:Counter() for kind in ('ordinary','ignore','illegal')};bin_names=None
 for v in r['runs']:
  run=v['contract'];proof=v['provenance'];b=r['builds'][run['tier']]['manifest'];text=raw(v['log'])
  if json.loads(raw(v['provenance_archive']))!=proof or proof['log_sha256']!=v['log']['raw_sha256']:raise ValueError('raw log/provenance mismatch')
  binary=ROOT/b['binary'];command,coverage=advanced.run_command(data,run,binary)
  if proof['command']!=command or proof['result']!=('expected_failure' if run.get('fatal_id') or run.get('standalone_fatal') else 'pass'):raise ValueError('wrong run command/result')
  for key in ('binary_sha256','input_fingerprint','build_fingerprint'):
   if proof[key]!=b[key]:raise ValueError('run/build fingerprint mismatch')
  if proof['runner_hashes']!={n:sha(ROOT/n) for n in ('tools/advanced.py','tools/evidence.py')} or proof['runner_fingerprint']!=fp(proof['runner_hashes']):raise ValueError('stale execution checker')
  values=advanced.validate_log(data,run,text,1 if run.get('standalone_fatal') else 0)
  if values!=v['observations']:raise ValueError('invented canonical campaign observations')
  if not run.get('fatal_id') and not run.get('standalone_fatal') and len(re.findall(r'^- [^\n]+: Verilog \$finish$',text,re.M))!=1:raise ValueError('incomplete canonical positive termination')
  if coverage:
   cv=raw(v['coverage'])
   if v['coverage']['raw_sha256']!=proof['coverage_sha256'] or not cv.startswith('# SystemC::Coverage-3'):raise ValueError('coverage database/provenance mismatch')
   bins=coverage_bins(cv,set(data['coverage_sources']));names={kind:set(values) for kind,values in bins.items()}
   if bin_names is not None and names!=bin_names:raise ValueError('functional bin domain differs between runs')
   bin_names=names
   for kind in totals:totals[kind].update(bins[kind])
  elif 'coverage' in v or proof['coverage'] is not None:raise ValueError('negative/uninstrumented run contributed coverage')
 summary=json.loads(raw(r['summary']))
 if summary['status']!='recorded_passing_campaign' or len(summary['runs'])!=len(data['runs']):raise ValueError('incomplete canonical campaign summary')
 # Verify each summary observation and source binding rather than treating its
 # self-reported status as evidence by itself.
 by_name={v['contract']['name']:v for v in r['runs']}
 for item in summary['runs']:
  if item['observations']!=by_name[item['name']]['observations'] or item['log_sha256']!=by_name[item['name']]['log']['raw_sha256']:raise ValueError('summary differs from raw campaign')
 if any(sha(ROOT/n)!=v for n,v in summary['source_hashes'].items()):raise ValueError('stale summary source hash')
 functional={kind:{'defined':len(values),'hit':sum(count>0 for count in values.values()),
   'unhit':sorted(name for name,count in values.items() if count==0),'counts':dict(sorted(values.items()))}
   for kind,values in totals.items()}
 if summary['functional_coverage']!=functional:raise ValueError('summary functional coverage differs from retained raw databases')
 print(f'PASS CPU06 original complete regression archive: {len(r["runs"])} declared runs; four build tiers; retained positive coverage',flush=True);return r

def self_test():
 r=check();count=0
 for field in ('manifest_sha256','runs','builds','runner_hashes'):
  bad=copy.deepcopy(r);bad[field]=None
  try:check(bad)
  except (ValueError,TypeError,KeyError):count+=1
  else:raise ValueError('damaged regression archive accepted')
 bad=copy.deepcopy(r);bad['runs'][0]['provenance']['binary_sha256']='0'*64
 try:check(bad)
 except ValueError:count+=1
 else:raise ValueError('wrong regression binary accepted')
 print(f'PASS CPU06 regression damaged-evidence controls={count}',flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','capture','check','self-test']);p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
 try:
  if a.action=='run':
   subprocess.run([sys.executable,'tools/advanced.py','regress','--cpu','6','--jobs',str(a.jobs)],cwd=ROOT,check=True);capture()
  elif a.action=='capture':capture()
  elif a.action=='check':check()
  else:self_test()
 except (OSError,ValueError,KeyError,TypeError,evidence.EvidenceError,subprocess.SubprocessError) as error:raise SystemExit('FAIL CPU06 regression archive: '+str(error)) from error
