#!/usr/bin/env python3
"""Execute/check CPU3 compressed/fetch/cache/device matrices and failure/repair evidence."""
from __future__ import annotations
import argparse, hashlib, importlib.util, json, re, shutil, subprocess, sys
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent;STAGE=HERE.parents[1];ROOT=HERE.parents[3];RESULT=HERE/'results.json'
sys.path.insert(0,str(ROOT/'tools'))
import evidence

def module(name):
    sp=importlib.util.spec_from_file_location(name.replace('-','_'),ROOT/'tools'/f'{name}.py');m=importlib.util.module_from_spec(sp);sp.loader.exec_module(m);return m
REPORT=module('report-cached-results')
UVMS=[('smoke','pass',None),('mutation','expected_failure','CPU03_DIFF'),('stale_refill_mutation','expected_failure','CPU03_REFILL_OWNER')]
MUTATIONS={
 'ignore_tag':('assign hit = valid_q[owner_index] && tags_q[owner_index] == owner_tag;','assign hit = valid_q[owner_index]; // deliberate tag-match defect'),
 'partial_install':('if (bus_rsp_error_i) begin response_error_q <= 1; state_q <= RESPONSE; end','if (bus_rsp_error_i) begin response_error_q <= 1; state_q <= RESPONSE; valid_q[owner_index] <= 1; tags_q[owner_index] <= owner_tag; data_q[owner_index] <= refill_q; end // deliberate partial-install defect')}
CLOSED=['CPU03-V004','CPU03-V005','CPU03-V006','CPU03-V007','CPU03-V008','CPU03-V009','CPU03-V011','CPU03-V012','CPU03-G005','CPU03-G006']

def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def fingerprint(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def source_paths():
    paths=[HERE/n for n in ('run.py','test_archive.py','README.md','cache_tb.sv','core_tb.sv','fault_tb.sv')]+[STAGE/'verification.md',STAGE/'verification/contract.md',STAGE/'rtl.f',STAGE/'tb/cpu03_ref_pkg.sv']+[STAGE/n for n in (STAGE/'rtl.f').read_text().splitlines()]
    paths+=evidence._sources(3,'uvm')+[ROOT/'tools/evidence.py',ROOT/'tools/run-uvm.sh',ROOT/'tools/report-cached-results.py',ROOT/'tools/suite_log.py']
    return sorted(set(paths))
def sources():return {p.relative_to(ROOT).as_posix():sha(p) for p in source_paths()}

def classify(c):
    q=c&3;f=c>>13;rd=(c>>7)&31;r2=(c>>2)&31;b12=(c>>12)&1;fam=-1;legal=False
    if q==0:
        if f==0:fam=0;legal=bool(c&0x1fe0)
        elif f==2:fam=1;legal=True
        elif f==6:fam=2;legal=True
    elif q==1:
        legal=True
        if f==0:fam=3
        elif f==1:fam=4
        elif f==2:fam=5
        elif f==3:fam=6 if rd==2 else 7;legal=bool(c&0x107c)
        elif f==4:
            sub=(c>>10)&3
            if sub<2:fam=8+sub;legal=not b12
            elif sub==2:fam=10
            else:fam=11+((c>>5)&3);legal=not b12
        elif f==5:fam=15
        else:fam=16+(f==7)
    elif q==2:
        if f==0:fam=18;legal=not b12
        elif f==2:fam=19;legal=rd!=0
        elif f==4:
            legal=True
            if not b12 and not r2:fam=20;legal=rd!=0
            elif not b12:fam=21
            elif not r2 and not rd:fam=22
            elif not r2:fam=23
            else:fam=24
        elif f==6:fam=25;legal=True
    return fam,int(legal),rd*2+int(r2!=0)

def core_inventory(suite):
    cells={}
    if suite=='compressed':
        seen=set()
        for c in range(65536):
            if c&3==3:continue
            key=classify(c)
            if key in seen:continue
            seen.add(key);fam,legal,regs=key
            for off in range(0,16,2):cells[f'matrix=compressed family={fam} legal={legal} registers={regs} offset={off} code={c}']=33
    elif suite=='width':
        for w in (1,2,4):
            for lane in range(0,4,w):
                for load in (0,1,2,4,5):
                    for boundary in range(2):
                        for hit in range(2):
                            loads=4 if load in (0,4) else (2 if load in (1,5) else 1)
                            cells[f'matrix=width store={w} lane={lane} load={load} boundary={boundary} hit={hit}']=8+hit+2*loads
    elif suite=='device':
        for wr in range(2):
            for b in range(2):
                for fail in range(2):
                    for neighbor in range(2):cells[f'matrix=device write={wr} boundary={b} error={fail} neighboring={neighbor}']=7+2*neighbor if fail else 9+3*neighbor
    elif suite=='split':
        for b in range(5):
            for redirect in range(2):
                for latency in range(3 if b>=3 else 1):
                    for failure in range(5 if b>=3 else 1):cells[f'matrix=split boundary={b} redirect={redirect} latency={latency} failure={failure}']=7 if redirect else (4 if failure else 5)
    elif suite=='cachefault':
        for port in range(2):
            for dirty in range(1 if port==0 else 2):
                for kind in range(2 if port==1 and dirty else 1):
                    for beat in range(4):cells[f'matrix=trap port={port} dirty={dirty} kind={kind} beat={beat}']=4 if port==0 else 8
    else:raise ValueError('unknown suite')
    return cells

def cache_inventory(ro):
    c={}
    for idx in range(2):
        for dirty in range(1 if ro else 2):
            for conflict in range(2):c[f'matrix=conflict ro={ro} index={idx} dirty={dirty} conflict={conflict}']=1
    if not ro:
        for wd in range(3):
            for rf in range(3):
                for sub in range(2):
                    for mask in range(1,16):c[f'matrix=delay write={wd} refill={rf} subsequent={sub} mask={mask}']=1
    for dirty in range(1 if ro else 2):
        for beat in range(4):
            for latency in range(2):c[f'matrix=error ro={ro} dirty={dirty} kind=refill beat={beat} latency={latency}']=1
    if not ro:
        for beat in range(4):
            for latency in range(2):c[f'matrix=error ro=0 dirty=1 kind=writeback beat={beat} latency={latency}']=1
    for state in range(11):
        if ro and state in (2,3):continue
        for beat in range(4 if 2<=state<=5 else 1):
            for duration in (1,3):
                for reuse in range(2):c[f'matrix=reset ro={ro} state={state} beat={beat} duration={duration} reuse={reuse}']=1
    c[f'matrix=experiment ro={ro}']=1
    return c

def parse_negative(text,code,signature):
    fatals=[l for l in text.splitlines() if '%Fatal:' in l];errors=[l for l in text.splitlines() if '%Error:' in l]
    f=re.fullmatch(r'\[\d+\] %Fatal: ([^:]+):(\d+): Assertion failed in [^:]+: '+re.escape(signature)+r'(?: .*|)',fatals[0]) if len(fatals)==1 else None
    e=re.fullmatch(r'%Error: ([^:]+):(\d+): Verilog \$stop',errors[0]) if len(errors)==1 else None
    if code!=1 or not f or not e or Path(f[1]).name!=Path(e[1]).name or f[2]!=e[2] or re.search(r'CPU\d+_\w*PASS|Verilog \$finish',text):raise ValueError('wrong intended negative diagnostic')
    return {}

def parse_cache(text,code,ro):
    if code or '%Error' in text or '%Fatal' in text:raise ValueError('positive cache failure')
    cells={}
    for line in text.splitlines():
        if line.startswith('CPU03_CACHE_CELL'):
            m=re.fullmatch(r'CPU03_CACHE_CELL (.+) hits=1',line)
            if not m or m[1] in cells:raise ValueError('bad/duplicate cache cell')
            cells[m[1]]=1
    if cells!=cache_inventory(ro):raise ValueError('wrong complete cache inventory')
    if re.findall(r'^CPU03_CACHE_PASS .+$',text,re.M)!=[f'CPU03_CACHE_PASS ro={ro} cells={len(cells)}']:raise ValueError('wrong cache summary')
    experiments=re.findall(r'^CPU03_CACHE_EXPERIMENT ro=(\d+) mode=(\d+) operations=32 comparisons=32 cycles=(\d+) reads=(\d+)$',text,re.M)
    if experiments!=[tuple(map(str,(ro,m,c,t))) for m,c,t in ((0,288,32),(1,120,4),(2,864,128))]:raise ValueError('wrong controlled experiment')
    return cells

def parse_core(text,code,suite,delay):
    if code or '%Error' in text or '%Fatal' in text:raise ValueError('positive core failure')
    cells={}
    for line in text.splitlines():
        if line.startswith('CPU03_CORE_CELL'):
            m=re.fullmatch(r'CPU03_CORE_CELL (.+) hits=1 compared=(\d+)',line)
            if not m or m[1] in cells:raise ValueError('bad/duplicate core cell')
            cells[m[1]]=int(m[2])
    expected=core_inventory(suite)
    if cells!=expected:raise ValueError(f'wrong {suite} inventory: missing={list(set(expected)-set(cells))[:2]}, wrong={[(k,v) for k,v in cells.items() if expected.get(k)!=v][:2]}')
    if re.findall(r'^CPU03_CORE_PASS .+$',text,re.M)!=[f'CPU03_CORE_PASS suite={suite} cells={len(cells)} compared={sum(cells.values())} delay={delay}']:raise ValueError('wrong core summary')
    if suite=='compressed' and re.findall(r'^CPU03_COMPRESSED_INTEGRATION .+$',text,re.M)!=[f'CPU03_COMPRESSED_INTEGRATION patterns=49152 tested={len(cells)}']:raise ValueError('missing exhaustive compressed checks')
    return {k:1 for k in cells}

def plan():
    p=[dict(name=f'cache-{ro}',binary=f'cache-{ro}',arguments=[],kind='cache',ro=ro) for ro in (0,1)]
    p+=[dict(name=f'{s}-{d}',binary='core',arguments=[f'+SUITE={s}',f'+DELAY={d}'],kind='core',suite=s,delay=d) for s in ('compressed','width','device','split') for d in (0,3)]
    p+=[dict(name=f'cachefault-{d}',binary='core-fault',arguments=['+SUITE=cachefault',f'+DELAY={d}'],kind='core',suite='cachefault',delay=d) for d in (0,3)]
    p+=[dict(name='negative-value',binary='cache-0',arguments=['+CORRUPT_VALUE'],kind='negative',signature='CACHE_VALUE')]
    p+=[dict(name='negative-'+name,binary='core',arguments=[f'+SUITE={suite}',f'+{arg}'],kind='negative',signature='CORE_RETIRE') for name,suite,arg in [('length','compressed','CORRUPT_LENGTH'),('load','width','CORRUPT_LOAD'),('split','split','CORRUPT_FETCH')]]
    p+=[dict(name='mutation-'+name,binary='mutation-'+name,arguments=[],kind='negative',signature='CACHE_VALUE') for name in MUTATIONS]
    p+=[dict(name='repair-replay',binary='cache-0',arguments=[],kind='cache',ro=0)]
    return p

def parse_run(item,text,code):
    if item['kind']=='negative':return parse_negative(text,code,item['signature'])
    if item['kind']=='cache':return parse_cache(text,code,item['ro'])
    return parse_core(text,code,item['suite'],item['delay'])

def validate_uvm(item,bound):
    name,result,fatal=item['name'],item['result'],item['fatal'];run=item['run'];build=item['build'];p=HERE/'logs'/f'uvm-{name}.log';text=p.read_text()
    if sha(p)!=item['log_sha256'] or run['log_sha256']!=sha(p):raise ValueError('changed canonical raw log')
    if (run['cpu'],run['tier'],run['result'])!=(3,'uvm',result):raise ValueError('wrong canonical CPU3 identity')
    ident={k:build[k] for k in ('binary','binary_sha256','input_fingerprint')}
    if fingerprint(build['inputs'])!=build['input_fingerprint'] or fingerprint(ident)!=build['build_fingerprint'] or any(run[k]!=build[k] for k in (*ident,'build_fingerprint')) or fingerprint(run['runner_hashes'])!=run['runner_fingerprint']:raise ValueError('broken canonical run/build identity')
    if run['command']!=[build['binary'],f'+UVM_TESTNAME=cpu03_{name}_test','+UVM_NO_RELNOTES','+verilator+seed+1',f'+verilator+coverage+file+build/cpu03/coverage/cpu03_{name}_test-seed-1.dat']:raise ValueError('wrong canonical invocation')
    for k,v in {**build['inputs']['source_hashes'],**run['runner_hashes']}.items():
        if bound.get(k)!=v:raise ValueError('canonical source changed')
    if not fatal:
        summary=REPORT.validate_uvm_positive('cpu03','smoke',text)['summary']
        if (summary['completed_cases'],summary['epochs'],summary['compared_events'])!=(2,2,86):raise ValueError('wrong smoke control')
    else:
        records=re.findall(r'^UVM_FATAL (?!:).+$',text,re.M)
        if len(records)!=1 or f'[{fatal}]' not in records[0] or re.findall(r'^UVM_FATAL\s*:\s*(\d+)\s*$',text,re.M)!=['1'] or re.findall(r'^UVM_ERROR\s*:\s*(\d+)\s*$',text,re.M)!=['0'] or re.search(r'^UVM_ERROR (?!:).+|%Error:|%Fatal:|\[CPU03_CHECKED\]',text,re.M):raise ValueError('wrong canonical negative')
        REPORT.check_warnings(text)

def proof_cells():
    return {k:1 for k in ('rtl.ignore_tag.CACHE_VALUE.repair_pass','rtl.partial_install.CACHE_VALUE.repair_pass','uvm.CPU03_DIFF.smoke_pass','uvm.CPU03_REFILL_OWNER.smoke_pass')}

def build_keys():return ['cache-0','cache-1','core','core-fault',*['mutation-'+n for n in MUTATIONS]]
def compiled_inputs(key):
    if key in ('core','core-fault'):
        paths=[STAGE/'rtl.f',STAGE/'tb/cpu03_ref_pkg.sv',HERE/('core_tb.sv' if key=='core' else 'fault_tb.sv')]+[STAGE/n for n in (STAGE/'rtl.f').read_text().splitlines()]
    else:
        paths=[STAGE/'rtl'/n for n in ('cpu01_pkg.sv','cpu02_pkg.sv','cpu03_pkg.sv')]+[HERE/'cache_tb.sv']
        paths+=[HERE/'mutations'/f"{key[len('mutation-'):]}.sv" if key.startswith('mutation-') else STAGE/'rtl/cpu03_cache.sv']
    return {p.relative_to(ROOT).as_posix():sha(p) for p in paths}
def expected_command(key):
    core=key in ('core','core-fault');top='cpu03_backlog2_core_tb' if key=='core' else ('cpu03_backlog2_fault_tb' if key=='core-fault' else 'cpu03_backlog2_cache_tb')
    cmd=['verilator','--binary','--timing','--assert','-Wall','-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL','-Wno-DECLFILENAME','-Wno-WIDTHTRUNC','-Wno-PROCASSINIT','-Wno-BLKSEQ','-CFLAGS','-std=c++20','-j','2','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','--top-module',top]
    if core:cmd+=['-f','rtl.f','tb/cpu03_ref_pkg.sv','verification/backlog2/'+('core_tb.sv' if key=='core' else 'fault_tb.sv')]
    else:cmd+=['-GRO='+('1' if key=='cache-1' else '0'),'rtl/cpu01_pkg.sv','rtl/cpu02_pkg.sv','rtl/cpu03_pkg.sv',('MUTATION/'+key[len('mutation-'):]+'.sv') if key.startswith('mutation-') else 'rtl/cpu03_cache.sv','verification/backlog2/cache_tb.sv']
    return cmd+['--Mdir','BUILD/'+key,'-o','sim']
def normalized_command(cmd,key):
    if not isinstance(cmd,list) or not cmd or Path(cmd[0]).name!='verilator':raise ValueError('wrong CPU3 compiler executable')
    out=list(cmd);out[0]='verilator'
    try:i=out.index('--Mdir')
    except ValueError:raise ValueError('missing CPU3 build directory')
    if i+1>=len(out) or Path(out[i+1]).name!=key:raise ValueError('wrong CPU3 build directory')
    out[i+1]='BUILD/'+key
    if key not in ('core','core-fault'):
        wanted=key[len('mutation-'):]+'.sv' if key.startswith('mutation-') else 'cpu03_cache.sv'
        matches=[j for j,x in enumerate(out) if Path(x).name==wanted]
        if len(matches)!=1:raise ValueError('wrong CPU3 compiled RTL identity')
        out[matches[0]]=('MUTATION/'+wanted) if key.startswith('mutation-') else 'rtl/cpu03_cache.sv'
    return out
def build_identity(b,tool_versions):
    return dict(command=normalized_command(b['command'],b['name']),source_hashes=b['compile_input_hashes'],binary_sha256=b['binary_sha256'],tools=tool_versions)
def validate_builds(r):
    if [b['name'] for b in r['builds']]!=build_keys():raise ValueError('missing/duplicate/unexpected CPU3 build or mutant receipt')
    builds={b['name']:b for b in r['builds']}
    if not r['tools']['verilator'].startswith('Verilator ') or not r['tools']['cxx']:raise ValueError('missing CPU3 tool identity')
    for b in r['builds']:
        key=b['name'];log=HERE/'logs'/f'compile-{key}.log'
        if b['log']!=log.name or sha(log)!=b['log_sha256'] or '%Error:' in log.read_text() or '- Verilator: Built from ' not in log.read_text():raise ValueError('changed/incomplete CPU3 compiler log')
        if normalized_command(b['command'],key)!=expected_command(key):raise ValueError('wrong CPU3 command/top/source/configuration')
        if not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']) or b['compile_input_hashes']!=compiled_inputs(key):raise ValueError('invalid CPU3 binary or compiled-source identity')
        if b['build_fingerprint']!=fingerprint(build_identity(b,r['tools'])):raise ValueError('broken CPU3 build receipt')
    for item in r['runs']:
        b=builds[item['binary']]
        if item['binary_sha256']!=b['binary_sha256'] or item['build_fingerprint']!=b['build_fingerprint']:raise ValueError('CPU3 run references different binary/build')
    if r['validation_history']:
        if len(r['validation_history'])!=1:raise ValueError('wrong CPU3 validation history')
        h=r['validation_history'][0];oldpath=HERE/'validation/initial-results.json'
        if h['receipt']!='validation/initial-results.json' or sha(oldpath)!=h['sha256']:raise ValueError('changed CPU3 original receipt')
        old=json.loads(oldpath.read_text());allowed={str((HERE/n).relative_to(ROOT)) for n in ('run.py','README.md','test_archive.py')}
        if set(old['source_hashes'])!=set(r['source_hashes'])-{(HERE/'fault_tb.sv').relative_to(ROOT).as_posix()}:raise ValueError('wrong original CPU3 source inventory')
        if any(k not in allowed and r['source_hashes'].get(k)!=v for k,v in old['source_hashes'].items()):raise ValueError('original CPU3 executable sources changed during metadata repair')
        for ob in old['builds']:
            if any(builds[ob['name']][k]!=v for k,v in ob.items()):raise ValueError('original CPU3 compiler receipt changed')
        newruns={x['name']:x for x in r['runs']}
        for ox in old['runs']:
            if any(newruns[ox['name']][k]!=v for k,v in ox.items()):raise ValueError('original CPU3 raw run receipt changed')
        if old['canonical']!=r['canonical'] or old['mutations']!=r['mutations']:raise ValueError('original canonical or mutation evidence changed')

def upgrade(verilator):
    oldpath=HERE/'validation/initial-results.json';r=json.loads(oldpath.read_text());tool=str(Path(shutil.which(verilator) or verilator).resolve())
    legacykeys=[k for k in build_keys() if k!='core-fault'];legacyplan=[x for x in plan() if x['binary']!='core-fault']
    if [b['name'] for b in r['builds']]!=legacykeys or len(r['runs'])!=len(legacyplan):raise ValueError('incomplete original CPU3 receipts')
    for b in r['builds']:
        key=b['name'];binary=ROOT/'build/cpu03/backlog2'/key/'sim'
        if normalized_command(b['command'],key)!=expected_command(key) or sha(HERE/'logs'/b['log'])!=b['log_sha256'] or sha(binary)!=b['binary_sha256']:raise ValueError('original CPU3 compiler/binary identity changed')
        for name,digest in compiled_inputs(key).items():
            if '/mutations/' not in name and r['source_hashes'].get(name)!=digest:raise ValueError('original CPU3 compiled inputs changed')
    for item,want in zip(r['runs'],legacyplan):
        if any(item[k]!=v for k,v in want.items()):raise ValueError('original CPU3 run plan changed')
        log=HERE/'logs'/f"{item['name']}.log"
        if sha(log)!=item['log_sha256']:raise ValueError('original CPU3 raw log changed')
        parse_run(item,log.read_text(),item['exit'])
    # The additive core-fault bench is the only new executable campaign. Its
    # compiler/run receipts are created here; prior binaries/logs are untouched.
    binary,b=compile_sim(tool,2,'core-fault');buildmap={x['name']:x for x in r['builds']};buildmap['core-fault']=b
    runmap={x['name']:x for x in r['runs']}
    for want in plan():
        if want['binary']!='core-fault':continue
        proc=subprocess.run([str(binary),*want['arguments']],text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120)
        log=HERE/'logs'/f"{want['name']}.log";log.write_text(proc.stdout);parse_run(want,proc.stdout,proc.returncode)
        runmap[want['name']]=dict(**want,exit=proc.returncode,log_sha256=sha(log),binary_sha256=sha(binary))
    r['builds']=[buildmap[k] for k in build_keys()];r['runs']=[runmap[w['name']] for w in plan()]
    r.update(provenance_version=2,source_hashes=sources(),validation_history=[dict(receipt='validation/initial-results.json',sha256=sha(oldpath),reason='Validator-only provenance repair revalidated every original compiler command, compiled source, binary, compile/raw log and run receipt unchanged. Only the separately compiled full-core error-beat campaign was added.')])
    cells=Counter()
    for b in r['builds']:
        b['compile_input_hashes']=compiled_inputs(b['name']);b['build_fingerprint']=fingerprint(build_identity(b,r['tools']))
    for item in r['runs']:
        item['build_fingerprint']=buildmap[item['binary']]['build_fingerprint']
        observed=parse_run(item,(HERE/'logs'/f"{item['name']}.log").read_text(),item['exit'])
        if item['name']!='repair-replay':cells.update(observed)
    cells.update(proof_cells());r.update(cells=dict(sorted(cells.items())),defined=len(cells))
    RESULT.write_text(json.dumps(r,indent=2)+'\n');publish(check())

def check():
    r=json.loads(RESULT.read_text());bound=sources()
    if r.get('provenance_version')!=2:raise ValueError('missing strict CPU3 build provenance')
    validate_builds(r)
    if r['status']!='pass' or r['source_hashes']!=bound:raise ValueError('stale/incomplete CPU3 source inventory')
    if len(r['runs'])!=len(plan()):raise ValueError('wrong CPU3 run count')
    cells=Counter()
    for item,want in zip(r['runs'],plan()):
        if any(item[k]!=v for k,v in want.items()):raise ValueError('wrong CPU3 run plan')
        p=HERE/'logs'/f"{item['name']}.log"
        if sha(p)!=item['log_sha256']:raise ValueError('changed CPU3 raw log')
        measured=parse_run(item,p.read_text(),item['exit'])
        if item['name']!='repair-replay':cells.update(measured)
    original=(STAGE/'rtl/cpu03_cache.sv').read_text()
    if set(r['mutations'])!=set(MUTATIONS):raise ValueError('wrong mutation plan')
    for name,(before,after) in MUTATIONS.items():
        if original.count(before)!=1:raise ValueError('mutation anchor changed')
        p=HERE/'mutations'/f'{name}.sv';expected=original.replace(before,after)
        if p.read_text()!=expected or sha(p)!=r['mutations'][name]['rtl_sha256'] or r['mutations'][name]['before']!=before or r['mutations'][name]['after']!=after or r['mutations'][name]['source']!='cores/cpu03/rtl/cpu03_cache.sv':raise ValueError('wrong mutation source')
    for item,want in zip(r['canonical'],UVMS):
        if (item['name'],item['result'],item['fatal'])!=want:raise ValueError('wrong canonical plan')
        validate_uvm(item,bound)
    if len(r['canonical'])!=len(UVMS):raise ValueError('incomplete canonical plan')
    cells.update(proof_cells())
    if r['cells']!=dict(sorted(cells.items())) or r['defined']!=10966 or r['unhit']!=[]:raise ValueError('wrong CPU3 coverage reduction')
    for item in r['builds']:
        if sha(HERE/'logs'/item['log'])!=item['log_sha256']:raise ValueError('changed build log')
    return r

def publish(r):
    p=STAGE/'verification/requirements.json';ledger=json.loads(p.read_text());e=RESULT.relative_to(ROOT).as_posix()
    mapping={'CPU03-V004':'compressed','CPU03-V005':'split','CPU03-V006':'conflict','CPU03-V007':'delay','CPU03-V008':'width','CPU03-V009':'error','CPU03-V011':'device','CPU03-V012':'reset','CPU03-G006':'experiment'}
    for row in ledger['requirements']:
        if row['id'] not in CLOSED:continue
        selected=sorted(k for k in r['cells'] if k.startswith('matrix='+mapping.get(row['id'],'NONE')+' '))
        if row['id']=='CPU03-V009':selected=sorted(k for k in r['cells'] if k.startswith(('matrix=error ','matrix=trap ')))
        if row['id']=='CPU03-G005':selected=['rtl.ignore_tag.CACHE_VALUE.repair_pass','rtl.partial_install.CACHE_VALUE.repair_pass','uvm.CPU03_DIFF.smoke_pass','uvm.CPU03_REFILL_OWNER.smoke_pass']
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=e,detail='Exact executable observed matrix or controlled failure/repair/measurement contract; independent byte/ISA model, original canonical controls, source-bound raw logs, exact negative controls and Python-only archive checker. Scope/exclusions are in backlog2/README.md.')],interaction_evidence=[dict(interaction=i,path=e,required_cells=selected,hit_cells=selected) for i in row['required_interactions']])
    p.write_text(json.dumps(ledger,indent=2)+'\n')

def compile_sim(tool,jobs,key,rtl_cache=None):
    out=ROOT/'build/cpu03/backlog2'/key;out.mkdir(parents=True,exist_ok=True)
    core=key in ('core','core-fault');top='cpu03_backlog2_core_tb' if key=='core' else ('cpu03_backlog2_fault_tb' if key=='core-fault' else 'cpu03_backlog2_cache_tb')
    cmd=[tool,'--binary','--timing','--assert','-Wall','-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL','-Wno-DECLFILENAME','-Wno-WIDTHTRUNC','-Wno-PROCASSINIT','-Wno-BLKSEQ','-CFLAGS','-std=c++20','-j',str(jobs),'-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','--top-module',top]
    if core:cmd+=['-f','rtl.f','tb/cpu03_ref_pkg.sv','verification/backlog2/'+('core_tb.sv' if key=='core' else 'fault_tb.sv')]
    else:cmd+=['-GRO='+('1' if key=='cache-1' else '0'),'rtl/cpu01_pkg.sv','rtl/cpu02_pkg.sv','rtl/cpu03_pkg.sv',str(rtl_cache or STAGE/'rtl/cpu03_cache.sv'),'verification/backlog2/cache_tb.sv']
    cmd+=['--Mdir',str(out),'-o','sim'];p=HERE/'logs'/f'compile-{key}.log'
    with p.open('w') as f:subprocess.run(cmd,cwd=STAGE,stdout=f,stderr=subprocess.STDOUT,check=True)
    result=dict(name=key,command=cmd,binary_sha256=sha(out/'sim'),log=p.name,log_sha256=sha(p))
    for p in out.glob('*.gch'):p.unlink()
    return out/'sim',result

def run(verilator,jobs):
    tool=str(Path(shutil.which(verilator) or verilator).resolve());(HERE/'logs').mkdir(exist_ok=True);(HERE/'mutations').mkdir(exist_ok=True);bound=sources();bins={};builds=[];mutation={};canonical=[]
    for name,result,fatal in UVMS:
        path=ROOT/f'build/cpu03/results/cpu03_{name}_test-seed-1.log';run=evidence.validate_run(path);build=json.loads((ROOT/run['build_manifest']).read_text());shutil.copy2(path,HERE/'logs'/f'uvm-{name}.log')
        item=dict(name=name,result=result,fatal=fatal,run=run,build=build,log_sha256=sha(path));validate_uvm(item,bound);canonical.append(item)
    original=(STAGE/'rtl/cpu03_cache.sv').read_text()
    for key in ('cache-0','cache-1','core','core-fault'):
        bins[key],b=compile_sim(tool,jobs,key);builds.append(b)
    for name,(before,after) in MUTATIONS.items():
        if original.count(before)!=1:raise ValueError('mutation anchor changed')
        p=HERE/'mutations'/f'{name}.sv';p.write_text(original.replace(before,after));key='mutation-'+name
        bins[key],b=compile_sim(tool,jobs,key,p);builds.append(b);mutation[name]=dict(rtl_sha256=sha(p),before=before,after=after,source='cores/cpu03/rtl/cpu03_cache.sv')
    records=[];cells=Counter()
    for wanted in plan():
        proc=subprocess.run([str(bins[wanted['binary']]),*wanted['arguments']],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=300)
        p=HERE/'logs'/f"{wanted['name']}.log";p.write_text(proc.stdout);observed=parse_run(wanted,proc.stdout,proc.returncode)
        if wanted['name']!='repair-replay':cells.update(observed)
        records.append(dict(**wanted,exit=proc.returncode,log_sha256=sha(p),binary_sha256=sha(bins[wanted['binary']])))
        print(f"PASS {wanted['name']} cells={len(observed)}",flush=True)
    if bound!=sources():raise ValueError('CPU3 source changed during execution')
    cells.update(proof_cells())
    r=dict(schema_version=1,cpu=3,status='pass',source_hashes=bound,defined=len(cells),cells=dict(sorted(cells.items())),unhit=[],runs=records,builds=builds,mutations=mutation,canonical=canonical,revision=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),seed='finite deterministic enumeration; UVM seed 1',tools=dict(verilator=subprocess.check_output([tool,'--version'],text=True).strip(),cxx=subprocess.check_output(['c++','--version'],text=True).splitlines()[0]),scope='CPU03-V004,V005,V006,V007,V008,V009,V011,V012,G005,G006; no production defect, V010, formal or full stage graduation claim.')
    r.update(provenance_version=2,validation_history=[])
    buildmap={b['name']:b for b in r['builds']}
    for b in r['builds']:
        b['compile_input_hashes']=compiled_inputs(b['name']);b['build_fingerprint']=fingerprint(build_identity(b,r['tools']))
    for item in r['runs']:item['build_fingerprint']=buildmap[item['binary']]['build_fingerprint']
    RESULT.write_text(json.dumps(r,indent=2)+'\n');publish(check())

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('mode',choices=('run','check','upgrade'));ap.add_argument('--verilator',default='verilator');ap.add_argument('--jobs',type=int,default=2);a=ap.parse_args()
    if a.mode=='run':run(a.verilator,a.jobs)
    if a.mode=='upgrade':upgrade(a.verilator)
    print(f"PASS CPU3 backlog2: {check()['defined']} exact cells; eight scenario and two experiment/failure requirements")
