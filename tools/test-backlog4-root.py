#!/usr/bin/env python3
"""Deliberate damaged-evidence tests for the fourth-batch root checkers."""
from __future__ import annotations
import copy, gzip, hashlib, importlib.util, json, re, tarfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
reg=module('root_b4_reg','tools/cpu01-04-backlog4-regression.py');res=module('root_b4_resource','tools/cpu01-backlog4-resource.py');mat=module('root_b4_matrix','tools/cpu02-backlog4-matrix.py')
count=0
def reject(fn):
    global count
    try:fn()
    except (ValueError,KeyError,IndexError,TypeError):count+=1;return
    raise ValueError('A damaged root verification record was accepted')
def main():
    r=res.check();text=(ROOT/r['runs'][0]['log']).read_text();trace=next(l for l in text.splitlines() if l.startswith('CPU01_RESOURCE_TRACE '));cell=next(l for l in text.splitlines() if l.startswith('CPU01_RESOURCE_CELL '))
    for bad in [text.replace(trace+'\n',''),text+'\n'+trace,text.replace(cell+'\n',''),text+'\n'+cell,text.replace('peak_instructions=1','peak_instructions=0',1),text.replace('peak_bus=1','peak_bus=0',1),text.replace('cases=6','cases=5'),text+'\n%Error: unrelated']:
        reject(lambda:res.parse(bad,0))
    for index in range(2):
        b=copy.deepcopy(r['builds'][index]);b['command']=[x for x in b['command'] if x!='--assert']
        reject(lambda:res.E.validate_build(b,1,'resource-'+str(index),res.files(),res.TOP,res.FLAGS+(['+define+CPU01_RESOURCE_BASELINE'] if index else [])))
    receipt=copy.deepcopy(r['runs'][0]);receipt['command'].append('+UNREQUESTED_OVERRIDE')
    reject(lambda:res.E.validate_run(receipt,r['builds'][0],1,'resource-production',[]))
    with tarfile.open(ROOT/'third_party/accellera/uvm-2020.3.2.tar.gz','r:gz') as archive:
        pinned={}
        for member in archive.getmembers():
            if member.isfile() and '/src/' in member.name:
                name='src/'+member.name.split('/src/',1)[1]
                pinned[name]=hashlib.sha256(archive.extractfile(member).read()).hexdigest()
    if not pinned:raise ValueError('Missing pinned official UVM source inventory')
    for cpu in range(1,5):
        data=json.loads((reg.out(cpu)/'results.json').read_text());reg.check(cpu)
        if data['builds']['uvm']['uvm_source_hashes']!=pinned:raise ValueError('UVM sources differ from pinned official archive')
        for b in data['builds'].values():
            if Path(b['verilator']).name!='verilator' or not isinstance(b['jobs'],int) or b['jobs']<=0 or not re.fullmatch('[a-f0-9]{64}',b['tool_sha256']):raise ValueError('Incomplete exact tool identity')
        for record in data['runs']:
            row=record['contract'];text=reg.raw(record['log'])
            if row['tier']=='uvm':
                if row['fatal']:
                    for bad in [text.replace('['+row['fatal']+']','[UNRELATED]'),text.replace('UVM_FATAL :    1','UVM_FATAL :    0')]:
                        # Report spacing is formatter-specific; only exercise an
                        # actual change, never count a no-op mutation as a check.
                        if bad!=text:reject(lambda:reg.parse(cpu,row,bad,record['exit_code']))
                else:
                    checked=next(l for l in text.splitlines() if f'[CPU{cpu:02d}_CHECKED]' in l)
                    for bad in [text.replace(checked+'\n',''),text+'\n'+checked,re.sub(r'completed_cases=\d+','completed_cases=0',text),text+'\n%Fatal: unexpected']:
                        reject(lambda:reg.parse(cpu,row,bad,record['exit_code']))
            else:
                reject(lambda:reg.parse(cpu,row,text,1))
        b=next(iter(data['builds'].values()));cmd,link,binary=reg.commands(cpu,'fast',b['verilator'],b['uvm_home'],b['jobs'])
        if '--assert' not in cmd or '-Wall' not in cmd or link[-1]!='CXXFLAGS=-std=c++20':raise ValueError('Unexpected canonical build contract')
    mr=mat.check();b=copy.deepcopy(mr['build']);b['command'].append('+define+SKIP_CHECKS')
    reject(lambda:mat.E.validate_build(b,2,'matrix',mat.files(),mat.TOP,mat.FLAGS))
    rr=copy.deepcopy(mr['runs'][1]);rr['arguments']=[]
    reject(lambda:mat.E.validate_run(rr,mr['build'],2,'matrix-reset',['+RESET_FILE='+mat.E.rel(mat.OUT/'reset-witnesses.txt')]))
    print(f'PASS fourth-batch root damaged-evidence controls={count}')
if __name__=='__main__':main()
