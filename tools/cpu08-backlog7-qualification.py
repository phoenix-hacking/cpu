#!/usr/bin/env python3
"""Qualify CPU8's complete source-derived induction, with exact predicate splits."""
from __future__ import annotations
import argparse,copy,datetime,fnmatch,gzip,hashlib,importlib.util,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog7/qualified';BUILD=ROOT/'build/cpu08/backlog7/qualified'
def module(name,path):
 s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
proof=module('cpu08_frozen_proof',ROOT/'tools/cpu08-backlog7-proof.py');project=module('cpu08_exact_partitions',ROOT/'tools/cpu08-backlog7-project.py')
REPLACED={22,27,30,31}
ORIGINAL=[s for s in proof.SPECS if not(s[2]=='step' and s[1]=='step' and s[4] in REPLACED)]
DIRECT=[s for s in proof.SPECS if s[2]=='step' and s[1]=='step' and s[4] in {30,31}]
PARTITIONS=project.names()
SPECS=[(n,'partition',None) for n in PARTITIONS]+[(s[0],'direct',s) for s in DIRECT]
SCOPE='Actual production backend, two circular entries, four names per integer/FP namespace and six allocated lifetimes; both lanes, all five FU ports, arbitrary finite or infinite service delays for safety, full64-bit data/identity values and full812-bit held payloads. Reset plus all22 invariant-preservation conjuncts and all12 consequences. Captured operands and stable held requests use24 and15 exhaustive clauses and two formally proved equivalences to the original SystemVerilog predicates. Other accepted queries retain the original models, assumptions and selectors; two additional direct queries use explicit QF_BV solver logic.13 reached reset witnesses include a completion hole, three actual production-source mutations fail and unchanged-source repairs pass. Fair progress is the separately proved finite rank and round-robin service theorem under eventual FU/memory/retirement service and retained responses. No unrestricted geometry/token-wrap/ISA/physical signoff.'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def digest(b):return hashlib.sha256(b).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def inputs():return proof.inputs()|{rel(p):sha(p) for p in [SELF,Path(project.__file__),OUT/'README.md']}
def spec(n):return next(s for s in SPECS if s[0]==n)
def model_paths(s):
 n,kind,original=s
 return (OUT/(n+'.smt2.gz'),BUILD/(n+'.smt2')) if kind=='partition' else (proof.OUT/'step.smt2.gz',proof.BUILD/'step.smt2')
def command(s,python,smtbmc):
 n,kind,original=s
 cmd=[python,smtbmc,'-s','z3','--unroll','--logic','QF_BV','--presat','--noprogress','--timeout','300','-t','1']
 if kind=='direct':cmd+=['--smtc',rel(proof.base.OUT/(f'select-{original[4]:02d}.smtc'))]
 return cmd+[rel(model_paths(s)[1])]
def expected_input(s):
 archive,actual=model_paths(s);b=gzip.decompress(archive.read_bytes())
 return {'input_path':rel(actual),'archive_path':rel(archive),'archive_sha256':sha(archive),'raw_sha256':digest(b),'bytes':len(b)}
def observation(s,phase):
 expected=expected_input(s);path=ROOT/expected['input_path'];actual=path.read_bytes();stat=path.stat()
 if digest(actual)!=expected['raw_sha256'] or len(actual)!=expected['bytes']:raise ValueError('Actual solver input does not equal archived exact model')
 return expected|{'phase':phase,'observed_utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'mtime_ns':stat.st_mtime_ns,'ctime_ns':stat.st_ctime_ns}
def inspect_run(r,s):
 n,kind,original=s;cmd=r['command'];log=OUT/(n+'.log');text=log.read_text();expected=expected_input(s)
 if len(cmd)<2 or Path(cmd[0]).name not in ['python','python3'] or Path(cmd[1]).name!='yosys-smtbmc' or cmd!=command(s,cmd[0],cmd[1]):raise ValueError('Changed exact partition/direct solver command')
 if r['name']!=n or r['kind']!=kind or r['exit_code']!=0 or r['log_sha256']!=sha(log) or r['input_fingerprint']!=proof.base.fp(inputs()):raise ValueError('Incomplete or stale qualification query')
 prefix='COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+expected['archive_sha256']+'\nRAW_INPUT_SHA256 '+expected['raw_sha256']+'\n'
 if not text.startswith(prefix) or 'Solver: z3' not in text or text.count('Status: PASSED')!=1 or len(re.findall(r'Checking assertions in step \d+\.\.',text))!=1 or re.search(r'Status: FAILED|Traceback|BrokenPipe|Unexpected|timed out|Unreached|unknown',text,re.I):raise ValueError('Query has no complete exact solver proof')
 before,after=r['before'],r['after']
 for ob,phase in [(before,'before-query'),(after,'after-query')]:
  if {k:ob[k] for k in expected}!=expected or ob['phase']!=phase or not all(isinstance(ob[k],int) for k in ['mtime_ns','ctime_ns']):raise ValueError('Missing exact solver-input observation')
 if datetime.datetime.fromisoformat(before['observed_utc'])>datetime.datetime.fromisoformat(after['observed_utc']):raise ValueError('Reversed input observation time')
 if any(before[k]!=after[k] for k in expected.keys()|{'mtime_ns','ctime_ns'}):raise ValueError('Solver input changed during execution')
def original_preparation():
 d=read(proof.OUT/'prepared.json')
 if d['source_hashes']!=proof.inputs():raise ValueError('Original frozen sources changed')
 if (proof.OUT/'algebra.smt2').read_text()!=proof.algebra() or (proof.OUT/'fair-drain.smtc').read_text()!=proof.fair_stimulus() or (proof.OUT/'result-retention.smtc').read_text()!=proof.retention():raise ValueError('Original arithmetic or witness constraint changed')
 if [r['name'] for r in d['frontends']]!=proof.MODELS:raise ValueError('Missing original source compiler receipt')
 for row,n in zip(d['frontends'],proof.MODELS):
  proof.base.model_check(row,n);proof.arbitrary_initial(n)
  if row['input_fingerprint']!=proof.base.fp(proof.base.inputs()):raise ValueError('Changed original compiled sources')
  if gzip.decompress((proof.OUT/(n+'.smt2.gz')).read_bytes()).decode()!=proof.substitute(proof.raw(n)) or (proof.OUT/(n+'-operand-bounds.smt2')).read_text()!=proof.cone(proof.raw(n)):raise ValueError('Invalid exact arithmetic derivation')
 for i in range(13):
  if gzip.decompress((proof.OUT/(f'cover-bit-{i:02d}.smt2.gz')).read_bytes()).decode()!=proof.projected(i):raise ValueError('Changed named source cover')
 math=['algebra']+[n+'-operand-bounds' for n in proof.MODELS]
 if [r['name'] for r in d['math']]!=math:raise ValueError('Incomplete exact arithmetic proof inventory')
 for r,n in zip(d['math'],math):proof.inspect_math(r,n)
 return d
def models():
 out={}
 for n in PARTITIONS:
  archive=OUT/(n+'.smt2.gz');expected=project.project(n)
  if gzip.decompress(archive.read_bytes()).decode()!=expected:raise ValueError('Partition changed actual design, assumptions, data width or predicate')
  out[n]={'archive':rel(archive),'archive_sha256':sha(archive),'raw_sha256':digest(expected.encode()),'predicate':project.predicate(n),'source_archive_sha256':sha(project.SOURCE)}
 return out
def obligations():
 covered={s[0]:{'method':'original','queries':[s[0]]} for s in ORIGINAL}
 for s in DIRECT:covered[s[0]]={'method':'exact-direct-QF_BV','queries':[s[0]]}
 replacements={22:('operand-','operands-equivalence'),27:('hold-','holds-equivalence')}
 for index,(prefix,equivalence) in replacements.items():
  name=next(s[0] for s in proof.SPECS if s[1]=='step' and s[4]==index)
  covered[name]={'method':'exhaustive-source-predicate-partition','queries':[n for n in PARTITIONS if n.startswith(prefix)]+[equivalence]}
 if set(covered)!={s[0] for s in proof.SPECS}:raise ValueError('Incomplete original obligation partition')
 return {s[0]:covered[s[0]] for s in proof.SPECS}
def cells():return proof.cells()|{'predicate-partition/'+n:1 for n in PARTITIONS}|{'consumption/pre-and-post/'+s[0]:1 for s in SPECS}
def validate_record(d,source,prepared,model_map):
 if d['cpu']!=8 or d['status']!='pass' or d['requirements_closed']!=['CPU08-G008'] or d['source_hashes']!=source or d['scope']!=SCOPE:raise ValueError('Stale/wrong CPU8 formal qualification')
 if d['original_preparation']!=prepared or d['models']!=model_map or d['obligations']!=obligations():raise ValueError('Changed source compilation, exact partition or proof composition')
 if [r['name'] for r in d['original_runs']]!=[s[0] for s in ORIGINAL] or [r['name'] for r in d['runs']]!=[s[0] for s in SPECS]:raise ValueError('Incomplete accepted final query inventory')
 for r,s in zip(d['original_runs'],ORIGINAL):
  proof.inspect_run(r,s)
  if r['input_fingerprint']!=proof.base.fp(proof.inputs()):raise ValueError('Original query source fingerprint changed')
 for r,s in zip(d['runs'],SPECS):inspect_run(r,s)
 if d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']:raise ValueError('Missing original proof obligation')
def check(data=None,quiet=False):
 d=read(OUT/'results.json') if data is None else data
 validate_record(d,inputs(),original_preparation(),models())
 if not quiet:print('PASS CPU08-G008: all54 original obligations; '+str(len(ORIGINAL))+' original queries, '+str(len(SPECS))+' exact new queries,8 arithmetic proofs; full-width source data and arbitrary safety delays')
 return d
def prepare():
 OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True);original_preparation()
 for n in PARTITIONS:
  text=project.project(n);(OUT/(n+'.smt2.gz')).write_bytes(gzip.compress(text.encode(),mtime=0));(BUILD/(n+'.smt2')).write_text(text)
 write(OUT/'prepared.json',{'source_hashes':inputs(),'models':models(),'obligations':obligations()});print('PREPARED immutable CPU8 full-width exact partitions')
def queries(a):
 before=inputs();prepared=read(OUT/'prepared.json')
 if prepared['source_hashes']!=before or prepared['models']!=models() or prepared['obligations']!=obligations():raise ValueError('Frozen qualification preparation changed')
 env=proof.environment(a);selected=[s for s in SPECS if any(fnmatch.fnmatchcase(s[0],p) for p in a.select.split(','))]
 if not selected:raise ValueError('No selected exact query')
 for s in selected:
  n,kind,original=s;receipt=OUT/(n+'-run.json')
  if a.resume and receipt.exists():inspect_run(read(receipt),s);continue
  initial=observation(s,'before-query');cmd=command(s,sys.executable,a.smtbmc);log=OUT/(n+'.log');print('SOLVE '+n,flush=True)
  with log.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nMODEL_SHA256 '+initial['archive_sha256']+'\nRAW_INPUT_SHA256 '+initial['raw_sha256']+'\n');f.flush()
   r=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=360)
  final=observation(s,'after-query');row={'name':n,'kind':kind,'command':cmd,'exit_code':r.returncode,'log_sha256':sha(log),'input_fingerprint':proof.base.fp(before),'before':initial,'after':final}
  inspect_run(row,s);write(receipt,row)
 if inputs()!=before:raise ValueError('Qualification sources changed during execution')
 print('COMPLETE CPU8 exact qualified queries='+str(len(selected)),flush=True)
def proposal(d):
 row=copy.deepcopy(next(r for r in read(ROOT/'cores/cpu08/verification/requirements.json')['requirements'] if r['id']=='CPU08-G008'));path=rel(OUT/'results.json');c=sorted(d['cells'])
 row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':SCOPE}],interaction_evidence=[{'interaction':t,'path':path,'required_cells':c,'hit_cells':c} for t in row['required_interactions']]);row.pop('documentary',None);write(OUT/'proposed-rows.json',[row])
def finish():
 d={'schema_version':1,'cpu':8,'status':'pass','requirements_closed':['CPU08-G008'],'source_hashes':inputs(),'original_preparation':original_preparation(),'models':models(),'obligations':obligations(),'original_runs':[read(proof.OUT/(s[0]+'-run.json')) for s in ORIGINAL],'runs':[read(OUT/(s[0]+'-run.json')) for s in SPECS],'scope':SCOPE,'cells':cells(),'defined':len(cells()),'unhit':[]}
 check(d);write(OUT/'results.json',d);proposal(d)
def self_test():
 d=check(quiet=True);bad=[];source=inputs();prepared=original_preparation();model_map=models();count=0
 for k,v in [('status','open'),('requirements_closed',[]),('source_hashes',{}),('original_preparation',{}),('models',{}),('obligations',{}),('original_runs',[]),('runs',[]),('scope','narrowed data'),('cells',{}),('defined',0),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[k]=v;bad.append(b)
 for b in bad:
  try:validate_record(b,source,prepared,model_map)
  except (ValueError,KeyError,TypeError,IndexError,StopIteration):count+=1
  else:raise ValueError('Damaged formal qualification accepted')
 for group,ss,inspector in [('original_runs',ORIGINAL,proof.inspect_run),('runs',SPECS,inspect_run)]:
  for i in range(len(d[group])):
   for k,v in [('exit_code',99),('command',[]),('log_sha256','0'*64)]:
    row=copy.deepcopy(d[group][i]);row[k]=v
    try:inspector(row,ss[i])
    except (ValueError,KeyError,TypeError,IndexError):count+=1
    else:raise ValueError('Damaged individual formal receipt accepted')
 for k,v in [('raw_sha256','0'*64),('phase','after-query'),('input_path','different.smt2')]:
  row=copy.deepcopy(d['runs'][0]);row['before'][k]=v
  try:inspect_run(row,SPECS[0])
  except (ValueError,KeyError,TypeError,IndexError):count+=1
  else:raise ValueError('Damaged consumption record accepted')
 print('PASS CPU8 final qualification damaged-record controls='+str(count))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','queries','finish','check','self-test']);p.add_argument('--resume',action='store_true');p.add_argument('--select',default='*');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--smtbmc',default='yosys-smtbmc');p.add_argument('--yices',default='yices-smt2');p.add_argument('--z3',default='z3');a=p.parse_args()
 if a.action=='prepare':prepare()
 elif a.action=='queries':queries(a)
 elif a.action=='finish':finish()
 elif a.action=='check':check()
 else:self_test()
