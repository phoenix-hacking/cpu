#!/usr/bin/env python3
"""Execute and independently accept CPU10 reduced actual-source formal proofs."""
from __future__ import annotations
import argparse, copy, datetime, fnmatch, gzip, hashlib, json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
OUT=ROOT/'cores/cpu10/verification/backlog7/formal';BUILD=ROOT/'build/cpu10/backlog7/formal'
RTL='cores/cpu10/rtl/cpu10_backend.sv'
TOOL=ROOT/'.tools/cpu10-formal';PYTHON=TOOL/'bin/python'
INVARIANTS=['bounds','circular-live-prefix','program-age-order','instruction-domain',
 'destination-allocation-policy','issued-reserved-completed-order','completed-identity-and-rob-value',
 'stale-physical-domain','architectural-map-domain','committed-map-uniqueness',
 'committed-ready-and-older-owner','youngest-surviving-map','exclusive-physical-destinations',
 'physical-owner-and-busy','complete-free-owned-partition','free-register-state','inactive-name-frame',
 'captured-source-age','youngest-older-physical-source','protected-source-generation',
 'reserved-request-exists','held-live-owner','held-data-and-class','unique-held-owner',
 'serial-oldest-owner','reserved-integer-zero']
PROPERTIES=['atomic-source-and-stale-capture','release-has-no-protected-use','exact-physical-data-writes',
 'durable-writeback-readiness','held-request-retention','stable-live-identity','precise-committed-values',
 'live-owner-conservation','recovery-survivor-conservation','oldest-operands-ready',
 'drain-rank-nonincreasing','drain-rank-strict-service','round-robin-distance',
 'accepted-prefix-and-result-arbitration','serial-issue-authorization','no-rename-during-recovery']
PROOF_TOOL_REVISION='83320dc12'
MODELS=['step','base']

def read(p):return json.loads(Path(p).read_text())
def write(p,x):Path(p).parent.mkdir(parents=True,exist_ok=True);Path(p).write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def digest(b):return hashlib.sha256(b).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def packed(p,b):Path(p).write_bytes(gzip.compress(b,mtime=0))
def environment():
    site=next((TOOL/'lib').glob('python*/site-packages'))
    return dict(os.environ,PYTHONPATH=str(site)+':'+str(site/'pyosys/share/python3'),PATH=str(TOOL/'bin')+':'+os.environ['PATH'])
def config(name):
    top='cpu10_backlog7_properties';param=' -G BASE=1' if name=='base' else ''
    return {'top':top,'frontend':'read_slang -D SYNTHESIS --top '+top+param+' '+
      ' '.join(['cores/cpu10/rtl/cpu05_pkg.sv','cores/cpu10/rtl/cpu08_pkg.sv',RTL,rel(OUT/'properties.sv')]),
      'clear_output_ports':True,'arbitrary_initial_state':name=='step','initializer_prefix':rel(BUILD/name),
      'passes':'opt; memory_map; opt; wreduce; opt; async2sync; dffunmap; opt_clean; write_smt2 -wires '+rel(BUILD/(name+'.smt2'))}
def selections():return {f'select-{i:02d}.smtc':'always\nassume (= [property_select] #b'+format(i,'06b')+')\n' for i in range(len(INVARIANTS)+len(PROPERTIES))}
def inputs():
    ps={SELF,OUT/'README.md',OUT/'properties.sv',ROOT/RTL,ROOT/'cores/cpu10/rtl/cpu05_pkg.sv',ROOT/'cores/cpu10/rtl/cpu08_pkg.sv'}
    ps|={OUT/(n+'.script.json') for n in MODELS}|{OUT/n for n in selections()}
    return {rel(p):sha(p) for p in sorted(ps)}
def specs():
    return [('reset-base','base','base',2,None)]+[(f'inductive-{i:02d}-{n}','step','step',1,i) for i,n in enumerate(INVARIANTS)]+[(f'consequence-{i:02d}-{n}','step','step',1,len(INVARIANTS)+i) for i,n in enumerate(PROPERTIES)]
SPECS=specs()
def metadata(raw):
    return {'counts':{k:len(re.findall(r'^; yosys-smt2-'+k+r' ',raw,re.M)) for k in ['input','anyseq','assert','assume','cover']},
     'input_widths':{n:int(w) for n,w in re.findall(r'^; yosys-smt2-input (\S+) (\d+)$',raw,re.M)}}
def model_check(row,name):
    cfg=config(name);log=OUT/(name+'-emit.log.gz');archive=OUT/(name+'.smt2.gz')
    raw=gzip.decompress(archive.read_bytes());s=gzip.decompress(log.read_bytes()).decode();cmd=row['command']
    if row['name']!=name or row['exit_code']!=0 or cmd!=[rel(PYTHON),rel(SELF),'worker','--script',rel(OUT/(name+'.script.json'))]:raise ValueError('Wrong source elaboration command')
    if read(OUT/(name+'.script.json'))!=cfg or row['script_sha256']!=sha(OUT/(name+'.script.json')):raise ValueError('Changed elaboration configuration')
    if row['log_sha256']!=sha(log) or row['archive_sha256']!=sha(archive) or row['raw_sha256']!=digest(raw) or row['raw_bytes']!=len(raw):raise ValueError('Changed source model')
    if row['source_hashes']!=inputs():raise ValueError('Changed source compilation inputs')
    if not s.startswith('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+row['script_sha256']+'\n') or 'PYOSYS Yosys 0.71+40 (git sha1 '+PROOF_TOOL_REVISION not in s or 'Creating SMT-LIBv2 representation of module '+cfg['top']+'.' not in s or re.search(r'ERROR:|Traceback',s):raise ValueError('Incomplete actual-source compilation')
    m=metadata(raw.decode())
    if row['metadata']!=m or m['counts']['anyseq']!=0:raise ValueError('Changed symbolic model')
    expected=(1,1 if name=='base' else 2,0)
    if tuple(m['counts'][k] for k in ['assert','assume','cover'])!=expected:raise ValueError('Changed assert/assume/cover inventory')
    if name=='step':
        if m['input_widths']!={'clk_i':1,'property_select':6,'offer':2,'supplied_operation':726,'unit_ready':5,'response':2655,'commit':1,'flush':1,'observed_register':5}:raise ValueError('Safety input freedom changed')
        if raw.decode().splitlines().count('(define-fun |cpu10_backlog7_properties_i| ((state |cpu10_backlog7_properties_s|)) Bool true)')!=1:raise ValueError('Induction initial state not arbitrary')
        before=gzip.decompress((OUT/(name+'-initialized.il.gz')).read_bytes());after=gzip.decompress((OUT/(name+'-arbitrary.il.gz')).read_bytes())
        transformed,n=re.subn(rb'^[ \t]*attribute \\init [^\n]*\n',b'',before,flags=re.M)
        if n==0 or transformed!=after or row['initializer_transform']!={'before_sha256':digest(before),'after_sha256':digest(after),'removed_initializers':n}:raise ValueError('Init transformation changed transition logic')
def command(spec):
    name,model,kind,depth,index=spec
    cmd=[rel(PYTHON),rel(TOOL/'yosys-smtbmc'),'-s','z3','--unroll','--logic','QF_BV','--presat','--noprogress','--timeout','120','-t',str(depth)]
    if kind=='step':cmd+=['--smtc',rel(OUT/f'select-{index:02d}.smtc')]
    return cmd+['--dump-vcd',rel(OUT/(name+'-%.vcd')),rel(BUILD/(model+'.smt2'))]
def identity(model):
    raw=BUILD/(model+'.smt2');archive=OUT/(model+'.smt2.gz')
    if raw.read_bytes()!=gzip.decompress(archive.read_bytes()):raise ValueError('Raw/archive model mismatch')
    return {'path':rel(raw),'sha256':sha(raw),'bytes':raw.stat().st_size,'archive':rel(archive),'archive_sha256':sha(archive)}
def run_check(row,spec):
    name,model,kind,depth,index=spec;log=OUT/(name+'.log');s=log.read_text();archive=OUT/(model+'.smt2.gz');raw=gzip.decompress(archive.read_bytes())
    frozen={'path':rel(BUILD/(model+'.smt2')),'sha256':digest(raw),'bytes':len(raw),'archive':rel(archive),'archive_sha256':sha(archive)}
    if row['name']!=name or row['model']!=model or row['kind']!=kind or row['command']!=command(spec) or row['exit_code']!=0:raise ValueError('Wrong formal invocation/result')
    if row['log_sha256']!=sha(log) or row['input_before']!=frozen or row['input_after']!=frozen or row['source_hashes']!=inputs():raise ValueError('Changed formal inputs/outputs')
    if not s.startswith('COMMAND '+json.dumps(row['command'])+'\nINPUT '+json.dumps(frozen,sort_keys=True)+'\n'):raise ValueError('Solver log not bound to frozen model')
    if 'Solver: z3' not in s or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable',s,re.I) or s.count('Status: PASSED')!=1 or 'Status: FAILED' in s:raise ValueError('Incomplete/vacuous formal result')
    if len(re.findall(r'Checking assertions in step \d+\.\.',s))!=depth:raise ValueError('Wrong proof depth')
def prepare(a):
    OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True)
    for n,s in selections().items():(OUT/n).write_text(s)
    for n in MODELS:write(OUT/(n+'.script.json'),config(n))
    before=inputs();models=[]
    for name in MODELS:
        receipt=OUT/(name+'-model.json')
        if a.resume and receipt.exists() and read(receipt).get('source_hashes')==before:
            row=read(receipt);model_check(row,name);(BUILD/(name+'.smt2')).write_bytes(gzip.decompress((OUT/(name+'.smt2.gz')).read_bytes()));models.append(row);continue
        print('ELABORATE '+name,flush=True);cmd=[rel(PYTHON),rel(SELF),'worker','--script',rel(OUT/(name+'.script.json'))];log=BUILD/(name+'-emit.log')
        with log.open('w') as f:
            f.write('COMMAND '+json.dumps(cmd)+'\nSCRIPT_SHA256 '+sha(OUT/(name+'.script.json'))+'\n');f.flush()
            run=subprocess.run(cmd,cwd=ROOT,env=environment(),stdout=f,stderr=subprocess.STDOUT,timeout=600)
        packed(OUT/(name+'-emit.log.gz'),log.read_bytes())
        if run.returncode:raise ValueError('Source elaboration failed: '+name)
        raw=(BUILD/(name+'.smt2')).read_bytes();archive=OUT/(name+'.smt2.gz');packed(archive,raw)
        row={'name':name,'command':cmd,'exit_code':0,'script_sha256':sha(OUT/(name+'.script.json')),'log_sha256':sha(OUT/(name+'-emit.log.gz')),
          'archive_sha256':sha(archive),'raw_sha256':digest(raw),'raw_bytes':len(raw),'metadata':metadata(raw.decode()),'source_hashes':before}
        if name=='step':
            init=(BUILD/(name+'-initialized.il')).read_bytes();uninit=(BUILD/(name+'-arbitrary.il')).read_bytes();packed(OUT/(name+'-initialized.il.gz'),init);packed(OUT/(name+'-arbitrary.il.gz'),uninit)
            row['initializer_transform']={'before_sha256':digest(init),'after_sha256':digest(uninit),'removed_initializers':len(re.findall(rb'^[ \t]*attribute \\init [^\n]*\n',init,re.M))}
        model_check(row,name);write(receipt,row);models.append(row)
    if inputs()!=before:raise ValueError('Inputs changed during elaboration')
    tools=[TOOL/'yosys-smtbmc',TOOL/'bin/z3',next((TOOL/'lib').glob('python*/site-packages/pyosys/libyosys.so'))]
    write(OUT/'prepared.json',{'models':models,'source_hashes':before,'tool_hashes':{rel(p):sha(p) for p in tools},'tool_versions':{'yosys':'0.71+40 ('+PROOF_TOOL_REVISION+')','z3':subprocess.check_output([str(TOOL/'bin/z3'),'--version'],text=True).strip()}})
    print('PREPARED CPU10 actual-source safety models',flush=True)
def execute_one(a,spec):
    name,model,kind,depth,index=spec;receipt=OUT/(name+'-run.json');before=inputs()
    if a.resume and receipt.exists() and read(receipt).get('source_hashes')==before:
        row=read(receipt);run_check(row,spec);print('REUSE '+name,flush=True);return row
    print('SOLVE '+name,flush=True);cmd=command(spec);log=OUT/(name+'.log');pre=identity(model);started=now()
    for p in OUT.glob(name+'-*.vcd'):p.unlink()
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(pre,sort_keys=True)+'\n');f.flush()
        run=subprocess.run(cmd,cwd=ROOT,env=environment(),stdout=f,stderr=subprocess.STDOUT,timeout=140)
    row={'name':name,'model':model,'kind':kind,'command':cmd,'exit_code':run.returncode,'log_sha256':sha(log),'input_before':pre,'input_after':identity(model),
      'source_hashes':before,'started_utc':started,'finished_utc':now()}
    write(receipt,row);run_check(row,spec)
    if before!=inputs():raise ValueError('Inputs changed during query')
    print('PASS '+name,flush=True);return row
def queries(a):
    if read(OUT/'prepared.json')['source_hashes']!=inputs():raise ValueError('Source proof preparation changed')
    selected=[s for s in SPECS if any(fnmatch.fnmatchcase(s[0],p) for p in a.select.split(','))]
    if not selected:raise ValueError('No queries selected')
    with ThreadPoolExecutor(max_workers=a.jobs) as pool:list(pool.map(lambda s:execute_one(a,s),selected))
def check(data=None,quiet=False):
    raise ValueError('CPU10-G008 remains open: complete nonvacuity and mutation campaign not yet assembled')
def self_test():check()
def worker(a):
    from pyosys import libyosys as y
    cfg=read(ROOT/a.script);print('PYOSYS '+y.yosys_maybe_version(),flush=True);print('FRONTEND '+cfg['frontend'],flush=True)
    d=y.Design();y.run_pass(cfg['frontend'],d)
    for w in d.top_module().wires_.values():
        if w.port_output:w.port_output=False;w.port_id=0
    d.top_module().fixup_ports()
    if cfg['arbitrary_initial_state']:
        y.run_pass('write_rtlil '+cfg['initializer_prefix']+'-initialized.il',d);y.run_pass('setattr -unset init w:*',d);y.run_pass('write_rtlil '+cfg['initializer_prefix']+'-arbitrary.il',d)
    y.run_pass(cfg['passes'],d)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','queries','check','self-test','worker']);p.add_argument('--script');p.add_argument('--resume',action='store_true');p.add_argument('--select',default='*');p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
    if a.action=='prepare':prepare(a)
    elif a.action=='queries':queries(a)
    elif a.action=='worker':worker(a)
    elif a.action=='check':check()
    else:self_test()
