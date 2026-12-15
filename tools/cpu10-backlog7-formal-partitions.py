#!/usr/bin/env python3
"""Prove exact conjunction partitions of frozen CPU10 source observers.

Only the sole assertion predicate is projected. Original state, transition,
initial predicate and all assumptions remain byte-for-byte identical. Every
partition family includes a proved equivalence to its original source bit.
"""
from __future__ import annotations
import argparse,copy,fnmatch,gzip,hashlib,importlib.util,json,re,subprocess
from functools import lru_cache
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
def module(name,path):
    s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
base=module('cpu10_partition_base',ROOT/'tools/cpu10-backlog7-formal.py')
ast=module('shared_exact_smt_conjunctions',ROOT/'tools/cpu09-backlog7-project.py')
ast.SOURCE=base.OUT/'step.smt2.gz';ast.T='cpu10_backlog7_properties'
OUT=base.OUT/'partitions';BUILD=base.BUILD/'partitions';read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
def inputs():return base.inputs()|{rel(SELF):sha(SELF),'tools/cpu09-backlog7-project.py':sha(ROOT/'tools/cpu09-backlog7-project.py')}
def source_spec(name):
    matches=[s for s in base.SPECS if s[0]==name and s[2]=='step']
    if len(matches)!=1:raise ValueError('Unknown frozen safety source predicate')
    return matches[0]
def target(name):
    index=source_spec(name)[4]
    signal='next_checks' if index<26 else 'consequences';bit=index if index<26 else index-26
    return f'(= ((_ extract {bit} {bit}) {ast.sig(signal)}) #b1)'
def bit_expression(signal,index,width):
    e=ast.functions()[f'|{ast.T}_n {signal}|'][1];bits=[]
    while isinstance(e,tuple) and e[0]=='concat':
        child=e[1];n=ast.width(child)
        if n is None:raise ValueError('Source observer width changed')
        bits.extend([child] if n==1 else [(('_','extract',str(k),str(k)),child) for k in reversed(range(n))]);e=e[2]
    n=ast.width(e)
    if n is None:raise ValueError('Source observer terminal changed')
    bits.extend([e] if n==1 else [(('_','extract',str(k),str(k)),e) for k in reversed(range(n))])
    if len(bits)!=width:raise ValueError('Source observer packed layout changed')
    return bits[width-1-index]
@lru_cache(None)
def leaves(name):
    index=source_spec(name)[4]
    e=bit_expression('next_checks',index,26) if index<26 else bit_expression('consequences',index-26,16)
    return ast.conjuncts(e)
def groups(name):
    parts=leaves(name);index=source_spec(name)[4]
    if index==10 and len(parts)==192:
        spans=[(0,3),(3,6),(6,9),(9,12),(12,96),(96,99),(99,102),(102,105),(105,108),(108,192)]
    elif index==11 and len(parts)==64:
        spans=[(0,1),(1,2),(2,3),(3,4),(4,32),(32,33),(33,34),(34,35),(35,36),(36,64)]
    else:
        size=max(1,(len(parts)+15)//16);spans=[(i,min(i+size,len(parts))) for i in range(0,len(parts),size)]
    if [i for a,b in spans for i in range(a,b)]!=list(range(len(parts))):raise ValueError('Incomplete conjunction partition')
    return spans
def specs(name):return [('equivalence',None)]+[(f'group-{i:02d}',span) for i,span in enumerate(groups(name))]
def projected(name,span):
    parts=leaves(name)
    predicate=ast.eq(ast.And(parts),target(name)) if span is None else ast.And(parts[span[0]:span[1]])
    return ast.replace_assert(ast.source(),predicate).encode(),predicate
def identity(name,spec):
    label,span=spec;raw,predicate=projected(name,span);p=BUILD/name/(label+'.smt2');record=OUT/name/(label+'.projection.json')
    expected={'original_archive':rel(ast.SOURCE),'original_archive_sha256':sha(ast.SOURCE),'original_raw_sha256':digest(gzip.decompress(ast.SOURCE.read_bytes())),
      'source_observer':name,'original_predicate':target(name),'leaf_count':len(leaves(name)),'leaf_span':None if span is None else list(span),
      'assertion_predicate':predicate,'path':rel(p),'bytes':len(raw),'sha256':digest(raw)}
    if read(record)!=expected:raise ValueError('Projection specification differs from exact source conjunction')
    return expected|{'projection':rel(record),'projection_sha256':sha(record)}
def command(name,spec):
    return [rel(base.PYTHON),rel(base.TOOL/'yosys-smtbmc'),'-s','yices','--unroll','--logic','QF_BV','--presat','--noprogress','--timeout','180','-t','1',
      '--dump-vcd',rel(OUT/name/(spec[0]+'-%.vcd')),rel(BUILD/name/(spec[0]+'.smt2'))]
def prepare(name):
    OUT.mkdir(parents=True,exist_ok=True);(OUT/name).mkdir(exist_ok=True);(BUILD/name).mkdir(parents=True,exist_ok=True)
    base.model_check(read(base.OUT/'step-model.json'),'step')
    for label,span in specs(name):
        raw,predicate=projected(name,span);p=BUILD/name/(label+'.smt2');p.write_bytes(raw)
        write(OUT/name/(label+'.projection.json'),{'original_archive':rel(ast.SOURCE),'original_archive_sha256':sha(ast.SOURCE),'original_raw_sha256':digest(gzip.decompress(ast.SOURCE.read_bytes())),
          'source_observer':name,'original_predicate':target(name),'leaf_count':len(leaves(name)),'leaf_span':None if span is None else list(span),
          'assertion_predicate':predicate,'path':rel(p),'bytes':len(raw),'sha256':digest(raw)})
    print('PREPARED '+name+' exact leaves='+str(len(leaves(name)))+' groups='+str(len(groups(name))),flush=True)
def run_check(row,name,spec):
    label,span=spec;log=OUT/name/(label+'.log');text=log.read_text();expected=identity(name,spec)
    if row['name']!=name+'/'+label or row['kind']!='partition' or row['command']!=command(name,spec) or row['exit_code']!=0:raise ValueError('Wrong partition proof command/result')
    if row['source_hashes']!=inputs() or row['input_before']!=expected or row['input_after']!=expected or row['log_sha256']!=sha(log):raise ValueError('Changed partition evidence')
    if not text.startswith('COMMAND '+json.dumps(command(name,spec))+'\nINPUT '+json.dumps(expected,sort_keys=True)+'\n'):raise ValueError('Partition solver log is unbound')
    if 'Solver: yices' not in text or re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Assumptions are unsatisfiable',text,re.I) or text.count('Status: PASSED')!=1 or 'Status: FAILED' in text:raise ValueError('Incomplete/vacuous exact partition proof')
    if len(re.findall(r'Checking assertions in step \d+\.\.',text))!=1:raise ValueError('Wrong partition induction depth')
def execute_one(a,name,spec):
    label,span=spec;receipt=OUT/name/(label+'-run.json')
    if a.resume and receipt.exists() and read(receipt).get('source_hashes')==inputs():
        row=read(receipt);run_check(row,name,spec);print('REUSE '+name+'/'+label,flush=True);return row
    raw,_=projected(name,span);p=BUILD/name/(label+'.smt2')
    if p.read_bytes()!=raw:raise ValueError('Solver input not exact predicate projection')
    before=inputs();pre=identity(name,spec);cmd=command(name,spec);log=OUT/name/(label+'.log');start=base.now();print('SOLVE '+name+'/'+label,flush=True)
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(pre,sort_keys=True)+'\n');f.flush()
        run=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=200)
    if p.read_bytes()!=raw:raise ValueError('Solver projection changed during query')
    row={'name':name+'/'+label,'kind':'partition','command':cmd,'exit_code':run.returncode,'source_hashes':before,
      'input_before':pre,'input_after':identity(name,spec),'log_sha256':sha(log),'started_utc':start,'finished_utc':base.now(),
      'solver_sha256':sha(base.TOOL/'bin/yices-smt2'),'solver_version':subprocess.check_output([str(base.TOOL/'bin/yices-smt2'),'--version'],text=True).strip()}
    write(receipt,row);run_check(row,name,spec)
    if before!=inputs():raise ValueError('Projection sources changed during query')
    print('PASS '+name+'/'+label,flush=True);return row
def check(name,quiet=False):
    base.model_check(read(base.OUT/'step-model.json'),'step');rows=[]
    for s in specs(name):
        row=read(OUT/name/(s[0]+'-run.json'));run_check(row,name,s);rows.append(row)
    if not quiet:print('PASS '+name+': exact observer equivalence and every '+str(len(groups(name)))+' conjunct group')
    return {'name':name,'kind':'exact-partition-family','source_hashes':inputs(),'source_observer':target(name),'leaf_count':len(leaves(name)),
      'groups':[list(x) for x in groups(name)],'runs':rows}
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['prepare','queries','run','check']);p.add_argument('--name',required=True);p.add_argument('--select',default='*');p.add_argument('--resume',action='store_true');a=p.parse_args()
    if a.action in ['prepare','run']:prepare(a.name)
    if a.action in ['queries','run']:
        for s in specs(a.name):
            if fnmatch.fnmatchcase(s[0],a.select):execute_one(a,a.name,s)
    if a.action=='check':check(a.name)
