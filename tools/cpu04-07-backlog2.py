#!/usr/bin/env python3
"""Execute/check source-bound CPU4-7 second-batch finite interaction evidence.

Archive checking is Python-only. Every positive cell is emitted after an
independent SV check. Negative controls never add functional coverage.
"""
import argparse,copy,hashlib,importlib.util,json,re,resource,shutil,subprocess
from itertools import product
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).relative_to(ROOT).as_posix()
def module(name):
 s=importlib.util.spec_from_file_location(name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
small=module('cpu04-07-backlog')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def rel(p):return p.relative_to(ROOT).as_posix()
def output(cpu):return ROOT/f'cores/cpu{cpu:02}/verification/backlog2'
def stages(cpu):return {4:['core','timer'],5:['arch','lrsc','isa'],6:['coherence'],7:['unit','pair']}[cpu]
def sources(cpu,stage):
 root=f'cores/cpu{cpu:02}';top=f'cpu{cpu:02}_backlog2_{stage}_tb';bench=f'{root}/verification/backlog2/{top}.sv'
 if cpu==4:
  names=[root+'/'+x for x in (ROOT/root/'fast.f').read_text().splitlines()][:-1] if stage=='core' else [f'{root}/rtl/cpu04_pkg.sv',f'{root}/rtl/cpu04_peripherals.sv']
 elif cpu==7 and stage=='pair':
  names=json.loads((ROOT/root/'verification/sources.json').read_text())['rtl']+[f'{root}/tb/cpu05_ref_pkg.sv',f'{root}/tb/cpu05_program_pkg.sv']
 else:
  tier={'arch':'arch','lrsc':'l2','isa':'fast','coherence':'unit','unit':'unit'}[stage]
  names=json.loads((ROOT/root/'verification/sources.json').read_text())['tiers'][tier]['sources'][:-1]
 return names+[bench],top

def mutations(cpu,stage):
 if (cpu,stage)==(4,'core'):return [('retirement_observer',None,None,None,'CPU04_DIFF', ['+MUTATE_TRACE'])]
 if (cpu,stage)==(4,'timer'):return [('compare','cores/cpu04/rtl/cpu04_peripherals.sv','assign irq_timer_o = mtime_q >= mtimecmp_q;','assign irq_timer_o = mtime_q > mtimecmp_q;','CPU04_B2_TIMER exact interrupt level including intermediate half-written compare',[])]
 if (cpu,stage)==(5,'arch'):return [('word','cores/cpu05/rtl/rv64_execute.sv','result_o=sext32(word_result);',"result_o={32'b0,word_result};",'CPU05_B2_ARCH word/XLEN boundary matrix',[]),('permission','cores/cpu05/rtl/cpu05_mmu.sv','return access_ok&&user_ok&&flags[6]',"return access_ok&&1'b1&&flags[6]",'CPU05_B2_ARCH translation VA=',[])]
 if (cpu,stage)==(5,'lrsc'):return [('clear','cores/cpu05/rtl/cpu05_l2.sv','if(reservation_clear_i) reservation_valid_q<=0;','if(reservation_clear_i) reservation_valid_q<=reservation_valid_q;','CPU05_L2_CHECK SC result',[])]
 if (cpu,stage)==(5,'isa'):return [] # Numerical RTL control is executed in the arch bench.
 if cpu==6:return [('dirty_observer',None,None,None,'CPU06_CHECK CPU06_DIRTY_VALUE authoritative data',['+MUTATE_DIRTY_DATA'])]
 if (cpu,stage)==(7,'unit'):return [('saved_index','cores/cpu07/rtl/cpu07_predictor.sv','counters_q[pending_prediction_q.index]','counters_q[resolution_btb_index ^ history_q]','CPU07_PREDICTOR_STATE',[])]
 if (cpu,stage)==(7,'pair'):return [('waw','cores/cpu07/rtl/cpu07_pairing.sv','older.rd == younger.rd','older.rd != younger.rd','CPU07_B2_PAIR_ACCEPT',[])]
 raise ValueError('unknown control')
def planned(cpu,stage):
 if cpu==6:return [('delay0',['+SEED=1','+MAX_DELAY=0']),('delay7',['+SEED=42','+MAX_DELAY=7']),('delay31',['+SEED=257','+MAX_DELAY=31'])]
 if cpu==5 and stage=='lrsc':return [('delay0',['+SEED=1','+MAX_DELAY=0']),('delay31',['+SEED=257','+MAX_DELAY=31'])]
 return [('positive',['+SEED=1','+MAX_DELAY=7'])]
def keys(dims):return {'/'.join(map(str,k)) for k in product(*(range(d) for d in dims))}
def expected(cpu,stage):
 if (cpu,stage)==(4,'core'):
  returns={f'{p}/{e}/{r}' for p,e,r in product(range(4),range(4),range(3)) if r!=2 or (p==0 and e<2)}
  return {'csr':keys([6,4,15,4,2]),'return':returns,'irq':keys([7,8,2,2,2])}
 if (cpu,stage)==(4,'timer'):return {'timer':keys([5,3,3,2,3])}
 if (cpu,stage)==(5,'arch'):
  integer={f'{w}/{o}/{f}/{h}/{b}/{s}' for w,o,f,h,b,s in product(range(2),range(5),range(2),range(5),range(7),range(6)) if (o,f)!=(1,1)}
  permission=set()
  for v,ad,s,m,p,a,h in product(range(16),range(4),range(2),range(2),range(2),range(3),range(2)):
   r,w,x=bool(v&1),bool(v&2),bool(v&4);cacheable=bool(ad&1) and not(w and not r) and (x if a==2 else (r or x))
   if not h or cacheable:permission.add(f'{v}/{ad}/{s}/{m}/{p}/{a}/{h}')
  return {'integer':integer,'walk':keys([3,8,3,3,3]),'permission':permission}
 if (cpu,stage)==(5,'lrsc'):return {'lrsc':keys([3,2,10])}
 if (cpu,stage)==(5,'isa'):return {'isa':{f'{w}/{s}/{c}/{x}' for w,s,c,x in product(range(4),range(2),range(8),range(8)) if not(w==3 and s==1)},'lrsc_trap':keys([3,3])}
 if cpu==6:return {'stable':keys([2,6,5,3]),'dirty':{f'{o}/{r}/{p}/{d}' for o,r,p,d in product(range(2),range(2),range(4),range(3)) if (o!=r or p==0) and (p!=0 or d==0)},'atomic':keys([2,3,11,3,3])}
 if (cpu,stage)==(7,'pair'):return {'pair':keys([30,30,8]),'serial_dep':keys([4,5,2,2])}
 if (cpu,stage)==(7,'unit'):return {'policy':keys([42,42]),'history':keys([16,2,2,3,4]),'bimodal':keys([16,4,2,3,3])}
 raise ValueError('unknown product')
def parse(cpu,stage,text):
 if re.search(r'%Error:|%Fatal:|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('error in positive evidence')
 want=expected(cpu,stage);cells={};witnesses={}
 for line in text.splitlines():
  if line.startswith('B2_CELL '):
   m=re.fullmatch(r'B2_CELL group=([a-z_]+) key=(\d+(?:/\d+)*)',line)
   if not m:raise ValueError('malformed positive cell')
   g,k=m.groups();n=g+'/'+k
   if g not in want or k not in want[g] or n in cells:raise ValueError('unexpected/duplicate positive cell')
   cells[n]=1
  elif cpu==7 and stage=='unit' and line.startswith('CPU07_PAIR_CELLS '):
   m=re.fullmatch(r'CPU07_PAIR_CELLS older=(\d+) younger=(\d+) checked=([a-fA-F0-9]{64})',line)
   if not m or int(m[3],16)!=(1<<256)-1:raise ValueError('missing policy subcell')
   n=f'policy/{m[1]}/{m[2]}'
   if n in cells or f'{m[1]}/{m[2]}' not in want['policy']:raise ValueError('duplicate/unexpected policy cell')
   cells[n]=256
  elif cpu==7 and stage=='unit' and line.startswith('CPU07_HISTORY_CELL '):
   m=re.fullmatch(r'CPU07_HISTORY_CELL history=(\d+) predicted=(\d+) outcome=(\d+) delay=(\d+) cancel=(\d+) checked=1',line)
   if not m:raise ValueError('malformed history cell')
   n='history/'+'/'.join(m.groups())
   if n in cells or '/'.join(m.groups()) not in want['history']:raise ValueError('duplicate/unexpected history cell')
   cells[n]=1
  elif cpu==7 and stage=='unit' and line.startswith('CPU07_BIMODAL_CELL '):
   m=re.fullmatch(r'CPU07_BIMODAL_CELL index=(\d+) counter=(\d+) outcome=(\d+) alias=(\d+) delay=(\d+) predicted=(\d+)',line)
   if not m or int(m[6])!=int(int(m[4])==0 and int(m[2])>=2):raise ValueError('bad bimodal prediction')
   n='bimodal/'+'/'.join(m.groups()[:5])
   if n in cells or '/'.join(m.groups()[:5]) not in want['bimodal']:raise ValueError('duplicate/unexpected bimodal cell')
   cells[n]=1
 expected_names={g+'/'+k for g,ks in want.items() for k in ks}
 if set(cells)!=expected_names:raise ValueError(f'incomplete {cpu}/{stage}: {len(cells)}/{len(expected_names)}; missing {sorted(expected_names-set(cells))[:5]}')
 marker=r'^CPU07_UNIT_PASS .*bimodal_cross_cells=1152 history_cross_cells=768$' if cpu==7 and stage=='unit' else rf'^B2_PASS cells={len(cells)} checks=\d+$'
 if len(re.findall(marker,text,re.M))!=1 or len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$',text,re.M))!=1:raise ValueError('missing/duplicate final completion')
 return dict(sorted(cells.items()))
def negative(text,code,fatal):
 small.exact_rejection(text,code,fatal)
 boundary=r'(?=[0-9a-f])' if fatal.endswith('=') else r'(?=$|\s)'
 if not re.search(r'^\[[0-9]+\] %Fatal: [^:\n]+:[0-9]+: Assertion failed in [^:\n]+: '+re.escape(fatal)+boundary,text,re.M):raise ValueError('fatal diagnostic is not the exact intended assertion')
 if re.search(r'^B2_PASS(?: |$)',text,re.M):raise ValueError('negative contains success marker')
def execute_bound(command,log,built):
 actual=sha(Path(command[0]))
 if actual!=built['binary_sha256']:raise ValueError('executable differs from named build before execution')
 def no_core():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
 with log.open('w') as stream:
  stream.write('COMMAND '+json.dumps(command)+'\nBINARY_SHA256 '+actual+'\n');stream.flush()
  code=subprocess.run(command,cwd=ROOT,stdout=stream,stderr=subprocess.STDOUT,timeout=1200,preexec_fn=no_core).returncode
 if sha(Path(command[0]))!=actual:raise ValueError('executable changed during execution')
 return code,actual
def run_header(row,text):
 if not text.startswith('COMMAND '+json.dumps(row['command'])+'\nBINARY_SHA256 '+row['binary_sha256']+'\n'):raise ValueError('raw run identity header mismatch')
def source_hashes(cpu):
 names={SELF,'tools/cpu04-07-backlog.py'}
 for st in stages(cpu):names.update(sources(cpu,st)[0])
 if cpu in (5,7):names.update(rel(p) for p in (ROOT/f'cores/cpu{cpu:02}/verification/vectors/fp').glob('*') if p.is_file())
 names.add(f'cores/cpu{cpu:02}/fast.f' if cpu==4 else f'cores/cpu{cpu:02}/verification/sources.json')
 return {n:sha(ROOT/n) for n in sorted(names)}
def built_inputs(cpu,stage,selected,built):
 if built.get('compiled_sources')!=selected or built.get('source_hashes')!={n:sha(ROOT/n) for n in selected}:raise ValueError('stale/incomplete compiled input identity')
 if built.get('pre_build_source_hashes')!=built['source_hashes'] or sha(ROOT/built['input_receipt'])!=built['input_receipt_sha256'] or json.loads((ROOT/built['input_receipt']).read_text())!={'compiled_sources':selected,'source_hashes':built['source_hashes']}:raise ValueError('missing independent pre-build input receipt')
 if built['input_receipt']!=rel(output(cpu)/(built['build_name']+'-inputs.json')):raise ValueError('wrong input receipt owner')
 top=sources(cpu,stage)[1];cmd=built['generation'];mdir=cmd[cmd.index('--Mdir')+1]
 prefix=[cmd[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module',top]
 if cmd!=prefix+selected+['--Mdir',mdir,'-o','sim'] or not Path(mdir).is_absolute() or not mdir.endswith(f'/build/cpu{cpu:02}/backlog/backlog2-'+built['build_name']):raise ValueError('wrong complete compiler top/source/configuration')
 link=built['compilation'];jobs=link[link.index('-j')+1]
 if jobs not in ('1','2') or link!=['make','-C',mdir,'-f',f'V{top}.mk','-j',jobs,'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']:raise ValueError('wrong link configuration')
 if built.get('generation_exit_code')!=0 or built.get('compilation_exit_code')!=0 or not re.fullmatch('[a-f0-9]{64}',built.get('binary_sha256','')):raise ValueError('missing successful compiler/binary identity')
 for k in ('build_log','link_log'):
  if built[k]!=rel(output(cpu)/('backlog2-'+built['build_name']+'-'+('build' if k=='build_log' else 'link')+'.log')):raise ValueError('build artifact path does not match named owner')
  if sha(ROOT/built[k])!=built[k+'_sha256']:raise ValueError('build artifact changed')

def artifact_names(cpu,r):
 names=set()
 for c in r['campaigns']:
  names.add(rel(output(cpu)/(c['stage']+'-build.json')))
  for b in [c['build']]+[x['build'] for x in c['controls']]:
   names.update([b['build_log'],b['link_log'],b['input_receipt']])
  names.update(x['log'] for x in c['runs']+c['controls'])
  for x in c['controls']:
   if x['mutation']:
    names.add(x['mutation']['path']);names.add(rel(output(cpu)/(c['stage']+'-'+x['name']+'-build.json')))
 return names

def bind_archival_metadata(cpu,r):
 for c in r['campaigns']:
  for name,b in [(c['stage'],c['build'])]+[(c['stage']+'-'+x['name'] if x['mutation'] else c['stage'],x['build']) for x in c['controls']]:
   path=output(cpu)/(name+'-build.json');saved=json.loads(path.read_text())
   for k in ('generation','compilation','binary_sha256','compiled_sources','source_hashes','build_log_sha256','link_log_sha256'):
    if saved.get(k)!=b.get(k):raise ValueError('build receipt differs from executed campaign')
   b.update(build_name=name,generation_exit_code=0,compilation_exit_code=0)
   path.write_text(json.dumps(b,indent=2)+'\n')
  for x in c['runs']:
   if x['binary_sha256']!=c['build']['binary_sha256']:raise ValueError('executed positive binary differs from named build')
   x.update(build_name=c['stage'])
  for x in c['controls']:
   if x['binary_sha256']!=x['build']['binary_sha256']:raise ValueError('executed negative binary differs from named build')
   x.update(build_name=x['build']['build_name'])
 r['artifact_hashes']={n:sha(ROOT/n) for n in sorted(artifact_names(cpu,r))}
def build(cpu,stage,selected,name,verilator,jobs):
 out=output(cpu);top=sources(cpu,stage)[1];receipt=out/(name+'-build.json');work=ROOT/f'build/cpu{cpu:02}/backlog'/('backlog2-'+name);binary=work/'sim'
 bound={n:sha(ROOT/n) for n in selected}
 if receipt.exists() and binary.exists():
  b=json.loads(receipt.read_text())
  if b.get('pre_build_source_hashes')==bound and b.get('source_hashes')==bound and b.get('compiled_sources')==selected and b['binary_sha256']==sha(binary):
   built_inputs(cpu,stage,selected,b);return binary,b
 # A prototype receipt lacking pre-build fingerprints never qualifies by mtime.
 # Regenerate in a clean isolated directory so old objects cannot certify it.
 if work.exists():shutil.rmtree(work)
 input_receipt=out/(name+'-inputs.json');input_receipt.write_text(json.dumps({'compiled_sources':selected,'source_hashes':bound},indent=2)+'\n')
 binary,b=small.build(cpu,'backlog2-'+name,selected,top,verilator,jobs,out)
 if {n:sha(ROOT/n) for n in selected}!=bound:raise ValueError('compiled sources changed during build')
 b.update(compiled_sources=selected,source_hashes=bound,pre_build_source_hashes=bound,input_receipt=rel(input_receipt),input_receipt_sha256=sha(input_receipt),build_name=name,generation_exit_code=0,compilation_exit_code=0);receipt.write_text(json.dumps(b,indent=2)+'\n')
 return binary,b

def run(cpu,verilator,jobs):
 out=output(cpu);out.mkdir(parents=True,exist_ok=True);before=source_hashes(cpu);campaigns=[];allcells={}
 for st in stages(cpu):
  selected,top=sources(cpu,st);binary,b=build(cpu,st,selected,st,verilator,jobs);rows=[]
  for name,args in planned(cpu,st):
   command=[str(binary),*args];log=out/(st+'-'+name+'.log');code,actual=execute_bound(command,log,b)
   if code:raise ValueError(f'{cpu}/{st} positive failed: '+log.read_text()[-3000:])
   cells=parse(cpu,st,log.read_text());allcells.update({f'{st}/{name}/{k}':v for k,v in cells.items()})
   rows.append(dict(name=name,command=command,binary_sha256=actual,exit_code=code,log=rel(log),log_sha256=sha(log),cells=cells))
  controls=[]
  for name,source,old,new,fatal,args in mutations(cpu,st):
   mutation=None;compiled=selected;negative_binary=binary;negative_build=b
   if source:
    original=(ROOT/source).read_text()
    if old not in original:raise ValueError('mutation anchor absent '+source+' '+old)
    mutant=out/'mutants'/name/Path(source).name;mutant.parent.mkdir(parents=True,exist_ok=True);mutant.write_text(original.replace(old,new))
    compiled=[rel(mutant) if n==source else n for n in selected]
    negative_binary,negative_build=build(cpu,st,compiled,st+'-'+name,verilator,jobs)
    mutation=dict(source=source,original=old,replacement=new,path=rel(mutant),sha256=sha(mutant),occurrences=original.count(old))
   command=[str(negative_binary),'+MAX_DELAY=0',*args];log=out/(st+'-negative-'+name+'.log');code,actual=execute_bound(command,log,negative_build)
   negative(log.read_text(),code,fatal)
   controls.append(dict(name=name,kind='RTL mutation' if source else 'observer corruption',mutation=mutation,build=negative_build,command=command,binary_sha256=actual,exit_code=code,expected_fatal=fatal,log=rel(log),log_sha256=sha(log)))
   for cache in negative_binary.parent.glob('*.gch'):cache.unlink()
  for cache in binary.parent.glob('*.gch'):cache.unlink()
  campaigns.append(dict(stage=st,top=top,build=b,runs=rows,controls=controls))
  print(f'PASS CPU{cpu:02}/{st} positives={len(rows)} controls={len(controls)}',flush=True)
 if before!=source_hashes(cpu):raise ValueError('inputs changed during execution')
 r=dict(schema_version=1,cpu=cpu,status='pass',source_hashes=before,campaigns=campaigns,cells=allcells,defined=len(allcells),checked_subcells=sum(allcells.values()),unhit=[],verification_closure='not_claimed')
 bind_archival_metadata(cpu,r)
 (out/'results.json').write_text(json.dumps(r,indent=2)+'\n');check(cpu)

def check(cpu,report=None):
 r=json.loads((output(cpu)/'results.json').read_text()) if report is None else report
 if r['cpu']!=cpu or r['status']!='pass' or r['source_hashes']!=source_hashes(cpu):raise ValueError('stale/incomplete current-source evidence')
 if [c['stage'] for c in r['campaigns']]!=stages(cpu):raise ValueError('missing/reordered stage')
 if r.get('artifact_hashes')!={n:sha(ROOT/n) for n in sorted(artifact_names(cpu,r))}:raise ValueError('missing/changed exact archive artifact inventory')
 cells={}
 for c in r['campaigns']:
  st=c['stage'];selected,top=sources(cpu,st)
  if c['top']!=top:raise ValueError('wrong top')
  if c['build']['build_name']!=st or json.loads((output(cpu)/(st+'-build.json')).read_text())!=c['build']:raise ValueError('missing/substituted baseline build receipt')
  built_inputs(cpu,st,selected,c['build'])
  if [x['name'] for x in c['runs']]!=[x[0] for x in planned(cpu,st)]:raise ValueError('wrong positive run inventory')
  for row,(_,args) in zip(c['runs'],planned(cpu,st)):
   if row.get('build_name')!=st or row.get('binary_sha256')!=c['build']['binary_sha256'] or row['log']!=rel(output(cpu)/(st+'-'+row['name']+'.log')):raise ValueError('positive binary/build/log owner mismatch')
   p=ROOT/row['log']
   if row['exit_code']!=0 or sha(p)!=row['log_sha256'] or row['command'][1:]!=args or row['command'][0]!=str(Path(c['build']['generation'][c['build']['generation'].index('--Mdir')+1])/'sim'):raise ValueError('invalid positive run/log/command')
   run_header(row,p.read_text());measured=parse(cpu,st,p.read_text())
   if measured!=row['cells']:raise ValueError('reported cells differ from raw observations')
   cells.update({f'{st}/{row["name"]}/{k}':v for k,v in measured.items()})
  controls=mutations(cpu,st)
  if [x['name'] for x in c['controls']]!=[x[0] for x in controls]:raise ValueError('wrong control inventory')
  for row,(name,source,old,new,fatal,args) in zip(c['controls'],controls):
   key=st+'-'+name if source else st
   if row.get('build_name')!=key or row['build']['build_name']!=key or row.get('binary_sha256')!=row['build']['binary_sha256'] or row['log']!=rel(output(cpu)/(st+'-negative-'+name+'.log')):raise ValueError('negative binary/build/log owner mismatch')
   if json.loads((output(cpu)/(key+'-build.json')).read_text())!=row['build']:raise ValueError('missing/substituted negative build receipt')
   p=ROOT/row['log']
   if sha(p)!=row['log_sha256'] or row['expected_fatal']!=fatal or row['command'][1:]!=['+MAX_DELAY=0',*args] or row['command'][0]!=str(Path(row['build']['generation'][row['build']['generation'].index('--Mdir')+1])/'sim'):raise ValueError('negative log/expectation changed')
   run_header(row,p.read_text());negative(p.read_text(),row['exit_code'],fatal)
   if source:
    m=row['mutation'];original=(ROOT/source).read_text();mp=ROOT/m['path']
    expected=dict(source=source,original=old,replacement=new,path=m['path'],sha256=sha(mp),occurrences=original.count(old))
    if m['path']!=rel(output(cpu)/'mutants'/name/Path(source).name) or m!=expected or mp.read_text()!=original.replace(old,new) or row['kind']!='RTL mutation':raise ValueError('wrong retained RTL mutant')
    compiled=[m['path'] if n==source else n for n in selected]
   else:
    if row['mutation'] is not None or row['kind']!='observer corruption' or row['build']!=c['build']:raise ValueError('observer control identity changed')
    compiled=selected
   built_inputs(cpu,st,compiled,row['build'])
 if r['cells']!=cells or r['defined']!=len(cells) or r['checked_subcells']!=sum(cells.values()) or r['unhit']:raise ValueError('aggregate cell ledger mismatch')
 print(f'PASS CPU{cpu:02} backlog2 {len(cells)} observed cell groups / {sum(cells.values())} checked subcells')
 return r

def refresh_validator(cpu):
 # This is a validation-only update. It may update this parser's fingerprint,
 # but refuses any changed simulator, bench, manifest or shared runner input.
 path=output(cpu)/'results.json';r=json.loads(path.read_text());old=r['source_hashes'];current=source_hashes(cpu)
 if {k:v for k,v in old.items() if k!=SELF}!={k:v for k,v in current.items() if k!=SELF}:raise ValueError('refresh refuses changed executed inputs')
 r.setdefault('prior_validator_sha256',[])
 if old[SELF]!=current[SELF]:r['prior_validator_sha256'].append(old[SELF])
 r['source_hashes']=current;check(cpu,r);path.write_text(json.dumps(r,indent=2)+'\n')
def self_test():
 count=0
 for cpu in (4,5,6,7):
  r=check(cpu)
  for c in r['campaigns']:
   st=c['stage'];text=(ROOT/c['runs'][0]['log']).read_text();line=next(x for x in text.splitlines() if x.startswith('B2_CELL ') or x.startswith('CPU07_PAIR_CELLS '))
   for bad in (text.replace(line+'\n','',1),text+line+'\n',text.replace(line,line+' bad=1',1),text+'%Error: unexpected\n'):
    try:parse(cpu,st,bad)
    except ValueError:count+=1
    else:raise ValueError('parser accepted damaged cells')
  for c in r['campaigns']:
   for row in c['controls']:
    text=(ROOT/row['log']).read_text()
    for bad,code in [(text,0),(text,2),(text+'B2_PASS cells=0 checks=0\n',1),(text+'%Error: unrelated\n',1),(text+'[0] %Fatal: unrelated.sv:1: OTHER\n',1),(text.replace(': '+row['expected_fatal'],': UNRELATED_FAILURE mentioning '+row['expected_fatal']),1)]:
     try:negative(bad,code,row['expected_fatal'])
     except ValueError:count+=1
     else:raise ValueError('negative accepted damaged evidence')
  for mutation in ('top','source','binary','artifact','build_inventory','run_owner'):
   broken=copy.deepcopy(r);c=broken['campaigns'][0]
   if mutation=='top':c['build']['generation'][c['build']['generation'].index('--top-module')+1]='wrong_top'
   elif mutation=='source':c['build']['compiled_sources'].pop()
   elif mutation=='binary':c['build']['binary_sha256']='0'*64
   elif mutation=='artifact':broken['artifact_hashes'].pop(next(iter(broken['artifact_hashes'])))
   elif mutation=='build_inventory':broken['campaigns'].pop()
   else:c['runs'][0]['binary_sha256']='0'*64
   try:check(cpu,broken)
   except (ValueError,KeyError,FileNotFoundError):count+=1
   else:raise ValueError('accepted damaged '+mutation)
  for field in ('source_hashes','cells'):
   broken=copy.deepcopy(r);broken[field].pop(next(iter(broken[field])))
   try:check(cpu,broken)
   except ValueError:count+=1
   else:raise ValueError('archive accepted missing identity')
  broken=copy.deepcopy(r);broken['campaigns'][0]['build']['compiled_sources'].pop()
  try:check(cpu,broken)
  except ValueError:count+=1
  else:raise ValueError('archive accepted missing compiled source')
 print(f'PASS CPU4-7 backlog2 damaged-evidence controls={count}')
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','refresh-validator']);p.add_argument('--cpu',type=int,choices=[4,5,6,7]);p.add_argument('--jobs',type=int,default=2);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='self-test':self_test()
 elif a.cpu is None:p.error('--cpu required')
 elif a.action=='run':run(a.cpu,a.verilator,min(a.jobs,2))
 elif a.action=='refresh-validator':refresh_validator(a.cpu)
 else:check(a.cpu)
