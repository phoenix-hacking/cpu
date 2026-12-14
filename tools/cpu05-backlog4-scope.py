#!/usr/bin/env python3
"""Check actual production-core SFENCE decode-to-MMU wiring for every scope."""
import argparse, hashlib, importlib.util, json, re, subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog4';SELF='tools/cpu05-backlog4-scope.py'
def module(n,f):
 s=importlib.util.spec_from_file_location(n,ROOT/f);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
base=module('cpu05_b4_scope_base','tools/cpu05-backlog4.py');small=base.small
SOURCES=base.SOURCES['core']+['cores/cpu05/verification/backlog4/cpu05_backlog4_scope_tb.sv']
TOP='cpu05_backlog4_scope_tb';SIGNATURE='CPU05_B4_SCOPE_HANDSHAKE legal encoded scope did not invalidate MMU'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return Path(p).relative_to(ROOT).as_posix()
def snapshot():return {n:sha(ROOT/n) for n in sorted(set(SOURCES+[SELF,'tools/cpu05-backlog4.py','tools/cpu04-07-backlog.py']))}
def parse(text):
 if re.search(r'%Fatal:|%Error:',text):raise ValueError('scope positive contains an error')
 cells=re.findall(r'^B4_SCOPE_FLUSH scope=([0-3]) mode=([13])$',text,re.M)
 if len(cells)!=8 or set(cells)!={(str(s),str(m)) for s in range(4) for m in (1,3)}:raise ValueError('missing/duplicate production handshake')
 if text.count('CPU05_B4_SCOPE_PASS checks=8')!=1 or not re.search(r'^CPU05_B4_CORE_PASS cases=8 retirements=\d+ bus_checks=\d+$',text,re.M):raise ValueError('missing actual core completion')
 if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('missing clean finish')
 return ['scope/'+s+'/'+m for s,m in cells]
def run(verilator,jobs):
 before=snapshot();binary,b=small.build(5,'backlog4-scope',SOURCES,TOP,verilator,jobs,OUT);b['source_hashes']={n:sha(ROOT/n) for n in SOURCES}
 rows=[]
 for name,args in [('scope',['+GROUP=4']),('negative-scope',['+GROUP=4','+CORRUPT_SCOPE'])]:
  log=OUT/(name+'.log');cmd=[str(binary),*args];code=small.execute(cmd,log)
  if name=='scope':
   if code:raise ValueError('positive scope executable failed')
   parse(log.read_text())
  else:small.exact_rejection(log.read_text(),code,SIGNATURE)
  rows.append({'name':name,'command':cmd,'exit_code':code,'log':rel(log),'log_sha256':sha(log),'binary_sha256':b['binary_sha256']})
 if snapshot()!=before:raise ValueError('scope sources changed during execution')
 r={'schema_version':1,'cpu':5,'status':'pass','source_hashes':before,'build':b,'runs':rows,'cells':parse((OUT/'scope.log').read_text())}
 (OUT/'scope-results.json').write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check(r)
def check(r=None):
 if r is None:r=json.loads((OUT/'scope-results.json').read_text())
 if r['schema_version']!=1 or r['cpu']!=5 or r['status']!='pass' or r['source_hashes']!=snapshot():raise ValueError('stale scope source binding')
 b=r['build'];g=b['generation'];origin=Path(g[g.index('--Mdir')+1]);binary=str(origin/'sim')
 if not origin.is_absolute() or not str(origin).endswith('/build/cpu05/backlog/backlog4-scope'):raise ValueError('wrong scope build origin')
 expected=[g[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module',TOP,*SOURCES,'--Mdir',str(origin),'-o','sim']
 if g!=expected or b['source_hashes']!={n:sha(ROOT/n) for n in SOURCES} or not re.fullmatch('[a-f0-9]{64}',b['binary_sha256']):raise ValueError('wrong scope generation/source/binary')
 c=b['compilation']
 if c!=['make','-C',str(origin),'-f','V'+TOP+'.mk','-j',c[6],'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(c[6])<1:raise ValueError('wrong scope compilation')
 for key in ('build_log','link_log'):
  if sha(ROOT/b[key])!=b[key+'_sha256']:raise ValueError('changed scope build logs')
 if len(r['runs'])!=2:raise ValueError('incomplete scope run inventory')
 for v,(name,args) in zip(r['runs'],[('scope',['+GROUP=4']),('negative-scope',['+GROUP=4','+CORRUPT_SCOPE'])]):
  log=OUT/(name+'.log')
  if (v['name'],v['command'],v['log'],v['log_sha256'],v['binary_sha256'])!=(name,[binary,*args],rel(log),sha(log),b['binary_sha256']):raise ValueError('scope run provenance mismatch')
  if name=='scope':
   if v['exit_code']!=0 or r['cells']!=parse(log.read_text()):raise ValueError('scope observations mismatch')
  else:small.exact_rejection(log.read_text(),v['exit_code'],SIGNATURE)
 print('PASS CPU05 production SFENCE scope wiring:8 handshakes;1 exact rejection',flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 try:run(a.verilator,a.jobs) if a.action=='run' else check()
 except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as e:raise SystemExit('FAIL CPU05 scope wiring: '+str(e))
