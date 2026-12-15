#!/usr/bin/env python3
"""Complete CPU9's frozen reduced formal campaign with exact certificates."""
from __future__ import annotations
import argparse,copy,fnmatch,gzip,importlib.util,json,re,shutil,subprocess,sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,path);obj=importlib.util.module_from_spec(spec);spec.loader.exec_module(obj);return obj
base=module('cpu09_frozen_formal',ROOT/'tools/cpu09-backlog7-formal.py')
project=module('cpu09_exact_projection',ROOT/'tools/cpu09-backlog7-project.py')
OUT=base.OUT;CERT=OUT/'certificates';BUILD=base.BUILD/'certificates'
read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
GROUPS={15:'held-payload',21:'retained',22:'delivered',23:'architecture',24:'identity',25:'holds',26:'birth'}
Z3_BINARY='.tools/python/bin/z3'
Z3_SHA256='1bfaf5bbe81fd0b7800500ee08eef426aaabe18f8b9c4c4c32adffcd72f86cd5'
Z3_VERSION='Z3 version 4.15.4 - 64 bit'
SCOPE='Actual unchanged CPU9 backend with two circular entries, four architectural names per integer/FP namespace and six allocated lifetimes. Both allocation/retirement lanes, all five FU ports, full64-bit values and identity comparisons. Reset base plus every conjunct of the same invariant and fifteen transition consequences establish reduced inductive safety for arbitrary result/service delays. Sixteen reset-reachable witnesses include existing-younger-map retention, both namespaces, physical-slot reuse, completion holes and stale replies. Separate finite rank and round-robin implications establish eventual drain under stated request/result/retirement fairness. Two actual source mutations fail at independent map/lifetime observers and unchanged-source implications pass. No unbounded token exhaustion, unrestricted geometry, ISA or physical signoff claim.'

def inputs():return base.inputs()|{rel(p):sha(p) for p in [SELF,Path(project.__file__),OUT/'completion-README.md']}
def original_preparation():
    data=read(OUT/'prepared.json')
    if data['source_hashes']!=base.inputs() or [m['name'] for m in data['models']]!=base.MODELS:raise ValueError('Frozen actual-source preparation changed')
    for row,name in zip(data['models'],base.MODELS):base.model_check(row,name)
    for name in base.MUTATIONS:
        if (OUT/(name+'.sv')).read_text()!=base.mutation(name):raise ValueError('Production mutation changed')
    for name,text in base.selections().items():
        if (OUT/name).read_text()!=text:raise ValueError('Original property selector changed')
    source=gzip.decompress((OUT/'reach.smt2.gz').read_bytes()).decode()
    for index in range(len(base.COVERS)):
        if gzip.decompress((OUT/(f'cover-{index:02d}.smt2.gz')).read_bytes()).decode()!=base.project_cover(source,index):raise ValueError('Original cover projection changed source semantics')
    versions=data['tool_versions']
    if versions.get('yosys')!='0.71+40 (83320dc12)' or versions.get('smtbmc_source_revision')!='83320dc12' or 'Yices 2.6.5' not in versions.get('yices',''):raise ValueError('Original formal toolchain changed')
    return data
def inspect_original(row,spec):
    base.run_check(row,spec)
    if row['command'][1]!='.tools/formal/yosys-smtbmc' or row['command'][3]!='yices':raise ValueError('Only the fingerprinted SMT runner and Yices binary are accepted; other attempts remain unqualified')
def names():
    out=['arithmetic']+[f'bound-{i}' for i in range(6)]
    out+=['normalized-'+s[0] for s in base.SPECS if s[1]=='step']
    for group in project.TARGETS:out += [f'partition-{group}-{i:03d}' for i in range(len(project.leaves(group)))]+['equivalence-'+group]
    out += ['retry-'+s[0] for s in base.SPECS]
    return out
def definition(name):
    if name=='arithmetic':return ('algebra',None,None)
    if name.startswith('bound-') and name[6:].isdigit() and 0<=int(name[6:])<6:return ('bound',int(name[6:]),None)
    for prefix in ['normalized-','retry-']:
        if name.startswith(prefix):
            spec=next(s for s in base.SPECS if s[0]==name[len(prefix):])
            if prefix=='normalized-' and spec[1]!='step':raise ValueError('Only the inductive model may use normalization')
            return ('normalized' if prefix=='normalized-' else 'retry',spec,None)
    for group in project.TARGETS:
        if name=='equivalence-'+group:return ('equivalence',group,None)
        if name.startswith('partition-'+group+'-'):
            index=int(name[len('partition-'+group+'-'):])
            if not 0<=index<len(project.leaves(group)):raise ValueError('Unknown partition member')
            return ('partition',group,index)
    raise ValueError('Unknown certificate query')
def model(name):
    kind,item,index=definition(name)
    if kind=='algebra':return project.algebra()
    if kind=='bound':return project.bound(item)
    if kind=='normalized':return project.normalized()
    if kind in ['partition','equivalence']:return project.partition(item,index)
    return gzip.decompress((OUT/(item[1]+'.smt2.gz')).read_bytes()).decode()
def command(name,python,smtbmc):
    kind,item,index=definition(name)
    if kind=='algebra':return ['.tools/formal/bin/yices-smt2',rel(BUILD/(name+'.smt2'))]
    solver='z3' if kind in ['partition','normalized'] else 'yices'
    cmd=[python,smtbmc,'-s',solver,'--unroll']
    if solver=='z3':cmd+=['--logic','QF_BV']
    cmd+=['--presat','--noprogress','--timeout','600']
    if kind=='retry':
        if item[2]=='cover':cmd+=['-c']
        cmd+=['-t',str(item[3])]
        if item[2]=='step':cmd+=['--smtc',rel(OUT/f'select-{item[4]:02d}.smtc')]
        if item[2] in ['cover','negative']:cmd+=['--dump-vcd',rel(CERT/(name+'-%.vcd'))]
    else:
        cmd+=['-t','1']
        if kind=='normalized':cmd+=['--smtc',rel(OUT/f'select-{item[4]:02d}.smtc')]
    return cmd+[rel(BUILD/(name+'.smt2'))]
def identity(name):
    path=BUILD/(name+'.smt2');archive=CERT/(name+'.smt2.gz');raw=gzip.decompress(archive.read_bytes())
    if raw.decode()!=model(name):raise ValueError('Projection changed frozen transition, premises or required predicate')
    return {'path':rel(path),'archive':rel(archive),'sha256':digest(raw),'bytes':len(raw),'archive_sha256':sha(archive)}
def observation(name):
    expected=identity(name);p=ROOT/expected['path'];stat=p.stat()
    if sha(p)!=expected['sha256'] or stat.st_size!=expected['bytes']:raise ValueError('Solver did not consume exact archived certificate model')
    return expected|{'mtime_ns':stat.st_mtime_ns,'ctime_ns':stat.st_ctime_ns,'observed_utc':base.now()}
def inspect_run(row,name):
    kind,item,index=definition(name);cmd=row['command'];log=CERT/(name+'.log');text=log.read_text();expected=identity(name)
    expected_code=1 if kind=='retry' and item[2]=='negative' else 0
    if kind=='algebra':wanted=command(name,'','')
    else:
        if len(cmd)<4 or Path(cmd[0]).name not in ['python','python3'] or cmd[1]!='.tools/formal/yosys-smtbmc':raise ValueError('Wrong certificate tool')
        wanted=command(name,cmd[0],cmd[1])
    if row['name']!=name or row['command']!=wanted or row['exit_code']!=expected_code or row['log_sha256']!=sha(log) or row['source_hashes']!=inputs():raise ValueError('Wrong or stale certificate result')
    if row['tool_hashes']!=expected_tools():raise ValueError('Certificate consumed a different formal toolchain')
    for key in ['before','after']:
        ob=row[key]
        if {k:ob[k] for k in expected}!=expected or not isinstance(ob['mtime_ns'],int) or not isinstance(ob['ctime_ns'],int):raise ValueError('Missing exact model-consumption observation')
    if any(row['before'][k]!=row['after'][k] for k in expected.keys()|{'mtime_ns','ctime_ns'}) or row['before']['observed_utc']>row['after']['observed_utc']:raise ValueError('Model changed during certificate query')
    if not text.startswith('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(expected,sort_keys=True)+'\n'):raise ValueError('Certificate command/input log binding changed')
    if re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable|unknown',text,re.I):raise ValueError('Incomplete or vacuous certificate')
    body=text.splitlines()[2:]
    if kind=='algebra':
        if body!=['unsat']:raise ValueError('Missing signed/unsigned32-bit arithmetic theorem')
    else:
        negative=kind=='retry' and item[2]=='negative';cover=kind=='retry' and item[2]=='cover'
        if 'Solver: '+cmd[3] not in text or text.count('Status: '+('FAILED' if negative else 'PASSED'))!=1:raise ValueError('Certificate has no expected semantic solver result')
        if negative and ('BMC failed!' not in text or 'Assert failed in cpu09_backlog7_reach' not in text):raise ValueError('Wrong negative checker')
        if not negative and 'Status: FAILED' in text:raise ValueError('Failed certificate')
        if not negative and not cover:
            depth=item[3] if kind=='retry' else 1
            if len(re.findall(r'Checking assertions in step \d+\.\.',text))!=depth:raise ValueError('Wrong proof depth')
        ws=sorted(CERT.glob(name+'-*.vcd')) if negative or cover else []
        if row['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Changed certificate witness')
        if cover and (text.count('Reached cover statement in step')!=1 or not any(base.witness_mask(p)&(1<<item[4]) for p in ws)):raise ValueError('Missing selected source witness')
        if negative and (len(ws)!=1 or base.witness_mask(ws[0],'detected')!=1):raise ValueError('Missing actual defect witness')
    return row
def execute(name,resume=False):
    receipt=CERT/(name+'-run.json')
    if resume and receipt.exists():
        try:inspect_run(read(receipt),name);print('REUSE '+name,flush=True);return
        except (ValueError,KeyError,TypeError,IndexError):pass
    raw=model(name).encode();base.packed(CERT/(name+'.smt2.gz'),raw);(BUILD/(name+'.smt2')).write_bytes(raw)
    before=observation(name);sources=inputs();toolchain=tools_used();cmd=command(name,sys.executable,'.tools/formal/yosys-smtbmc');log=CERT/(name+'.log')
    if toolchain!=expected_tools():raise ValueError('Frozen compilation and certificate toolchains differ')
    env=base.environment()
    for binary,path in [('yices-smt2','.tools/formal/bin/yices-smt2'),('z3',Z3_BINARY)]:
        if Path(shutil.which(binary,path=env['PATH']) or '').resolve()!=(ROOT/path).resolve():raise ValueError('Solver executable resolution differs from hashed binary')
    for p in CERT.glob(name+'-*.vcd'):p.unlink()
    print('SOLVE '+name,flush=True)
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(identity(name),sort_keys=True)+'\n');f.flush()
        run=subprocess.run(cmd,cwd=ROOT,env=env,stdout=f,stderr=subprocess.STDOUT,timeout=630)
    row={'name':name,'command':cmd,'exit_code':run.returncode,'before':before,'after':observation(name),'source_hashes':sources,'tool_hashes':toolchain,'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in sorted(CERT.glob(name+'-*.vcd'))}}
    write(receipt,row);inspect_run(row,name)
    if sources!=inputs() or toolchain!=tools_used():raise ValueError('Sources or tools changed during certificate execution')
    print('PASS '+name,flush=True)
def queries(args):
    original_preparation();CERT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
    selected=[n for n in names() if any(fnmatch.fnmatchcase(n,p) for p in args.select.split(','))]
    if not selected:raise ValueError('No selected certificate')
    def one(name):
        try:execute(name,args.resume)
        except Exception as error:print('QUERY_ERROR '+name+' '+repr(error),flush=True)
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:list(pool.map(one,selected))
    for name in selected:inspect_run(read(CERT/(name+'-run.json')),name)
def partition_names(group):return [f'partition-{group}-{i:03d}' for i in range(len(project.leaves(group)))]+['equivalence-'+group]
def choose_obligations():
    out={}
    for spec in base.SPECS:
        name=spec[0]
        try:inspect_original(read(OUT/(name+'-run.json')),spec);out[name]={'method':'original','queries':[name]};continue
        except (ValueError,KeyError,TypeError,IndexError,FileNotFoundError):pass
        choices=[('normalized',['normalized-'+name])] if spec[1]=='step' else []
        if spec[1]=='step' and spec[4] in GROUPS:choices.append(('partition',partition_names(GROUPS[spec[4]])))
        choices.append(('retry',['retry-'+name]))
        for method,qs in choices:
            try:
                for q in qs:inspect_run(read(CERT/(q+'-run.json')),q)
            except (ValueError,KeyError,TypeError,IndexError,FileNotFoundError):continue
            out[name]={'method':method,'queries':qs};break
        if name not in out:raise ValueError('Unproved original obligation: '+name)
    return out
def required_queries(obligations):
    qs={q for row in obligations.values() if row['method']!='original' for q in row['queries']}
    if any(row['method'] in ['normalized','partition'] for row in obligations.values()):qs|={'arithmetic',*[f'bound-{i}' for i in range(6)]}
    return sorted(qs)
def cells(obligations):return base.cells()|{'certificate/'+n:1 for n in required_queries(obligations)}
def tools_used():
    paths=['.tools/formal/yosys-smtbmc','.tools/formal/pyosys/libyosys.so','.tools/formal/pyosys/share/python3/smtio.py','.tools/formal/bin/yices-smt2',Z3_BINARY]
    return {p:sha(ROOT/p) for p in paths}
def expected_tools():return read(OUT/'prepared.json')['tool_hashes']|{Z3_BINARY:Z3_SHA256}
def check(data=None,quiet=False):
    d=read(OUT/'results.json') if data is None else data
    if d['cpu']!=9 or d['status']!='pass' or d['requirements_closed']!=['CPU09-G008'] or d['source_hashes']!=inputs() or d['scope']!=SCOPE:raise ValueError('Stale or narrowed formal closure')
    if d['original_preparation']!=original_preparation():raise ValueError('Changed original formal compilation')
    obligations=d['obligations']
    if set(obligations)!={s[0] for s in base.SPECS}:raise ValueError('Missing original obligation')
    for spec in base.SPECS:
        row=obligations[spec[0]];method=row['method'];qs=row['queries']
        if method=='original':expected=[spec[0]]
        elif method=='retry':expected=['retry-'+spec[0]]
        elif method=='normalized' and spec[1]=='step':expected=['normalized-'+spec[0]]
        elif method=='partition' and spec[1]=='step' and spec[4] in GROUPS:expected=partition_names(GROUPS[spec[4]])
        else:raise ValueError('Unsupported or circular obligation proof route')
        if qs!=expected:raise ValueError('Incomplete exact predicate partition or wrong obligation')
    originals=[s for s in base.SPECS if obligations[s[0]]['method']=='original'];qs=required_queries(obligations)
    if [r['name'] for r in d['original_runs']]!=[s[0] for s in originals] or [r['name'] for r in d['runs']]!=qs:raise ValueError('Incomplete accepted proof inventory')
    for row,spec in zip(d['original_runs'],originals):inspect_original(row,spec)
    for row,name in zip(d['runs'],qs):inspect_run(row,name)
    if d['cells']!=cells(obligations) or d['defined']!=len(cells(obligations)) or d['unhit']:raise ValueError('Missing proof coverage cell')
    if d['tool_hashes']!=expected_tools():raise ValueError('Missing actual tool fingerprints')
    if d['tool_versions']!={'yosys':'0.71+40 (83320dc12)','smtbmc_source_revision':'83320dc12','yices':'2.6.5','z3':Z3_VERSION}:raise ValueError('Changed proof toolchain')
    if not quiet:print('PASS CPU09-G008: all57 original obligations; '+str(len(originals))+' frozen accepted queries + '+str(len(qs))+' exact certificates; arbitrary initial-state induction and explicit fair-service progress')
    return d
def finish():
    obligations=choose_obligations();qs=required_queries(obligations)
    if subprocess.check_output([str(ROOT/Z3_BINARY),'--version'],text=True).strip()!=Z3_VERSION:raise ValueError('Unexpected Z3 binary version')
    d={'schema_version':2,'cpu':9,'status':'pass','requirements_closed':['CPU09-G008'],'scope':SCOPE,'source_hashes':inputs(),'original_preparation':original_preparation(),'obligations':obligations,'original_runs':[read(OUT/(s[0]+'-run.json')) for s in base.SPECS if obligations[s[0]]['method']=='original'],'runs':[read(CERT/(n+'-run.json')) for n in qs],'cells':cells(obligations),'defined':len(cells(obligations)),'unhit':[],'tool_hashes':tools_used(),'tool_versions':{'yosys':'0.71+40 (83320dc12)','smtbmc_source_revision':'83320dc12','yices':'2.6.5','z3':Z3_VERSION}}
    check(d);write(OUT/'results.json',d)
    row=copy.deepcopy(next(x for x in read(ROOT/'cores/cpu09/verification/requirements.json')['requirements'] if x['id']=='CPU09-G008'));cs=sorted(d['cells']);path=rel(OUT/'results.json')
    row.update(status='checked',open=[],inapplicability_reason=None,evidence=[{'kind':'formal','path':path,'detail':SCOPE}],interaction_evidence=[{'interaction':x,'path':path,'required_cells':cs,'hit_cells':cs} for x in row['required_interactions']]);write(OUT/'proposed-rows.json',[row])
def self_test():
    d=check(quiet=True);count=0
    for key,value in [('status','open'),('scope','narrowed'),('source_hashes',{}),('original_preparation',{}),('obligations',{}),('original_runs',[]),('runs',[]),('cells',{}),('defined',0),('unhit',['missing']),('tool_hashes',{})]:
        b=copy.deepcopy(d);b[key]=value
        try:check(b,quiet=True)
        except (ValueError,KeyError,TypeError,IndexError,StopIteration):count+=1
        else:raise ValueError('Damaged formal closure accepted')
    for row in d['runs']:
        for key,value in [('exit_code',99),('command',[]),('log_sha256','0'*64),('source_hashes',{})]:
            b=copy.deepcopy(row);b[key]=value
            try:inspect_run(b,row['name'])
            except (ValueError,KeyError,TypeError,IndexError):count+=1
            else:raise ValueError('Damaged certificate accepted')
    print('PASS CPU09 completion damaged-record controls='+str(count))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['queries','finish','check','self-test']);p.add_argument('--select',default='*');p.add_argument('--resume',action='store_true');p.add_argument('--jobs',type=int,default=2);a=p.parse_args()
    if a.action=='queries':queries(a)
    elif a.action=='finish':finish()
    elif a.action=='check':check()
    else:self_test()
