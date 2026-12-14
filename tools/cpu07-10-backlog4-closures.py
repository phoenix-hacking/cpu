#!/usr/bin/env python3
"""Revalidate and bind 23 original CPU7--10 fourth-backlog obligations.

A portable check reconstructs commands, re-parses native and finite RTL output,
checks all original V evidence, and preserves untouched requirements exactly.
It performs no simulation and needs neither a compiler nor the build tree.
"""
from __future__ import annotations
import argparse,copy,gzip,hashlib,importlib.util,json,re,sys,tarfile
from collections import Counter
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
NEW={7:['V004','V005','V006','V011','V012','G002','G004','G005','G006'],8:['V011','G002','G004','G005','G006'],9:['V011','G002','G004','G005','G006'],10:['G002','G004','G005','G006']}
SOLVER_SHA='1bfaf5bbe81fd0b7800500ee08eef426aaabe18f8b9c4c4c32adffcd72f86cd5'
VERILATOR_SHA='d74a5f9cbe9665135fcdcfe2415894e26951d98eb5f01621c38955e6845003d9'
def module(name):
 spec=importlib.util.spec_from_file_location('b4_'+name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
a=module('cpu07-10-backlog4-support');reg=module('cpu07-10-backlog4-regression');audit=module('coverage-audit')
def read(name):return json.loads((ROOT/name).read_text())
def base(cpu):return f'cores/cpu{cpu:02d}/verification/backlog4'
def baseline_path(cpu):return f'verification/backlog4/baseline-files/cores/cpu{cpu:02d}/verification/requirements.json.gz'
def baseline(cpu):return json.loads(gzip.decompress((ROOT/baseline_path(cpu)).read_bytes()))
def identity(cpu,suffix):return f'CPU{cpu:02d}-{suffix}'
def regression_canonical(cpu,record):
 d=reg.advanced.read_manifest(cpu);origin=None
 expected_uvm={}
 if cpu!=7:
  with tarfile.open(ROOT/'third_party/accellera/uvm-2020.3.2.tar.gz','r:gz') as package:
   expected_uvm={m.name[m.name.index('/src/')+1:]:hashlib.sha256(package.extractfile(m).read()).hexdigest() for m in package.getmembers() if m.isfile() and '/src/' in m.name}
 for tier,b in record['builds'].items():
  exe=b['generate_command'][0];tool=Path(exe)
  if not tool.is_absolute() or not exe.endswith('/.tools/python/verilator/bin/verilator'):raise ValueError('noncanonical compiler executable')
  current_origin=str(tool.parents[4])
  if origin is not None and origin!=current_origin:raise ValueError('inconsistent execution origin')
  origin=current_origin;jobs=b['link_command'][b['link_command'].index('-j')+1]
  if jobs not in ('1','2'):raise ValueError('unapproved compiler job configuration')
  cmd,link,binary=reg.command(d,tier,exe,int(jobs),origin+'/.tools/uvm')
  if b['generate_command']!=cmd or b['link_command']!=link or b['source_hashes']!=reg.snapshot(d,tier):raise ValueError('noncanonical complete compiler command/source set')
  if b['tool']['sha256']!=VERILATOR_SHA or not b['tool']['version'].startswith('Verilator 5.054 '):raise ValueError('compiler identity differs from pinned executed tool')
  if tier=='uvm' and b['uvm_source_hashes']!=expected_uvm:raise ValueError('compiled UVM dependency differs from complete pinned Accellera sources')
 for row in record['runs']:
  contract=row['contract'];tier=contract['tier'];cmd=[f'build/cpu{cpu:02d}/backlog4-regression/{tier}/sim',*contract.get('args',[])]
  if tier=='uvm':
   cmd += [f'+UVM_TESTNAME={contract["test"]}','+UVM_NO_RELNOTES',f'+verilator+seed+{contract["seed"]}']
   if not contract.get('fatal_id'):cmd += [f'+verilator+coverage+file+{base(cpu)}/regression/{contract["name"]}.dat']
  if row['command']!=cmd or row['command_sha256']!=a.fingerprint(cmd):raise ValueError('noncanonical original regression command')
  if tier=='uvm':
   path=base(cpu)+'/regression/'+contract['name']+'.environment.json';env=read(path)
   expected_solver={'path':origin+'/.tools/python/bin/z3','sha256':SOLVER_SHA,'version':'Z3 version 4.15.4 - 64 bit'}
   if env['solver']!=expected_solver or env['environment']!={'VERILATOR_SOLVER':expected_solver['path']+' --in'}:raise ValueError('native UVM solver identity/environment differs')
   if env['launcher']!='tools/cpu07-10-backlog4-regression-environment.py' or env['launcher_sha256']!=a.digest(ROOT/env['launcher']) or env['runner_sha256']!=a.digest(ROOT/'tools/cpu07-10-backlog4-regression.py'):raise ValueError('native environment receipt runner changed')
   raw=reg.loadlog(row['log'])
   if env['command']!=cmd or env['source_hashes']!=record['builds']['uvm']['source_hashes'] or env['exit_code']!=row['exit_code'] or env['raw_log_sha256']!=hashlib.sha256(raw.encode()).hexdigest():raise ValueError('native solver receipt does not bind actual source/command/output')
 return origin

def native_bins(cpu,record,origin):
 if cpu==7:
  summary=read('cores/cpu07/verification/backlog/uvm/summary.json');bins=summary['bins']['0']
  if len(bins)!=95 or any(v<=0 for v in bins.values()):raise ValueError('incomplete reused native CPU7 bins')
  return bins
 packages={n for n in reg.advanced.read_manifest(cpu)['tiers']['uvm']['sources'] if n.endswith('_pkg.sv') and '/uvm/' in n};total=Counter();known=None
 for row in record['runs']:
  if row['contract']['tier']!='uvm' or row['contract'].get('fatal_id'):continue
  text=gzip.decompress((ROOT/row['coverage']).read_bytes()).decode();ordinary={}
  for line in text.splitlines():
   if not line.startswith("C '"):continue
   key,value=line[3:].rsplit("' ",1);count=int(value);details=dict(p.split('\x02',1) for p in key.split('\x01') if '\x02' in p)
   source=details.get('f','');source=source[len(origin)+1:] if source.startswith(origin+'/') else source
   if details.get('t')!='covergroup' or source not in packages:continue
   kind=details.get('Bt','ordinary');name=source+'::'+details.get('h','')
   if kind not in ['ordinary','ignore','illegal'] or count<0 or not details.get('h'):raise ValueError('malformed covergroup record')
   if kind=='illegal' and count:raise ValueError('positive native run hit illegal bin')
   if kind=='ordinary':
    if name in ordinary:raise ValueError('duplicate native bin')
    ordinary[name]=count
  if len(ordinary)!=57 or (known is not None and set(ordinary)!=known):raise ValueError('native ordinary bin definitions changed')
  known=set(ordinary);total.update(ordinary)
 if len(total)!=57 or any(v<=0 for v in total.values()):raise ValueError('native ordinary bin hole remains')
 return dict(sorted(total.items()))

def review(cpu):
 r=read(base(cpu)+'/review.json')
 if r['cpu']!=cpu or r['status']!='approved' or r['reviewer']!='/root independent integration review' or not r['source_hashes'] or not r['findings']:raise ValueError('missing independent supported-interface review')
 if r['source_hashes']!=a.snapshot(r['source_hashes']):raise ValueError('reachability review source changed')
 expected=['V004','V005','V006','V011','V012'] if cpu==7 else ['V011']
 if r['requirements']!=[identity(cpu,v) for v in expected]:raise ValueError('reachability review scope changed')
 return r

def old_archives(cpu):
 if cpu==7:
  module('cpu04-07-backlog').check(7);module('cpu04-07-backlog2').check(7)
 else:
  module('cpu08-10-backlog').validate(cpu,read(f'cores/cpu{cpu:02d}/verification/backlog/results.json'))
  check=module('cpu08-10-backlog2-coverage');check.validate_index(cpu,read(f'cores/cpu{cpu:02d}/verification/backlog2/coverage.json'))
 third=module('cpu07-10-backlog3-bind');wanted=third.derive(cpu)
 if read(f'cores/cpu{cpu:02d}/verification/backlog3/coverage.json')!=wanted:raise ValueError('old third-batch finite evidence changed')

def derive(cpu):
 b=base(cpu);before=baseline(cpu);old_archives(cpu);review(cpu)
 reg.check(cpu);r=read(b+'/regression/results.json');origin=regression_canonical(cpu,r);bins=native_bins(cpu,r,origin)
 cells={};bindings={identity(cpu,k):[] for k in NEW[cpu]};reports=[b+'/regression/results.json'];sources={a.rel(SELF),baseline_path(cpu),b+'/README.md',b+'/review.json','tools/coverage-audit.py','tools/cpu07-10-backlog4-regression.py','tools/cpu07-10-backlog4-regression-environment.py','third_party/accellera/uvm-2020.3.2.tar.gz'}
 def put(suffix,key,value):
  name=identity(cpu,suffix)+'/'+key
  if name in cells or not isinstance(value,int) or value<=0:raise ValueError('duplicate or unhit derived cell')
  cells[name]=value;bindings[identity(cpu,suffix)].append(name)
 for row in r['runs']:put('G002','run/'+row['contract']['name'],1)
 if cpu==7:
  old_native=read('cores/cpu07/verification/backlog/uvm/results.json')
  expected={(x['test'],x['seed']) for x in reg.advanced.read_manifest(7)['runs'] if x['tier']=='uvm'}
  if {(x['test'],x['seed']) for x in old_native['plan']}!=expected:raise ValueError('reused native plan does not cover original manifest')
  for row in old_native['plan']:put('G002','reused-native/'+row['name'],1)
 for name,count in bins.items():put('G002','native-bin/'+name,count)
 if cpu==7:
  module('cpu07-backlog4-core').check();module('cpu07-backlog4-graduation').check()
  cr=read(b+'/core/results.json');gr=read(b+'/graduation/results.json');reports += [b+'/core/results.json',b+'/graduation/results.json']
  observed=cr['runs'][0]['observed']
  for req,values in observed['cells'].items():
   for key,count in values.items():put(req.split('-')[1],'core/'+key,count)
  for row in observed['serial_witnesses']+observed['branch_witnesses']:
   put('V006','prefix-stall-recovery/'+row[0],1)
  # Reused raw pairing cells include all valid/fault/resource combinations.
  old=read('cores/cpu07/verification/backlog2/results.json')
  for key,count in old['cells'].items():
   if key.startswith('unit/') and '/policy/' in key:put('V006','public-policy/'+key,count)
  if len(bindings[identity(cpu,'V006')])<=180:raise ValueError('missing public valid/fault/resource policy cells')
  put('G005','actual-saved-index-rtl-rejection',1);put('G005','current-repaired-unit',len(gr['repair']['cells']))
  for index,e in enumerate(gr['retained']['width_experiments']):put('G006',f'equal-architecture-width/{index}',e['events'])
  put('G006','reached-raw-pairing-limit',gr['retained']['width_experiments'][1]['events'])
 else:
  module('cpu08-10-backlog4').check(cpu);module('cpu08-10-backlog4-core').check(cpu)
  br=read(b+'/backend/results.json');cr=read(b+'/core/results.json');reports += [b+'/backend/results.json',b+'/core/results.json']
  if cpu!=10:
   for key,count in br['runs'][0]['observed']['cells'].items():put('V011','backend/'+key,count)
   for key,count in cr['runs'][0]['observed']['cells'].items():put('V011','core/'+key,count)
  if cpu==9:
   module('cpu09-backlog4-mmio').check();mr=read(b+'/mmio/results.json');reports.append(b+'/mmio/results.json')
   for key,sequence,device in mr['run']['observed']['device_witnesses']:put('V011','device-request-order/'+key,1)
  put('G005','actual-serial-head-rtl-rejection',1);put('G005','restored-rtl-identical-replay',len(br['runs'][2]['observed']['cells']))
  perf=cr['runs'][1]['observed']['experiments']
  for normal,serial in zip(perf[::2],perf[1::2]):put('G006','equal-architecture-workload/'+str(normal['workload']),normal['events'])
  put('G006','reached-physical-register-limit' if cpu==10 else 'reached-eight-entry-queue-limit',perf[2]['physical_empty'] if cpu==10 else perf[2]['full_cycles'])
 # Recompute every mandatory V's measured cells before deriving G004.
 mandatory=[]
 for row in before['requirements']:
  if '-V' not in row['id']:continue
  if row['id'] in bindings:
   keys=bindings[row['id']];mapping=[{'path':b+'/coverage.json','cells':{k:cells[k] for k in keys}}]
  else:
   audit.validate_checked(row,cpu);mapping=[]
   for item in row['interaction_evidence']:
    record=read(item['path']);mapping.append({'path':item['path'],'cells':{k:record['cells'][k] for k in item['required_cells']}})
    sources.add(item['path']);sources.update(record['source_hashes'])
  total=sum(v for m in mapping for v in m['cells'].values())
  if not total:raise ValueError('mandatory scenario has no measured positive cells')
  mandatory.append({'id':row['id'],'required_interactions':row['required_interactions'],'evidence':[{'path':m['path'],'required_cell_count':len(m['cells']),'observed_events':sum(m['cells'].values()),'cell_inventory_sha256':a.fingerprint(m['cells'])} for m in mapping]})
  put('G004','mandatory/'+row['id'],total)
 if len(mandatory)!=12:raise ValueError('missing original mandatory scenario')
 # Archive every new input/result/receipt; exclude only this derived output.
 artifacts={a.rel(p):a.digest(p) for p in sorted((ROOT/b).rglob('*')) if p.is_file() and p.name not in ['coverage.json','README.md','review.json']}
 for report in reports:
  sources.add(report)
  def collect(obj):
   if isinstance(obj,dict):
    if 'source_hashes' in obj:sources.update(obj['source_hashes'])
    for value in obj.values():collect(value)
   elif isinstance(obj,list):
    for value in obj:collect(value)
  collect(read(report))
 for row in before['requirements']:
  if '-V' in row['id'] and row['id'] not in bindings:
   for item in row['evidence']:
    sources.add(item['path'])
 source_hashes=a.snapshot(sources)
 return {'schema_version':1,'cpu':cpu,'status':'pass','kind':'revalidated-executed-rtl-composition','requirements':sorted(bindings),'source_hashes':source_hashes,'artifact_hashes':artifacts,'canonical_reports':reports,'cells':dict(sorted(cells.items())),'defined':len(cells),'hit':len(cells),'unhit':[],'bindings':{k:sorted(v) for k,v in bindings.items()},'mandatory_scenarios':mandatory,'ordinary_native_bins':len(bins),'scope':'Original finite CPU verification and selected graduation obligations. Stage-specific graduation/adversarial, reduced formal safety/nonvacuity/progress, and external firmware/OS obligations remain open; no unrestricted closure.'}

def wanted_rows(cpu,coverage):
 old=baseline(cpu);rows=copy.deepcopy(old['requirements']);path=base(cpu)+'/coverage.json'
 for row in rows:
  if row['id'] not in coverage['bindings']:continue
  if row['status']!='open' or row.get('documentary'):raise ValueError('target is not an original open behavioral requirement')
  keys=coverage['bindings'][row['id']]
  if not keys:raise ValueError('empty original interaction binding')
  row.update(status='checked',open=[],evidence=[{'kind':'coverage','path':path,'detail':'Raw RTL executions, exact canonical commands, independent ISA/ownership oracles, complete inherited/native tiers and independently reviewed reachability. Revalidate with tools/cpu07-10-backlog4-closures.py check.'},{'kind':'source','path':base(cpu)+'/README.md','detail':'Finite domains, supported-interface exclusions, independent reviewer and experiment limitations; original interaction wording retained.'}],interaction_evidence=[{'interaction':text,'path':path,'required_cells':keys,'hit_cells':keys} for text in row['required_interactions']])
 return rows

def validate_bindings(cpu,coverage,rows):
 expected=wanted_rows(cpu,coverage)
 if rows!=expected:raise ValueError('original IDs/titles/interactions, untouched rows, or exact evidence bindings changed')
 for row in rows:
  if row['id'] in coverage['bindings']:audit.validate_checked(row,cpu)
 remaining=[r['id'] for r in rows if r['status']=='open']
 if remaining!=[identity(cpu,k) for k in ['G007','G008','G009']]:raise ValueError('unfinished original requirements not preserved')

def bind(cpu):
 expected=derive(cpu);a.write(ROOT/base(cpu)/'coverage.json',expected)
 ledger=baseline(cpu);ledger['requirements']=wanted_rows(cpu,expected);a.write(ROOT/f'cores/cpu{cpu:02d}/verification/requirements.json',ledger);check(cpu)
def check(cpu):
 expected=derive(cpu);stored=read(base(cpu)+'/coverage.json')
 if stored!=expected:raise ValueError('derived coverage differs from complete current raw/source review')
 rows=read(f'cores/cpu{cpu:02d}/verification/requirements.json')['requirements'];validate_bindings(cpu,expected,rows)
 print(f'PASS CPU{cpu} backlog4 closure: {len(NEW[cpu])} original opens closed, all12 mandatory scenarios revalidated, exactly3 remain open',flush=True)
def self_test(cpu):
 check(cpu);count=0
 def reject(fn,label):
  nonlocal count
  try:fn()
  except (ValueError,KeyError,AssertionError):count+=1
  else:raise ValueError('accepted damaged archive: '+label)
 r=read(base(cpu)+'/regression/results.json');bad=copy.deepcopy(r);tier=next(iter(bad['builds']));cmd=bad['builds'][tier]['generate_command'];cmd[cmd.index('--top-module')+1]='foreign_top';reject(lambda:regression_canonical(cpu,bad),'self-consistent compiler scope')
 if cpu!=7:
  dependency=copy.deepcopy(r);dependency['builds']['uvm']['uvm_source_hashes'].pop(next(iter(dependency['builds']['uvm']['uvm_source_hashes'])));reject(lambda:regression_canonical(cpu,dependency),'missing native dependency')
 bad=copy.deepcopy(r);bad['runs'][0]['command'][0]='build/foreign/sim';bad['runs'][0]['command_sha256']=a.fingerprint(bad['runs'][0]['command']);reject(lambda:regression_canonical(cpu,bad),'self-consistent executable command')
 c=read(base(cpu)+'/coverage.json');rows=wanted_rows(cpu,c);target=next(row for row in rows if row['id'] in c['bindings']);target['required_interactions'][0]+=' weakened';reject(lambda:validate_bindings(cpu,c,rows),'changed original interaction')
 rows=wanted_rows(cpu,c);target=next(row for row in rows if row['id'] in c['bindings']);target['interaction_evidence'][0]['required_cells']=[];reject(lambda:validate_bindings(cpu,c,rows),'missing mandatory cell')
 rows=wanted_rows(cpu,c);rows[-1]['status']='checked';reject(lambda:validate_bindings(cpu,c,rows),'unfinished requirement closed')
 if cpu==7:
  validator=module('cpu07-backlog4-core');record=read(base(cpu)+'/core/results.json');positive=record['runs'][0];text=a.raw(positive['log']);parser=lambda t:validator.parse(t,0);negative=record['runs'][1];diagnostic='CPU05_DIFF'
 else:
  validator=module('cpu08-10-backlog4');record=read(base(cpu)+'/backend/results.json');positive=record['runs'][0];text=a.raw(positive['log']);parser=lambda t:validator.parse(cpu,t,0);negative=record['runs'][1];diagnostic='B4_SERIAL'
 line=next(s for s in text.splitlines() if '_CELL ' in s);reject(lambda:parser(text.replace(line+'\n','',1)),'missing executed cell');reject(lambda:parser(text+'\n%Error: hidden after success\n'),'hidden positive failure')
 negative_text=a.raw(negative['log']);reject(lambda:a.negative(negative_text.replace(diagnostic,'WRONG_CHECKER'),negative['exit_code'],diagnostic),'wrong negative signature');reject(lambda:a.negative(negative_text+'\n%Error: second failure\n',negative['exit_code'],diagnostic),'extra negative failure')
 print(f'PASS CPU{cpu} backlog4 publication hardening: {count} damaged command/binding/output cases rejected',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['bind','check','self-test']);p.add_argument('--cpu',type=int,choices=[7,8,9,10]);args=p.parse_args()
 for cpu in ([args.cpu] if args.cpu else [7,8,9,10]):{'bind':bind,'check':check,'self-test':self_test}[args.action](cpu)
if __name__=='__main__':main()
