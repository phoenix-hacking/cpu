#!/usr/bin/env python3
"""Complete CPU10's frozen actual-source safety queries with Yices certificates.

Solver substitution changes no transition, premise, assertion, or selector.
"""
from __future__ import annotations
import argparse,copy,fnmatch,gzip,importlib.util,json,re,subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
spec=importlib.util.spec_from_file_location('cpu10_frozen_safety',ROOT/'tools/cpu10-backlog7-formal.py')
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT/'solvers';read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
def inputs():return base.inputs()|{rel(SELF):sha(SELF)}
def command(s):
    cmd=base.command(s);cmd[3]='yices';cmd[cmd.index('--timeout')+1]='180'
    cmd[cmd.index('--dump-vcd')+1]=rel(OUT/(s[0]+'-%.vcd'))
    return cmd
def run_check(row,s):
    name,model,kind,depth,index=s;log=OUT/(name+'.log');text=log.read_text();raw=gzip.decompress((base.OUT/(model+'.smt2.gz')).read_bytes())
    expected={'path':rel(base.BUILD/(model+'.smt2')),'sha256':digest(raw),'bytes':len(raw),'archive':rel(base.OUT/(model+'.smt2.gz')),'archive_sha256':sha(base.OUT/(model+'.smt2.gz'))}
    if row.get('name')!=name or row.get('model')!=model or row.get('kind')!=kind or row.get('command')!=command(s) or row.get('exit_code')!=0:raise ValueError('Wrong safety certificate command/result')
    if row.get('source_hashes')!=inputs() or row.get('log_sha256')!=sha(log) or row.get('input_before')!=expected or row.get('input_after')!=expected:raise ValueError('Changed frozen proof/model/receipt')
    if not text.startswith('COMMAND '+json.dumps(command(s))+'\nINPUT '+json.dumps(expected,sort_keys=True)+'\n'):raise ValueError('Unbound safety solver log')
    if 'Solver: yices' not in text or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Assumptions are unsatisfiable',text,re.I) or text.count('Status: PASSED')!=1 or 'Status: FAILED' in text:raise ValueError('Incomplete/vacuous safety proof')
    if len(re.findall(r'Checking assertions in step \d+\.\.',text))!=depth:raise ValueError('Wrong safety proof depth')
    if 'Yices 2.6.5' not in row.get('solver_version','') or not re.fullmatch('[0-9a-f]{64}',row.get('solver_sha256','')):raise ValueError('Unrecorded solver identity')
    return row
def execute_one(a,s):
    OUT.mkdir(parents=True,exist_ok=True);name=s[0];receipt=OUT/(name+'-run.json')
    if a.resume and receipt.exists() and read(receipt).get('source_hashes')==inputs():
        row=read(receipt);run_check(row,s);print('REUSE '+name,flush=True);return row
    print('SOLVE '+name,flush=True);cmd=command(s);before=inputs();identity=base.identity(s[1]);log=OUT/(name+'.log')
    for p in OUT.glob(name+'-*.vcd'):p.unlink()
    start=base.now()
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(identity,sort_keys=True)+'\n');f.flush()
        run=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=200)
    row={'name':name,'model':s[1],'kind':s[2],'command':cmd,'exit_code':run.returncode,'source_hashes':before,
      'input_before':identity,'input_after':base.identity(s[1]),'log_sha256':sha(log),'started_utc':start,'finished_utc':base.now(),
      'solver_sha256':sha(base.TOOL/'bin/yices-smt2'),'solver_version':subprocess.check_output([str(base.TOOL/'bin/yices-smt2'),'--version'],text=True).strip()}
    write(receipt,row);run_check(row,s)
    if inputs()!=before:raise ValueError('Proof source changed during solving')
    print('PASS '+name,flush=True);return row
def prepare_check():
    prepared=read(base.OUT/'prepared.json')
    if prepared['source_hashes']!=base.inputs():raise ValueError('Frozen actual-source preparation changed')
    if [r['name'] for r in prepared['models']]!=base.MODELS:raise ValueError('Incomplete source model inventory')
    for row,n in zip(prepared['models'],base.MODELS):base.model_check(row,n)
def check(quiet=False):
    prepare_check();rows=[]
    for s in base.SPECS:rows.append(run_check(read(OUT/(s[0]+'-run.json')),s))
    if not quiet:print('PASS CPU10 safety: reset + 26 inductive conjuncts + 16 consequences on the frozen production-source model')
    return {'cpu':10,'status':'safety-pass','requirements_closed':[],'runs':rows,'source_hashes':inputs()}
def self_test():
    d=check(True);count=0
    for row,s in zip(d['runs'],base.SPECS):
        for key,value in [('command',[]),('source_hashes',{}),('exit_code',99),('input_before',{}),('log_sha256','0'*64)]:
            b=copy.deepcopy(row);b[key]=value
            try:run_check(b,s)
            except (ValueError,KeyError,TypeError,IndexError):count+=1
            else:raise ValueError('Corrupt safety certificate accepted')
    print('PASS CPU10 safety certificate negative controls='+str(count))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['queries','check','self-test']);p.add_argument('--select',default='*');p.add_argument('--resume',action='store_true');p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
    if a.action=='queries':
        prepare_check();selected=[s for s in base.SPECS if any(fnmatch.fnmatchcase(s[0],pat) for pat in a.select.split(','))]
        if not selected:raise ValueError('No selected safety proofs')
        with ThreadPoolExecutor(max_workers=a.jobs) as pool:list(pool.map(lambda s:execute_one(a,s),selected))
    elif a.action=='check':check()
    else:self_test()
