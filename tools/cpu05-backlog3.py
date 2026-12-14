#!/usr/bin/env python3
"""Execute and validate CPU5 FP-state and privilege interaction evidence."""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
from itertools import product
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'cores/cpu05/verification/backlog3'
SELF = 'tools/cpu05-backlog3.py'
TOP = 'cpu05_backlog3_core_tb'
BENCH = 'cores/cpu05/verification/backlog3/' + TOP + '.sv'
RTL = ['cores/cpu05/' + name for name in (ROOT/'cores/cpu05/rtl.f').read_text().splitlines()]
SOURCES = RTL + ['cores/cpu05/tb/cpu05_ref_pkg.sv', 'cores/cpu05/tb/cpu05_program_pkg.sv', BENCH]
RUNS = [('delay0', ['+SEED=1', '+MAX_DELAY=0']), ('delay17', ['+SEED=42', '+MAX_DELAY=17'])]
NEGATIVE = [('fp_flags', '+CORRUPT_FP'), ('privilege', '+CORRUPT_PRIVILEGE')]
NEGATIVE_FATAL = {
    'fp_flags': 'CPU05_B3_CORE_MODEL FP pc=',
    'privilege': 'CPU05_B3_CORE_MODEL identity/order',
}


def module(name, file):
    spec = importlib.util.spec_from_file_location(name, ROOT/file)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


small = module('cpu05_b3_build', 'tools/cpu04-07-backlog.py')


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path):
    return path.relative_to(ROOT).as_posix()


def inputs():
    names = set(SOURCES + [SELF, 'tools/cpu04-07-backlog.py', 'cores/cpu05/rtl.f',
                          'cores/cpu05/verification/backlog3/README.md'])
    names.update(relative(p) for p in (ROOT/'cores/cpu05/verification/vectors/fp').iterdir() if p.is_file())
    return {name: sha(ROOT/name) for name in sorted(names)}


def expected_cells():
    out = {'fp_state/'+'/'.join(map(str, c)) for c in product(range(4),range(8),range(3),range(2))}
    out |= {'privilege/'+'/'.join(map(str,c)) for c in product((0,1,3),range(2),range(7),range(2),range(2))}
    out |= {'interrupt/'+'/'.join(map(str,c)) for c in product((0,1,3),range(2),range(6),range(2),range(2))}
    return out


def parse(text):
    if re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)',text,re.M):
        raise ValueError('positive run contains an error')
    cells = {}
    for line in text.splitlines():
        if not line.startswith('B3_CELL'): continue
        m = re.fullmatch(r'B3_CELL group=(fp_state|privilege|interrupt) key=([0-9/]+)',line)
        if not m: raise ValueError('malformed observed cell')
        key = m[1]+'/'+m[2]
        if key in cells or key not in expected_cells(): raise ValueError('duplicate/unexpected observed cell')
        cells[key]=1
    if set(cells)!=expected_cells(): raise ValueError(f'incomplete observed matrix {len(cells)}/504')
    finish = re.findall(r'^CPU05_B3_CORE_PASS cases=504 retirements=([0-9]+) bus_checks=([0-9]+)$',text,re.M)
    if len(finish)!=1 or int(finish[0][0])<10000 or int(finish[0][1])<10000:
        raise ValueError('missing final checks or insufficient actual retirement/bus work')
    if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:
        raise ValueError('missing unique normal termination')
    return cells


def build(verilator,jobs):
    receipt=OUT/'build.json'
    current={name:sha(ROOT/name) for name in SOURCES}
    if receipt.is_file():
        saved=json.loads(receipt.read_text()); binary=Path(saved['generation'][saved['generation'].index('--Mdir')+1])/'sim'
        if (saved.get('source_hashes')==current and binary.is_file() and sha(binary)==saved['binary_sha256']
            and all((ROOT/saved[k]).is_file() and sha(ROOT/saved[k])==saved[k+'_sha256'] for k in ('build_log','link_log'))):
            return binary,saved
    binary,record=small.build(5,'backlog3-core',SOURCES,TOP,verilator,jobs,OUT)
    record['source_hashes']=current
    record['verilator_version']=subprocess.check_output([verilator,'--version'],text=True).strip()
    receipt.write_text(json.dumps(record,indent=2)+'\n')
    return binary,record


def run(verilator,jobs):
    OUT.mkdir(parents=True,exist_ok=True)
    before=inputs();binary,built=build(verilator,jobs);runs=[];cells={}
    for name,args in RUNS:
        log=OUT/(name+'.log');command=[str(binary),*args]
        code=small.execute(command,log,timeout=1800)
        if code: raise ValueError(f'positive simulation {name} failed: {log.read_text()[-3500:]}')
        observed=parse(log.read_text());cells.update({name+'/'+k:v for k,v in observed.items()})
        runs.append(dict(name=name,command=command,exit_code=code,binary_sha256=built['binary_sha256'],
                         log=relative(log),log_sha256=sha(log),cells=observed))
        print(f'PASS CPU5 backlog3 {name}: {len(observed)} cells',flush=True)
    controls=[]
    for name,flag in NEGATIVE:
        log=OUT/('negative-'+name+'.log');command=[str(binary),'+SEED=1','+MAX_DELAY=0',flag]
        code=small.execute(command,log,timeout=1800)
        small.exact_rejection(log.read_text(),code,NEGATIVE_FATAL[name])
        controls.append(dict(name=name,command=command,exit_code=code,binary_sha256=built['binary_sha256'],
                             log=relative(log),log_sha256=sha(log),expected_fatal=NEGATIVE_FATAL[name],
                             kind='retirement observation corruption'))
        print(f'PASS CPU5 checker rejection {name}',flush=True)
    if inputs()!=before: raise ValueError('inputs changed during execution')
    record=dict(schema_version=1,cpu=5,status='pass',source_hashes=before,build=built,runs=runs,controls=controls,
                cells=cells,defined=len(cells),unhit=[],verification_closure='not_claimed')
    record['artifact_hashes']=artifacts(record)
    (OUT/'results.json').write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
    check(record)


def artifacts(record):
    names={relative(OUT/'build.json'),record['build']['build_log'],record['build']['link_log']}
    names.update(row['log'] for row in record['runs']+record['controls'])
    return {name:sha(ROOT/name) for name in sorted(names)}


def check(record=None):
    r=json.loads((OUT/'results.json').read_text()) if record is None else record
    if r['schema_version']!=1 or r['cpu']!=5 or r['status']!='pass' or r['source_hashes']!=inputs():
        raise ValueError('stale/incomplete source binding')
    b=r['build'];generation=b['generation'];origin=Path(generation[generation.index('--Mdir')+1]);binary=str(origin/'sim')
    expected=[generation[0],'--cc','--exe','--main','--timing','--assert','-Wall',
              '-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
              '--output-split-cfuncs','500','--output-groups','16','--top-module',TOP,
              *SOURCES,'--Mdir',str(origin),'-o','sim']
    if not origin.is_absolute() or not str(origin).endswith('/build/cpu05/backlog/backlog3-core') or generation!=expected:
        raise ValueError('wrong complete generation command')
    link=b['compilation']
    if link!=['make','-C',str(origin),'-f','V'+TOP+'.mk','-j',link[6],
              'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(link[6])<1:
        raise ValueError('wrong complete link command')
    if b['source_hashes']!={n:sha(ROOT/n) for n in SOURCES} or not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']):
        raise ValueError('wrong build source/binary binding')
    if json.loads((OUT/'build.json').read_text())!=b: raise ValueError('changed build receipt')
    for key in ('build_log','link_log'):
        suffix='build' if key=='build_log' else 'link'
        if b[key]!=relative(OUT/f'backlog3-core-{suffix}.log') or sha(ROOT/b[key])!=b[key+'_sha256']:
            raise ValueError('changed build log')
    if r['artifact_hashes']!=artifacts(r): raise ValueError('changed archive artifacts')
    if [x['name'] for x in r['runs']]!=[x[0] for x in RUNS] or [x['name'] for x in r['controls']]!=[x[0] for x in NEGATIVE]:
        raise ValueError('wrong run inventory')
    cells={}
    for row,(name,args) in zip(r['runs'],RUNS):
        log=OUT/(name+'.log')
        if row['command']!=[binary,*args] or row['exit_code']!=0 or row['binary_sha256']!=b['binary_sha256'] or row['log']!=relative(log) or row['log_sha256']!=sha(log):
            raise ValueError('positive provenance mismatch')
        observed=parse(log.read_text())
        if row['cells']!=observed: raise ValueError('invented measured cells')
        cells.update({name+'/'+k:v for k,v in observed.items()})
    for row,(name,flag) in zip(r['controls'],NEGATIVE):
        log=OUT/('negative-'+name+'.log')
        if (row['command']!=[binary,'+SEED=1','+MAX_DELAY=0',flag] or row['binary_sha256']!=b['binary_sha256']
            or row['log']!=relative(log) or row['log_sha256']!=sha(log) or row['expected_fatal']!=NEGATIVE_FATAL[name]
            or row['kind']!='retirement observation corruption'):
            raise ValueError('negative provenance mismatch')
        small.exact_rejection(log.read_text(),row['exit_code'],row['expected_fatal'])
    if r['cells']!=cells or r['defined']!=1008 or r['unhit']!=[]: raise ValueError('wrong combined measured coverage')
    print('PASS CPU5 backlog3 archive: 1008 independently checked full-core cells, 2 exact rejections')
    return r


def self_test():
    original=check();count=0
    def reject(value):
        nonlocal count
        try: check(value)
        except (ValueError,KeyError,IndexError,TypeError): count+=1;return
        raise ValueError('damaged evidence was accepted')
    for field in ('status','source_hashes','cells','defined','unhit','artifact_hashes','runs','controls'):
        r=copy.deepcopy(original);r[field]=None;reject(r)
    r=copy.deepcopy(original);r['runs'][0]['cells'].pop(next(iter(r['runs'][0]['cells'])));reject(r)
    r=copy.deepcopy(original);r['runs'][0]['binary_sha256']='0'*64;reject(r)
    r=copy.deepcopy(original);r['controls'][0]['exit_code']=0;reject(r)
    r=copy.deepcopy(original);r['controls'][0]['command'][-1]='+UNRELATED';reject(r)
    r=copy.deepcopy(original);r['controls'][0]['expected_fatal']='unrelated';reject(r)
    r=copy.deepcopy(original);r['build']['generation'].remove('--assert');reject(r)
    text=(ROOT/original['runs'][0]['log']).read_text()
    marker=next(line for line in text.splitlines() if line.startswith('B3_CELL'))
    for bad in (text.replace(marker+'\n','',1),text+marker+'\n',text.replace('B3_CELL group=fp_state','B3_CELL group=unobserved',1),
                text+'%Fatal: unrelated\n',text.replace('CPU05_B3_CORE_PASS','BROKEN_PASS')):
        try:parse(bad)
        except ValueError:count+=1
        else:raise ValueError('damaged raw observations accepted')
    for row in original['controls']:
        expected=NEGATIVE_FATAL[row['name']]
        negative=(ROOT/row['log']).read_text()
        damaged=negative.replace(expected,'CPU05_B3_CORE_MODEL UNRELATED_CHECKER_FAILURE',1)
        if damaged==negative:raise ValueError('negative diagnostic mutation did not apply')
        try:small.exact_rejection(damaged,row['exit_code'],expected)
        except ValueError:count+=1
        else:raise ValueError('unrelated checker diagnostic accepted')
    print(f'PASS CPU5 backlog3 damaged-evidence controls={count}')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test'])
    p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--jobs',type=int,default=1)
    args=p.parse_args()
    try:
        if args.action=='run':run(args.verilator,args.jobs)
        elif args.action=='check':check()
        else:self_test()
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as error:
        raise SystemExit('FAIL CPU5 backlog3: '+str(error)) from error
