#!/usr/bin/env python3
"""Refresh four already-checked CPU1 rows whose old raw artifacts were absent."""
from __future__ import annotations
import argparse
from collections import Counter
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
STAGE=ROOT/'cores/cpu01'
OUT=STAGE/'verification/backlog3/inherited'
SELF='tools/cpu01-backlog3-inherited.py'
sys.path.insert(0,str(ROOT/'tools'))


def module(name,path):
    spec=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m


small=module('cpu01_inherited_build','tools/cpu04-07-backlog.py')
control=module('cpu01_original_control','cores/cpu01/verification/control-matrix.py')
byte=module('cpu01_original_byte','cores/cpu01/verification/byte-memory.py')
reset=module('cpu01_original_reset','cores/cpu01/verification/report-reset-matrix.py')


def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def rel(p):return p.relative_to(ROOT).as_posix()
def fingerprint(x):return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()


def sources(name):
    if name=='reset':return [rel(STAGE/p) for p in (STAGE/'uvm.f').read_text().splitlines()]
    return [rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]+[f'cores/cpu01/tb/cpu01_{"control" if name.startswith("control") else "byte_memory"}_tb.sv']


def inputs():
    names={SELF,'tools/cpu04-07-backlog.py','cores/cpu01/verification/control-matrix.py',
           'cores/cpu01/verification/byte-memory.py','cores/cpu01/verification/report-reset-matrix.py',
           'cores/cpu01/verification/contract.md','cores/cpu01/verification/tests.md',
           'cores/cpu01/rtl.f','cores/cpu01/uvm.f',rel(OUT/'README.md')}
    for n in ('control0','byte','reset'):names.update(sources(n))
    return {n:sha(ROOT/n) for n in sorted(names)}


def top(name):return 'cpu01_uvm_top' if name=='reset' else ('cpu01_control_tb' if name.startswith('control') else 'cpu01_byte_memory_tb')


def generation(name,verilator,uvm,directory):
    common=[verilator,'--cc','--exe','--main','--timing','--assert']
    if name=='reset':
        common+=['--coverage','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD',
                 '+define+UVM_NO_DPI','+incdir+'+str(uvm/'src'),str(uvm/'src/uvm_pkg.sv'),
                 '--output-groups','64','--output-groups-size','33554432']
    else:
        common+=['-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
                 '--output-split-cfuncs','500','--output-groups','16']
        if name.startswith('control'):common+=['-GRESET_PC='+name[-1]]
    return common+['--top-module',top(name),*sources(name),'--Mdir',str(directory),'-o','sim']


def compile(name,verilator,uvm,jobs):
    directory=ROOT/'build/cpu01/backlog3-inherited'/name;directory.mkdir(parents=True,exist_ok=True)
    receipt=OUT/(name+'-build.json');source_hashes={n:sha(ROOT/n) for n in sources(name)}
    deps={p.relative_to(uvm).as_posix():sha(p) for p in sorted((uvm/'src').rglob('*')) if p.is_file()} if name=='reset' else {}
    command=generation(name,verilator,uvm,directory)
    if receipt.exists():
        b=json.loads(receipt.read_text())
        if (b['generation']==command and b['source_hashes']==source_hashes and b['dependencies']==deps
            and (directory/'sim').is_file() and sha(directory/'sim')==b['binary_sha256']
            and all(sha(ROOT/b[k])==b[k+'_sha256'] for k in ('build_log','link_log'))):return directory/'sim',b
    log=OUT/(name+'-build.log');link=OUT/(name+'-link.log')
    if small.execute(command,log):raise ValueError('generation failed: '+log.read_text()[-4000:])
    make=['make','-C',str(directory),'-f','V'+top(name)+'.mk','-j',str(jobs),'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']
    if small.execute(make,link,timeout=1800):raise ValueError('compile failed: '+link.read_text()[-4000:])
    import subprocess
    b=dict(generation=command,compilation=make,source_hashes=source_hashes,dependencies=deps,
           dependencies_sha256=fingerprint(deps),binary_sha256=sha(directory/'sim'),
           build_log=rel(log),build_log_sha256=sha(log),link_log=rel(link),link_log_sha256=sha(link),
           verilator_version=subprocess.check_output([verilator,'--version'],text=True).strip())
    receipt.write_text(json.dumps(b,indent=2,sort_keys=True)+'\n');return directory/'sim',b


def positive(text):
    if re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL).*\[',text,re.M):raise ValueError('error in positive run')
    if len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('missing/duplicate simulator finish')


def parse_control(text,pc):
    positive(text);expected='CPU01_BAD_RESET_PASS' if pc else 'CPU01_CONTROL_PASS jumps=32 branches=12 exceptions=6'
    if [line for line in text.splitlines() if line.startswith('CPU01_')]!=[expected]:raise ValueError('wrong control summary')
    observed=[line for line in text.splitlines() if line.startswith('JUMP ')]
    if sorted(observed)!=([] if pc else sorted(control.inventory())):raise ValueError('incomplete/duplicate jump product')
    return {control.inventory()[line]:1 for line in observed}


def parse_byte(text,code,flag):
    if flag.startswith('+CORRUPT'):
        small.exact_rejection(text,code,'BYTE_RETIRE' if flag=='+CORRUPT_READ' else 'BYTE_NEIGHBOR');return {}
    positive(text)
    if code:raise ValueError('positive byte test failed')
    expected=f'CPU01_BYTE_PASS delay={flag[-1]} reads=260 writes=182 faults=13'
    if re.findall(r'^CPU01_BYTE_PASS.*$',text,re.M)!=[expected]:raise ValueError('wrong byte summary')
    observed=[line for line in text.splitlines() if line.startswith('BYTE_')]
    if sorted(observed)!=sorted(byte.inventory()):raise ValueError('incomplete/duplicate byte product')
    return {byte.inventory()[line]:1 for line in observed}


def parse_reset(text):
    positive(text)
    for label in ('UVM_ERROR','UVM_FATAL'):
        if re.findall(r'^'+label+r'\s*:\s*(\d+)\s*$',text,re.M)!=['0']:raise ValueError('nonzero/missing UVM report')
    if re.findall(r'^UVM_WARNING.*\[([^\]]+)\]',text,re.M) not in ([],['NO_DPI_USED']):
        warnings=re.findall(r'^UVM_WARNING.*\[([^\]]+)\]',text,re.M)
        if any(w not in ('NO_DPI_USED','NO_VISIT_CHECK') for w in warnings):raise ValueError('unexpected UVM warning')
    summary=re.findall(r'^UVM_INFO .*\[CPU01_CHECKED\] completed_cases=(\d+) compared_retirements=(\d+) reset_epochs=(\d+)$',text,re.M)
    if len(summary)!=1 or summary[0][0]!='34' or summary[0][2]!='68' or int(summary[0][1])<4216:raise ValueError('incomplete reset campaign')
    expected={(phase,duration) for phase in reset.PHASES for duration in (1,4)};seen=set();cells={}
    for values in re.findall(r'^UVM_INFO .*\[CPU01_RESET_PHASE\] phase=(\d+) duration=(\d+) pending=(\d+) response_collision=(\d+) request_collision=(\d+) armed_retirements=(\d+)$',text,re.M):
        phase,duration,pending,collision,request,armed=map(int,values)
        if (phase,duration) not in expected or (phase,duration) in seen:raise ValueError('wrong/duplicate reset boundary')
        if (pending,collision,request)!=reset.PHASES[phase][1:] or armed<62:raise ValueError('wrong reset ownership')
        seen.add((phase,duration));cells[f'{reset.PHASES[phase][0]}:reset_cycles={duration}']=1
    if seen!=expected:raise ValueError('missing reset boundary')
    preludes=re.findall(r'^UVM_INFO .*\[CPU01_RESET_PRELUDE\] epoch=(\d+) zero_registers=fffffffe dirty_registers=fffffffe$',text,re.M)
    if sorted(map(int,preludes))!=list(range(1,69)):raise ValueError('missing/duplicate dirty-register epoch')
    if re.findall(r'^UVM_INFO .*\[CPU01_RESET_GPRS\] prefix_epochs=(\d+) zero_checks=(\d+) dirty_checks=(\d+)$',text,re.M)!=[('68','2108','2108')]:raise ValueError('wrong reset register count')
    return cells


def plans():
    return [('control0','control0',[]),('control2','control2',[])]+[
        ('byte',name,[flag]) for name,flag in [('byte-delay0','+DELAY=0'),('byte-delay3','+DELAY=3'),
           ('byte-negative-read','+CORRUPT_READ'),('byte-negative-neighbor','+CORRUPT_NEIGHBOR')]]+[
        ('reset',f'reset-seed{seed}',['+UVM_TESTNAME=cpu01_reset_test','+UVM_NO_RELNOTES',f'+verilator+seed+{seed}']) for seed in (1,42)]


def parse(build,text,code,arguments):
    if build.startswith('control'):
        if code:raise ValueError('control test failed')
        return parse_control(text,int(build[-1]))
    if build=='byte':return parse_byte(text,code,arguments[0])
    if code:raise ValueError('reset test failed')
    return parse_reset(text)


def artifacts(r):
    names=set()
    for name,b in r['builds'].items():names.update((b['build_log'],b['link_log'],rel(OUT/(name+'-build.json'))))
    for row in r['runs']:
        names.add(row['log'])
        if row['coverage']:names.add(row['coverage'])
    return {name:sha(ROOT/name) for name in sorted(names)}


def run(verilator,uvm,jobs,solver):
    OUT.mkdir(parents=True,exist_ok=True);before=inputs();builds={};rows=[];cells={}
    solver_path=Path(shutil.which(str(solver)) or str(solver)).resolve()
    solver_record=dict(path=str(solver_path),sha256=sha(solver_path),
                       version=subprocess.check_output([str(solver_path),'-version'],text=True).strip())
    os.environ['VERILATOR_SOLVER']=str(solver_path)+' --in'
    for name,run_name,args in plans():
        if name not in builds:
            binary,b=compile(name,verilator,uvm,jobs);builds[name]=b
        else:
            b=builds[name];binary=Path(b['generation'][b['generation'].index('--Mdir')+1])/'sim'
        log=OUT/(run_name+'.log');coverage=OUT/(run_name+'.dat') if name=='reset' else None
        command=[str(binary),*args]+(['+verilator+coverage+file+'+str(coverage)] if coverage else [])
        if coverage:coverage.unlink(missing_ok=True)
        code=small.execute(command,log,timeout=300);observed=parse(name,log.read_text(),code,args)
        if coverage and (not coverage.is_file() or coverage.stat().st_size==0):raise ValueError('missing UVM database')
        cells.update({run_name+'/'+k:v for k,v in observed.items()})
        rows.append(dict(build=name,name=run_name,arguments=args,command=command,exit_code=code,
                         log=rel(log),log_sha256=sha(log),cells=observed,binary_sha256=b['binary_sha256'],
                         environment={'VERILATOR_SOLVER':os.environ['VERILATOR_SOLVER']} if name=='reset' else {},
                         coverage=rel(coverage) if coverage else None,coverage_sha256=sha(coverage) if coverage else None))
        print('PASS CPU1 inherited '+run_name,flush=True)
    if inputs()!=before:raise ValueError('sources changed during execution')
    r=dict(schema_version=1,cpu=1,status='pass',source_hashes=before,builds=builds,runs=rows,cells=cells,constraint_solver=solver_record,
           defined=len(cells),unhit=[],newly_closed=0,verification_closure='not_claimed')
    r['artifact_hashes']=artifacts(r);(OUT/'results.json').write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check(r)


def check(r=None):
    if r is None:r=json.loads((OUT/'results.json').read_text())
    if r['status']!='pass' or r['source_hashes']!=inputs() or r['cpu']!=1 or r['newly_closed']!=0:raise ValueError('stale inherited record')
    solver=r['constraint_solver']
    if not Path(solver['path']).is_absolute() or not re.fullmatch('[0-9a-f]{64}',solver['sha256']) or not solver['version'].startswith('Z3 version '):raise ValueError('missing solver provenance')
    if set(r['builds'])!={'control0','control2','byte','reset'}:raise ValueError('wrong build inventory')
    for name,b in r['builds'].items():
        command=b['generation'];directory=Path(command[command.index('--Mdir')+1])
        if not directory.is_absolute() or not str(directory).endswith('/build/cpu01/backlog3-inherited/'+name):raise ValueError('wrong build directory')
        uvm=Path(next((x.removeprefix('+incdir+') for x in command if x.startswith('+incdir+')),'/unused/src')).parent
        if command!=generation(name,command[0],uvm,directory):raise ValueError('wrong compiler configuration')
        link=b['compilation']
        if link!=['make','-C',str(directory),'-f','V'+top(name)+'.mk','-j',link[6],'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(link[6])<1:raise ValueError('wrong link configuration')
        if b['source_hashes']!={n:sha(ROOT/n) for n in sources(name)}:raise ValueError('wrong compiled sources')
        if not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']) or not b['verilator_version'].startswith('Verilator 5.'):raise ValueError('missing binary/tool identity')
        if (name=='reset' and ('src/uvm_pkg.sv' not in b['dependencies'] or len(b['dependencies'])<100)) or (name!='reset' and b['dependencies']):raise ValueError('wrong dependency inventory')
        if fingerprint(b['dependencies'])!=b['dependencies_sha256']:raise ValueError('changed library dependency manifest')
        if json.loads((OUT/(name+'-build.json')).read_text())!=b:raise ValueError('changed build receipt')
        for field in ('build_log','link_log'):
            suffix='build' if field=='build_log' else 'link';path=OUT/(name+'-'+suffix+'.log')
            if b[field]!=rel(path) or sha(path)!=b[field+'_sha256'] or '%Error:' in path.read_text():raise ValueError('wrong build log')
    if [(row['build'],row['name'],row['arguments']) for row in r['runs']]!=plans():raise ValueError('wrong run inventory')
    measured={}
    for row in r['runs']:
        name=row['build'];b=r['builds'][name];directory=Path(b['generation'][b['generation'].index('--Mdir')+1]);log=OUT/(row['name']+'.log')
        if row['log']!=rel(log) or sha(log)!=row['log_sha256'] or row['binary_sha256']!=b['binary_sha256']:raise ValueError('wrong run identity')
        coverage=OUT/(row['name']+'.dat') if name=='reset' else None
        # Historic absolute directories are an execution record; portable
        # validation locates artifacts through their repository-relative names.
        recorded_coverage=Path(row['command'][-1].removeprefix('+verilator+coverage+file+')) if coverage else None
        if coverage and (recorded_coverage.name!=coverage.name or row['coverage']!=rel(coverage) or sha(coverage)!=row['coverage_sha256']):raise ValueError('wrong coverage ownership')
        if not coverage and (row['coverage'] is not None or row['coverage_sha256'] is not None):raise ValueError('unexpected negative coverage')
        expected=[str(directory/'sim'),*row['arguments']]+(['+verilator+coverage+file+'+str(recorded_coverage)] if coverage else [])
        if row['command']!=expected:raise ValueError('wrong execution command')
        if row['environment']!=({'VERILATOR_SOLVER':solver['path']+' --in'} if name=='reset' else {}):raise ValueError('wrong solver configuration')
        observed=parse(name,log.read_text(),row['exit_code'],row['arguments'])
        if observed!=row['cells']:raise ValueError('changed measured cells')
        measured.update({row['name']+'/'+k:v for k,v in observed.items()})
    if measured!=r['cells'] or r['defined']!=620 or len(measured)!=620 or r['unhit']!=[]:raise ValueError('wrong inherited accounting')
    if r['artifact_hashes']!=artifacts(r):raise ValueError('changed inherited artifacts')
    print('PASS CPU1 inherited archive: 620 observed cells, four existing rows refreshed, zero new closures')
    return r


def self_test():
    r=check();count=0
    for field in ('status','source_hashes','builds','runs','cells','defined','unhit','newly_closed','artifact_hashes','constraint_solver'):
        x=copy.deepcopy(r);x[field]=None
        try:check(x)
        except (KeyError,TypeError,ValueError):count+=1
        else:raise ValueError('accepted damaged inherited receipt')
    cases=[('control0',parse_control,0),('byte-delay0',lambda text,arg:parse_byte(text,0,arg),'+DELAY=0'),('reset-seed1',lambda text,arg:parse_reset(text),None)]
    for name,parser,arg in cases:
        text=(OUT/(name+'.log')).read_text();lines=text.splitlines();prefix='JUMP ' if name=='control0' else ('BYTE_' if name.startswith('byte') else 'UVM_INFO')
        chosen=next(line for line in lines if line.startswith(prefix) and ('RESET_PHASE' in line if name.startswith('reset') else True))
        for damaged in (text.replace(chosen+'\n','',1),text+'\n'+chosen+'\n',text+'\n%Fatal: injected\n',text.replace('Verilog $finish','removed finish')):
            try:parser(damaged,arg)
            except (KeyError,TypeError,ValueError):count+=1
            else:raise ValueError('accepted incomplete/duplicate inherited observations')
    print(f'PASS CPU1 inherited damaged-evidence controls={count}')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test'])
    p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--uvm-home',type=Path,default=ROOT/'.tools/uvm');p.add_argument('--jobs',type=int,default=2)
    p.add_argument('--solver',default=str(ROOT/'.tools/python/bin/z3') if (ROOT/'.tools/python/bin/z3').exists() else 'z3');a=p.parse_args()
    try:
        if a.action=='run':run(a.verilator,a.uvm_home,a.jobs,a.solver)
        elif a.action=='check':check()
        else:self_test()
    except (OSError,ValueError,KeyError,TypeError) as error:raise SystemExit('FAIL CPU1 inherited: '+str(error)) from error
