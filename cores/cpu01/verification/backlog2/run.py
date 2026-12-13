#!/usr/bin/env python3
"""Reproduce/check CPU1 immediate and precise-fault requirements without a tool dependency in check mode."""
from __future__ import annotations
import argparse, hashlib, json, re, shutil, subprocess
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent
STAGE=HERE.parents[1]
ROOT=HERE.parents[3]
RESULT=HERE/'results.json'
NEGATIVES={'negative-immediate':'CORRUPT_IMMEDIATE','negative-fault':'CORRUPT_FAULT'}

def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def source_paths():
    return [HERE/n for n in ('contract_tb.sv','run.py','test_archive.py','README.md')]+[STAGE/'rtl.f',STAGE/'verification.md',STAGE/'verification/contract.md']+[STAGE/n for n in (STAGE/'rtl.f').read_text().splitlines()]
def sources():return {p.relative_to(ROOT).as_posix():sha(p) for p in source_paths()}
def inventory():
    cells={}
    for fmt in range(6):
        bits=12 if fmt<=2 else 20
        shift=1 if fmt in (2,5) else (12 if fmt in (3,4) else 0)
        for sign in range(2):
            for pat in range(4+2*(bits-1)):
                if pat<4:k=(pat&1)|((1<<(bits-2)) if pat&2 else 0)
                elif pat-4<bits-1:k=1<<(pat-4)
                else:k=((1<<(bits-1))-1)^(1<<(pat-4-(bits-1)))
                k=(k|(sign<<(bits-1)))<<shift
                if sign and fmt not in (3,4):k|=((1<<32)-1)^((1<<(bits+shift))-1)
                for boundary,pc in enumerate((0x100,0xfffffff0)):
                    carry=(pc+k)>>32
                    cells[f'matrix=immediate format={fmt} sign={sign} pattern={pat} pc_boundary={boundary} carry={carry}']=1
    for kind in range(6):
        for width in ((4,) if kind in (0,5) else (1,2,4)):
            for boundary in range(4):
                for offset in range(4):
                    if kind==0 and offset!=0:continue
                    if kind==5 and offset!=2:continue
                    if kind in (1,2) and offset%width:continue
                    if kind in (3,4) and offset%width==0:continue
                    cells[f'matrix=fault kind={kind} width={width} boundary={boundary} offset={offset}']=1
    return cells

def parse(text,code,negative=False,delay=0):
    fatals=[l for l in text.splitlines() if '%Fatal:' in l]
    errors=[l for l in text.splitlines() if '%Error:' in l]
    if negative:
        f=re.fullmatch(r'\[\d+\] %Fatal: ([^:]+):(\d+): Assertion failed in [^:]+: CPU01_B2_RETIRE(?: .*|)',fatals[0]) if len(fatals)==1 else None
        e=re.fullmatch(r'%Error: ([^:]+):(\d+): Verilog \$stop',errors[0]) if len(errors)==1 else None
        if code!=1 or not f or not e or Path(f[1]).name!=Path(e[1]).name or f[2]!=e[2] or re.search(r'CPU\d+_\w*PASS|Verilog \$finish',text):raise ValueError('wrong exact CPU1 negative')
        return {}
    if code or fatals or errors:raise ValueError('positive CPU1 run failed')
    cells={}
    for l in text.splitlines():
        if l.startswith('CPU01_B2_CELL'):
            m=re.fullmatch(r'CPU01_B2_CELL (.+) hits=(\d+)',l)
            if not m or m[1] in cells:raise ValueError('bad/duplicate CPU1 cell')
            cells[m[1]]=int(m[2])
    if cells!=inventory():raise ValueError('missing/extra/wrong CPU1 matrix cells')
    summary=re.findall(r'^CPU01_B2_PASS cells=(\d+) compared=(\d+) data=(\d+) faults=(\d+) delay=(\d+)$',text,re.M)
    if summary!=[tuple(map(str,(920,7568,160,240,delay)))]:raise ValueError(f'wrong exact CPU1 summary: {summary}')
    return cells

def plan():return [(f'delay-{d}',[f'+DELAY={d}']) for d in (0,3)]+[(n,['+'+v]) for n,v in NEGATIVES.items()]
def fingerprint(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def compile_inputs():
    paths=[HERE/'contract_tb.sv',STAGE/'rtl.f']+[STAGE/n for n in (STAGE/'rtl.f').read_text().splitlines()]
    return {p.relative_to(ROOT).as_posix():sha(p) for p in paths}
def normalized_command(cmd):
    if not isinstance(cmd,list) or not cmd or Path(cmd[0]).name!='verilator':raise ValueError('wrong CPU1 compiler executable')
    out=list(cmd);out[0]='verilator'
    try:i=out.index('--Mdir')
    except ValueError:raise ValueError('missing CPU1 build directory')
    if i+1>=len(out) or Path(out[i+1]).name!='backlog2-core':raise ValueError('wrong CPU1 build directory')
    out[i+1]='BUILD'
    return out
def expected_command():
    return ['verilator','--binary','--timing','--assert','-Wall','-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL','-Wno-DECLFILENAME','-Wno-WIDTHTRUNC','-Wno-PROCASSINIT','-CFLAGS','-std=c++20','-j','2','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','--top-module','cpu01_backlog2_tb','-f','rtl.f','verification/backlog2/contract_tb.sv','--Mdir','BUILD','-o','sim']
def build_identity(r):
    return dict(source_hashes=r['compile_input_hashes'],command=normalized_command(r['compile_command']),binary_sha256=r['binary_sha256'],tools=r['tools'])
def validate_build(r):
    if normalized_command(r['compile_command'])!=expected_command():raise ValueError('wrong CPU1 compile command/top/sources')
    if not re.fullmatch('[0-9a-f]{64}',r['binary_sha256']):raise ValueError('invalid CPU1 binary identity')
    if r['compile_input_hashes']!=compile_inputs():raise ValueError('wrong CPU1 compiler source inventory')
    if r['build_fingerprint']!=fingerprint(build_identity(r)):raise ValueError('wrong CPU1 build receipt')
    log=HERE/'logs/compile.log'
    if sha(log)!=r['compile_log_sha256'] or '%Error:' in log.read_text() or '- Verilator: Built from ' not in log.read_text():raise ValueError('changed/incomplete CPU1 compile log')
    if not r['tools']['verilator'].startswith('Verilator ') or not r['tools']['cxx']:raise ValueError('missing CPU1 tool identity')
    if r.get('validation_history'):
        if len(r['validation_history'])!=1:raise ValueError('wrong CPU1 validation history')
        h=r['validation_history'][0];oldpath=HERE/'validation/initial-results.json'
        if h['receipt']!='validation/initial-results.json' or sha(oldpath)!=h['sha256']:raise ValueError('changed CPU1 initial receipt')
        old=json.loads(oldpath.read_text())
        for k in ('compile_command','compile_log_sha256','binary_sha256','tools','cells'):
            if old[k]!=r[k]:raise ValueError('CPU1 validator upgrade changed executed evidence')
        if any(old['source_hashes'].get(k)!=v for k,v in r['compile_input_hashes'].items()):raise ValueError('CPU1 executed sources changed during validator repair')
        for oldrun,newrun in zip(old['runs'],r['runs']):
            if any(newrun[k]!=v for k,v in oldrun.items()):raise ValueError('CPU1 original run receipt changed')

def upgrade():
    r=json.loads(RESULT.read_text());old_bytes=RESULT.read_bytes()
    if r.get('provenance_version')==2:raise ValueError('already upgraded CPU1 receipt')
    if normalized_command(r['compile_command'])!=expected_command() or sha(HERE/'logs/compile.log')!=r['compile_log_sha256']:raise ValueError('invalid original CPU1 build')
    inputs=compile_inputs()
    if any(r['source_hashes'].get(k)!=v for k,v in inputs.items()) or sha(ROOT/'build/cpu01/backlog2-core/sim')!=r['binary_sha256']:raise ValueError('original CPU1 binary/source identity changed')
    if [(x['name'],x['arguments']) for x in r['runs']]!=plan():raise ValueError('invalid original CPU1 plan')
    for x in r['runs']:
        log=HERE/'logs'/f"{x['name']}.log"
        if sha(log)!=x['log_sha256']:raise ValueError('invalid original CPU1 log')
        parse(log.read_text(),x['exit'],x['name'] in NEGATIVES,3 if x['name']=='delay-3' else 0)
    (HERE/'validation').mkdir(exist_ok=True);oldpath=HERE/'validation/initial-results.json';oldpath.write_bytes(old_bytes)
    r.update(provenance_version=2,compile_input_hashes=inputs,source_hashes=sources(),validation_history=[dict(receipt='validation/initial-results.json',sha256=sha(oldpath),reason='Validator-only metadata repair. Original binary, compiled sources, exact commands, compile/raw logs and original run receipts revalidated unchanged; no simulator campaign was repeated.')])
    r['build_fingerprint']=fingerprint(build_identity(r))
    for x in r['runs']:x.update(binary_sha256=r['binary_sha256'],build_fingerprint=r['build_fingerprint'])
    RESULT.write_text(json.dumps(r,indent=2)+'\n');publish(check())

def check():
    r=json.loads(RESULT.read_text())
    if r.get('provenance_version')!=2:raise ValueError('missing CPU1 build provenance')
    validate_build(r)
    if r['status']!='pass' or r['source_hashes']!=sources():raise ValueError('stale CPU1 source binding')
    if [(x['name'],x['arguments']) for x in r['runs']]!=plan():raise ValueError('wrong CPU1 run plan')
    counts=Counter()
    for x in r['runs']:
        if x['binary_sha256']!=r['binary_sha256'] or x['build_fingerprint']!=r['build_fingerprint']:raise ValueError('CPU1 run is bound to another binary/build')
        p=HERE/'logs'/f"{x['name']}.log"
        if sha(p)!=x['log_sha256']:raise ValueError('changed CPU1 raw log')
        counts.update(parse(p.read_text(),x['exit'],x['name'] in NEGATIVES,3 if x['name']=='delay-3' else 0))
    if r['cells']!=dict(sorted(counts.items())) or r['defined']!=920 or r['unhit']!=[]:raise ValueError('wrong CPU1 reduction')
    return r

def publish(r):
    p=STAGE/'verification/requirements.json';ledger=json.loads(p.read_text());e=RESULT.relative_to(ROOT).as_posix()
    for row in ledger['requirements']:
        if row['id'] not in ('CPU01-V002','CPU01-V010'):continue
        selected=sorted(k for k in r['cells'] if k.startswith('matrix=immediate' if row['id'].endswith('002') else 'matrix=fault'))
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=e,detail='Observed exact encoded-bit/sign/PC-carry and precise fault/width/boundary matrices; two delay schedules, full independent retirement/GPR/bus checks, exact negative controls and durable source-bound raw logs.')],interaction_evidence=[dict(interaction=i,path=e,required_cells=selected,hit_cells=selected) for i in row['required_interactions']])
    p.write_text(json.dumps(ledger,indent=2)+'\n')

def run(verilator,jobs):
    tool=str(Path(shutil.which(verilator) or verilator).resolve());bound=sources();out=ROOT/'build/cpu01/backlog2-core';out.mkdir(parents=True,exist_ok=True);(HERE/'logs').mkdir(exist_ok=True)
    cmd=[tool,'--binary','--timing','--assert','-Wall','-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL','-Wno-DECLFILENAME','-Wno-WIDTHTRUNC','-Wno-PROCASSINIT','-CFLAGS','-std=c++20','-j',str(jobs),'-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','--top-module','cpu01_backlog2_tb','-f','rtl.f','verification/backlog2/contract_tb.sv','--Mdir',str(out),'-o','sim']
    with (HERE/'logs/compile.log').open('w') as f:subprocess.run(cmd,cwd=STAGE,stdout=f,stderr=subprocess.STDOUT,check=True)
    records=[];cells=Counter()
    for name,args in plan():
        proc=subprocess.run([str(out/'sim'),*args],text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180)
        p=HERE/'logs'/f'{name}.log';p.write_text(proc.stdout)
        cells.update(parse(proc.stdout,proc.returncode,name in NEGATIVES,3 if name=='delay-3' else 0));records.append(dict(name=name,arguments=args,exit=proc.returncode,log_sha256=sha(p)))
    if bound!=sources():raise ValueError('CPU1 source changed while running')
    r=dict(schema_version=1,cpu=1,status='pass',source_hashes=bound,defined=len(inventory()),cells=dict(sorted(cells.items())),unhit=[],runs=records,compile_command=cmd,compile_log_sha256=sha(HERE/'logs/compile.log'),binary_sha256=sha(out/'sim'),revision=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),tools=dict(verilator=subprocess.check_output([tool,'--version'],text=True).strip(),cxx=subprocess.check_output(['c++','--version'],text=True).splitlines()[0]),scope='CPU01-V002 and CPU01-V010 only; no new production RTL defect or formal closure claimed.')
    r.update(provenance_version=2,compile_input_hashes=compile_inputs(),validation_history=[])
    r['build_fingerprint']=fingerprint(build_identity(r))
    for x in r['runs']:x.update(binary_sha256=r['binary_sha256'],build_fingerprint=r['build_fingerprint'])
    RESULT.write_text(json.dumps(r,indent=2)+'\n');publish(check())
    for p in out.glob('*.gch'):p.unlink()

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('mode',choices=('run','check','upgrade'));ap.add_argument('--verilator',default='verilator');ap.add_argument('--jobs',type=int,default=2);a=ap.parse_args()
    if a.mode=='run':run(a.verilator,a.jobs)
    if a.mode=='upgrade':upgrade()
    print(f"PASS CPU1 backlog2: {check()['defined']} exact cells, two schedules, two exact checker controls")
