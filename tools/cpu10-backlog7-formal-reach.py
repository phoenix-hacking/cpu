#!/usr/bin/env python3
"""Check reset-reachable CPU10 antecedents and actual-RTL defect/repair controls."""
from __future__ import annotations
import argparse,copy,fnmatch,gzip,importlib.util,json,re,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
spec=importlib.util.spec_from_file_location('cpu10_frozen_base',ROOT/'tools/cpu10-backlog7-formal.py');base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT;BUILD=base.BUILD;WIT=OUT/'reachability';read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
COVERS=['dual-allocation','concurrent-integer-versions','concurrent-fp-versions','within-bundle-raw',
 'integer-exhaustion','completion-hole','retire-and-allocate','dual-retirement','source-after-producer-retirement',
 'stale-response-after-physical-reuse','branch-reclaims-younger-destination','commit-and-branch-recovery',
 'fault-after-older-retirement','result-contention','six-owner-drain','release-after-overwriter-commit',
 'younger-branch-preserves-older','fp-exhaustion','held-old-source-value','snapshot-free-reallocate-recover']
KINDS=[1,1,3,2,1,0,0,1,8,0,6,7,5,0,0,1,7,3,8,6]
MUTATIONS={
 'premature-old-value-free':("integer_free_d[int'(queue_d[idx].destination_physical)]=0;", "integer_free_d[int'(queue_d[idx].destination_physical)]=(integer_map_q[queue_d[idx].uop.destination]!=queue_d[idx].destination_physical);"),
 'leaking-recovery-snapshot':("integer_free_d='1;fp_free_d='1;", "integer_free_d=recover?integer_free_q:'1;fp_free_d=recover?fp_free_q:'1;"),
 'partial-owner-token':('queue_d[i].token==result_i[result_port].token','queue_d[i].token[0]==result_i[result_port].token[0]')}
MODELS=['reach',*MUTATIONS]
def mutation(name):
    s=(ROOT/base.RTL).read_text();old,new=MUTATIONS[name]
    if s.count(old)!=1:raise ValueError('Production mutation anchor changed')
    return s.replace(old,new)
def config(name):
    top='cpu10_backlog7_reach';param='' if name=='reach' else ' -G CHECK='+str(list(MUTATIONS).index(name)+1)
    rtl=base.RTL if name=='reach' else rel(WIT/(name+'.sv'))
    return {'top':top,'frontend':'read_slang -D SYNTHESIS --top '+top+param+' '+' '.join(['cores/cpu10/rtl/cpu05_pkg.sv','cores/cpu10/rtl/cpu08_pkg.sv',rtl,rel(OUT/'reach.sv')]),
      'clear_output_ports':True,'arbitrary_initial_state':False,'initializer_prefix':rel(BUILD/name),
      'passes':'opt; memory_map; opt; wreduce; opt; async2sync; dffunmap; opt_clean; write_smt2 -wires '+rel(BUILD/(name+'.smt2'))}
def specs():
    return [(f'cover-{i:02d}-{n}',f'cover-{i:02d}','cover',28,i) for i,n in enumerate(COVERS)]+[(n,n,'negative',28,None) for n in MUTATIONS]+[
      ('repaired-physical-conservation','step','repair',1,14),('repaired-live-old-values','step','repair',1,19),('repaired-completed-identity','step','repair',1,6)]
SPECS=specs()
def schedule(s):
    name,model,kind,depth,index=s
    if kind=='repair':return (OUT/f'select-{index:02d}.smtc').read_text()
    pk=KINDS[index] if kind=='cover' else {'premature-old-value-free':1,'leaking-recovery-snapshot':6,'partial-owner-token':0}[name]
    lines=['# Existential input restrictions only; never applied to safety.','always',f'assume (= [program_kind] #b{pk:04b})','assume (= [symbolic_data] #b10100101)']
    if (kind=='cover' and index!=9) or (kind=='negative' and name!='partial-owner-token'):lines+=['assume (= [flush] false)']
    if kind=='cover' and index==14:lines+=['assume (= [offer] #b11)','assume (= [accept_unit] #b11111)','assume (= [complete_unit] #b11111)','assume (= [commit] true)']
    return '\n'.join(lines)+'\n'
def inputs():
    paths={SELF,base.SELF,OUT/'reach.sv',ROOT/base.RTL,ROOT/'cores/cpu10/rtl/cpu05_pkg.sv',ROOT/'cores/cpu10/rtl/cpu08_pkg.sv'}
    paths|={WIT/(n+'.sv') for n in MUTATIONS}|{WIT/(n+'.script.json') for n in MODELS}|{WIT/(s[0]+'.smtc') for s in SPECS}
    return {rel(p):sha(p) for p in sorted(paths)}
def project_cover(raw,index):
    top='cpu10_backlog7_reach';marker='; yosys-smt2-topmod '+top
    if raw.count('; yosys-smt2-wire witness 20')!=1 or raw.count('; yosys-smt2-wire rst 1')!=1 or raw.count(marker)!=1:raise ValueError('Compiled source witness layout changed')
    s=re.sub(r'^; yosys-smt2-cover .+\n','',raw,flags=re.M)
    extra='; yosys-smt2-cover 20 source_witness_'+str(index)+' reset_reachable_source_witness_'+str(index)+'\n'+\
      '(define-fun |'+top+'_c 20| ((state |'+top+'_s|)) Bool (and (|'+top+'_n rst| state) (= ((_ extract '+str(index)+' '+str(index)+') (|'+top+'_n witness| state)) #b1)))\n'
    return s.replace(marker,extra+marker)
def model_check(row,name):
    cfg=config(name);log=WIT/(name+'-emit.log.gz');archive=WIT/(name+'.smt2.gz');raw=gzip.decompress(archive.read_bytes());text=gzip.decompress(log.read_bytes()).decode()
    cmd=[rel(base.PYTHON),rel(base.SELF),'worker','--script',rel(WIT/(name+'.script.json'))]
    if row['name']!=name or row['command']!=cmd or row['exit_code']!=0 or read(WIT/(name+'.script.json'))!=cfg or row['script_sha256']!=sha(WIT/(name+'.script.json')):raise ValueError('Wrong reachable source compilation')
    if row['log_sha256']!=sha(log) or row['archive_sha256']!=sha(archive) or row['raw_sha256']!=digest(raw) or row['raw_bytes']!=len(raw) or row['source_hashes']!=inputs():raise ValueError('Changed reachable source/model/log')
    if not text.startswith('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+row['script_sha256']+'\n') or 'PYOSYS Yosys 0.71+40 (git sha1 '+base.PROOF_TOOL_REVISION not in text or 'Creating SMT-LIBv2 representation of module '+cfg['top']+'.' not in text or re.search(r'ERROR:|Traceback',text):raise ValueError('Incomplete actual-source reach compilation')
    m=base.metadata(raw.decode());expected=(0,2,20) if name=='reach' else (1,2,0)
    if row['metadata']!=m or m['counts']['anyseq']!=0 or tuple(m['counts'][k] for k in ['assert','assume','cover'])!=expected:raise ValueError('Changed reachable assertion/assumption inventory')
    if m['input_widths']!={'clk_i':1,'program_kind':4,'offer':2,'accept_unit':5,'complete_unit':5,'commit':1,'flush':1,'symbolic_data':8}:raise ValueError('Changed external reachability inputs')
def archive(model):return base.OUT/'step.smt2.gz' if model=='step' else WIT/(model+'.smt2.gz')
def identity(model):
    p=BUILD/(model+'.smt2');a=archive(model);raw=gzip.decompress(a.read_bytes())
    if p.read_bytes()!=raw:raise ValueError('Solver raw/model archive mismatch')
    return {'path':rel(p),'bytes':len(raw),'sha256':digest(raw),'archive':rel(a),'archive_sha256':sha(a)}
def command(s):
    name,model,kind,depth,index=s;cmd=[rel(base.PYTHON),rel(base.TOOL/'yosys-smtbmc'),'-s','yices','--unroll','--logic','QF_BV','--presat','--noprogress','--timeout','180']
    if kind=='cover':cmd+=['-c']
    cmd+=['-t',str(depth),'--smtc',rel(WIT/(name+'.smtc'))]
    if kind!='repair':cmd+=['--dump-vcd',rel(WIT/(name+'-%.vcd'))]
    return cmd+[rel(BUILD/(model+'.smt2'))]
def witness_mask(path,signal='witness'):
    scopes=[];ids=set();mask=0
    for line in Path(path).read_text().splitlines():
        t=line.split()
        if len(t)>2 and t[0]=='$scope':scopes.append(t[2])
        elif t and t[0]=='$upscope':scopes.pop()
        elif len(t)>4 and t[0]=='$var' and t[4]==signal and scopes==['cpu10_backlog7_reach']:ids.add(t[3])
        elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:mask|=int(t[0][1:],2)
    return mask
def run_check(row,s):
    name,model,kind,depth,index=s;log=WIT/(name+'.log');text=log.read_text();raw=gzip.decompress(archive(model).read_bytes())
    frozen={'path':rel(BUILD/(model+'.smt2')),'bytes':len(raw),'sha256':digest(raw),'archive':rel(archive(model)),'archive_sha256':sha(archive(model))}
    if row['name']!=name or row['model']!=model or row['kind']!=kind or row['command']!=command(s) or row['exit_code']!=(1 if kind=='negative' else 0):raise ValueError('Wrong reachability invocation/result')
    if row['source_hashes']!=inputs() or row['log_sha256']!=sha(log) or row['input_before']!=frozen or row['input_after']!=frozen:raise ValueError('Changed reachable evidence input/output')
    if not text.startswith('COMMAND '+json.dumps(command(s))+'\nINPUT '+json.dumps(frozen,sort_keys=True)+'\n'):raise ValueError('Unbound reachability solver log')
    if 'Solver: yices' not in text or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable',text,re.I):raise ValueError('Incomplete or vacuous reachable query')
    if kind=='negative':
        if text.count('Status: FAILED')!=1 or 'BMC failed!' not in text or 'Assert failed in cpu10_backlog7_reach' not in text:raise ValueError('Missing actual-RTL counterexample')
    elif text.count('Status: PASSED')!=1 or 'Status: FAILED' in text:raise ValueError('Unproved reachable/repair obligation')
    ws=sorted(WIT.glob(name+'-*.vcd')) if kind!='repair' else []
    if row['witness_hashes']!={rel(p):sha(p) for p in ws}:raise ValueError('Witness archive changed')
    if kind=='cover' and (text.count('Reached cover statement in step')!=1 or not any(witness_mask(p)&(1<<index) for p in ws)):raise ValueError('Missing named source witness')
    if kind=='negative' and (len(ws)!=1 or witness_mask(ws[0],'detected')!=1):raise ValueError('Missing semantic defect witness')
    if kind=='repair' and len(re.findall(r'Checking assertions in step \d+\.\.',text))!=1:raise ValueError('Wrong repaired induction query')
    if 'Yices 2.6.5' not in row.get('solver_version',''):raise ValueError('Wrong reachable solver')
def prepare(a):
    WIT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
    for n in MUTATIONS:(WIT/(n+'.sv')).write_text(mutation(n))
    for n in MODELS:write(WIT/(n+'.script.json'),config(n))
    for s in SPECS:(WIT/(s[0]+'.smtc')).write_text(schedule(s))
    before=inputs();rows=[]
    for name in MODELS:
        receipt=WIT/(name+'-model.json')
        if a.resume and receipt.exists() and read(receipt).get('source_hashes')==before:
            row=read(receipt);model_check(row,name);(BUILD/(name+'.smt2')).write_bytes(gzip.decompress((WIT/(name+'.smt2.gz')).read_bytes()));rows.append(row);continue
        print('ELABORATE '+name,flush=True);cmd=[rel(base.PYTHON),rel(base.SELF),'worker','--script',rel(WIT/(name+'.script.json'))];log=BUILD/(name+'-emit.log')
        with log.open('w') as f:
            f.write('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+sha(WIT/(name+'.script.json'))+'\n');f.flush()
            run=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=600)
        base.packed(WIT/(name+'-emit.log.gz'),log.read_bytes())
        if run.returncode:raise ValueError('Reachability elaboration failed: '+name)
        raw=(BUILD/(name+'.smt2')).read_bytes();base.packed(WIT/(name+'.smt2.gz'),raw)
        row={'name':name,'command':cmd,'exit_code':0,'script_sha256':sha(WIT/(name+'.script.json')),'source_hashes':before,'log_sha256':sha(WIT/(name+'-emit.log.gz')),
          'raw_bytes':len(raw),'raw_sha256':digest(raw),'archive_sha256':sha(WIT/(name+'.smt2.gz')),'metadata':base.metadata(raw.decode())}
        model_check(row,name);write(receipt,row);rows.append(row)
    original=gzip.decompress((WIT/'reach.smt2.gz').read_bytes()).decode()
    for i in range(len(COVERS)):
        raw=project_cover(original,i).encode();base.packed(WIT/(f'cover-{i:02d}.smt2.gz'),raw);(BUILD/(f'cover-{i:02d}.smt2')).write_bytes(raw)
    if before!=inputs():raise ValueError('Reachability sources changed during compilation')
    write(WIT/'prepared.json',{'models':rows,'source_hashes':before});print('PREPARED CPU10 reset-reachable production/mutation models',flush=True)
def execute_one(a,s):
    name,model,kind,depth,index=s;receipt=WIT/(name+'-run.json')
    if a.resume and receipt.exists() and read(receipt).get('source_hashes')==inputs():
        row=read(receipt);run_check(row,s);print('REUSE '+name,flush=True);return row
    print('SOLVE '+name,flush=True);cmd=command(s);before=inputs();pre=identity(model);log=WIT/(name+'.log');start=base.now()
    for p in WIT.glob(name+'-*.vcd'):p.unlink()
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(pre,sort_keys=True)+'\n');f.flush()
        run=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=200)
    row={'name':name,'model':model,'kind':kind,'command':cmd,'exit_code':run.returncode,'source_hashes':before,'input_before':pre,'input_after':identity(model),
      'log_sha256':sha(log),'witness_hashes':{rel(p):sha(p) for p in sorted(WIT.glob(name+'-*.vcd'))},'started_utc':start,'finished_utc':base.now(),
      'solver_sha256':sha(base.TOOL/'bin/yices-smt2'),'solver_version':subprocess.check_output([str(base.TOOL/'bin/yices-smt2'),'--version'],text=True).strip()}
    write(receipt,row);run_check(row,s)
    if before!=inputs():raise ValueError('Reachability inputs changed during query')
    print('PASS '+name,flush=True);return row
def check(quiet=False):
    prepared=read(WIT/'prepared.json')
    if prepared['source_hashes']!=inputs() or [m['name'] for m in prepared['models']]!=MODELS:raise ValueError('Incomplete source reachability inventory')
    for n in MUTATIONS:
        if (WIT/(n+'.sv')).read_text()!=mutation(n):raise ValueError('Actual RTL mutation changed')
    for s in SPECS:
        if (WIT/(s[0]+'.smtc')).read_text()!=schedule(s):raise ValueError('Changed input-only cover schedule')
    for row,n in zip(prepared['models'],MODELS):model_check(row,n)
    original=gzip.decompress((WIT/'reach.smt2.gz').read_bytes()).decode()
    for i in range(len(COVERS)):
        if gzip.decompress((WIT/(f'cover-{i:02d}.smt2.gz')).read_bytes()).decode()!=project_cover(original,i):raise ValueError('Cover projection changed production transition')
    rows=[]
    for s in SPECS:
        row=read(WIT/(s[0]+'-run.json'));run_check(row,s);rows.append(row)
    if not quiet:print('PASS CPU10 reset witnesses=20 actual RTL counterexamples=3 repaired implications=3')
    return {'cpu':10,'status':'reachability-pass','requirements_closed':[],'source_hashes':inputs(),'runs':rows}
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','queries','check']);p.add_argument('--select',default='*');p.add_argument('--resume',action='store_true');a=p.parse_args()
    if a.action=='prepare':prepare(a)
    elif a.action=='queries':
        if read(WIT/'prepared.json')['source_hashes']!=inputs():raise ValueError('Reachability preparation changed')
        for s in SPECS:
            if any(fnmatch.fnmatchcase(s[0],pat) for pat in a.select.split(',')):execute_one(a,s)
    else:check()
