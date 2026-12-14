#!/usr/bin/env python3
"""Raw source/command-bound receipt helpers shared by backlog4 campaigns."""
from __future__ import annotations
import gzip,hashlib,json,os,re,resource,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def rel(p):return str(Path(p).resolve().relative_to(ROOT))
def digest(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def fingerprint(x):return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def write(p,x):p.parent.mkdir(parents=True,exist_ok=True);p.write_text(json.dumps(x,sort_keys=True,indent=2)+'\n')
def snapshot(names):return {n:digest(ROOT/n) for n in sorted(set(names))}
def execute(command,path,timeout=1800):
    path.parent.mkdir(parents=True,exist_ok=True)
    def no_core():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    with path.open('w') as out:
        out.write('COMMAND '+json.dumps(command)+'\n');out.flush()
        code=subprocess.run(command,cwd=ROOT,stdout=out,stderr=subprocess.STDOUT,preexec_fn=no_core,timeout=timeout).returncode
    return code
def pack(path):
    target=Path(str(path)+'.gz')
    with target.open('wb') as f,gzip.GzipFile(filename='',mode='wb',fileobj=f,mtime=0) as z:z.write(path.read_bytes())
    path.unlink();return {'path':rel(target),'sha256':digest(target)}
def raw(record):
    p=ROOT/record['path']
    if digest(p)!=record['sha256']:raise ValueError('raw archive changed: '+str(p))
    return gzip.decompress(p.read_bytes()).decode()
def commands(cpu,name,sources,top,include,verilator,jobs,parameters=()):
    build=ROOT/f'build/cpu{cpu:02d}/backlog4/{name}'
    gen=[verilator,'--cc','--exe','--main','--timing','--assert','--output-split-cfuncs','500','--output-groups','16','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','-Wno-BLKSEQ','-Wno-DECLFILENAME',*parameters,f'-I{include}',*sources,'--top-module',top,'--Mdir',rel(build),'-o','sim']
    link=['make','-C',rel(build),'-f',f'V{top}.mk','-j',str(jobs),'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']
    return gen,link,build/'sim'
def build(cpu,name,sources,top,include,verilator,jobs,hashes,out,parameters=()):
    gen,link,binary=commands(cpu,name,sources,top,include,verilator,jobs,parameters);binary.parent.mkdir(parents=True,exist_ok=True)
    r={'cpu':cpu,'name':name,'sources':sources,'top':top,'include':include,'parameters':list(parameters),'jobs':jobs,'verilator':verilator,'source_hashes':hashes,'source_fingerprint':fingerprint(hashes),'generate_command':gen,'link_command':link,'binary':rel(binary),'tool_version':subprocess.check_output([verilator,'--version'],text=True).strip(),'tool_sha256':digest(verilator)}
    cache=out/(name+'-build.json')
    if cache.exists():
        old=json.loads(cache.read_text())
        if all(old.get(k)==v for k,v in r.items()) and binary.exists() and digest(binary)==old.get('binary_sha256'):return old
    print(f'BUILD CPU{cpu} {name}',flush=True)
    for label,cmd in [('generate',gen),('link',link)]:
        log=out/f'{name}-{label}.log';code=execute(cmd,log,7200)
        if code:raise RuntimeError(str(log)+'\n'+log.read_text()[-5000:])
        r[label+'_log']=pack(log)
    if hashes!=snapshot(hashes):raise ValueError('Sources changed during compilation')
    r['binary_sha256']=digest(binary);write(cache,r);return r
def check_build(r,hashes):
    if r['source_hashes']!=hashes or r['source_fingerprint']!=fingerprint(hashes):raise ValueError('source snapshot stale')
    if r['jobs'] not in [1,2] or not r['tool_version'].startswith('Verilator '):raise ValueError('unrecognized compiler configuration')
    gen,link,binary=commands(r['cpu'],r['name'],r['sources'],r['top'],r['include'],r['verilator'],r['jobs'],r['parameters'])
    if gen!=r['generate_command'] or link!=r['link_command'] or rel(binary)!=r['binary']:raise ValueError('noncanonical build commands')
    for label,cmd in [('generate',gen),('link',link)]:
        text=raw(r[label+'_log'])
        if text.splitlines()[0]!='COMMAND '+json.dumps(cmd) or '%Error:' in text:raise ValueError('failed or mismatched build output')
    if not re.fullmatch('[a-f0-9]{64}',r['binary_sha256']):raise ValueError('missing executable digest')
def run_one(build_record,args,out,name):
    cmd=[build_record['binary'],*args];path=out/(name+'.log');code=execute(cmd,path)
    text=path.read_text();return {'name':name,'args':args,'command':cmd,'command_sha256':fingerprint(cmd),'build_fingerprint':fingerprint(build_record),'exit_code':code,'log':pack(path)},text
def check_run(r,b,args):
    cmd=[b['binary'],*args]
    if r['args']!=args or r['command']!=cmd or r['command_sha256']!=fingerprint(cmd) or r['build_fingerprint']!=fingerprint(b):raise ValueError('noncanonical run command or build binding')
    text=raw(r['log'])
    if text.splitlines()[0]!='COMMAND '+json.dumps(cmd):raise ValueError('raw executed command differs')
    return text
def positive(text,code):
    if code!=0 or re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('positive execution failed\n'+text[-3000:])
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$',text,re.M))!=1:raise ValueError('positive execution lacks one normal finish')
def negative(text,code,diagnostic):
    fatals=re.findall(r'^\[\d+\] %Fatal: ([^\n]+)$',text,re.M);errors=re.findall(r'^%Error: ([^\n]+)$',text,re.M)
    if code!=1 or len(fatals)!=1 or len(errors)!=1 or len(re.findall('%Fatal:',text))!=1:raise ValueError('unexpected deliberate negative\n'+text[-3000:])
    match=re.match(r'([^:]+):(\d+): .*?\b'+re.escape(diagnostic)+r'(?:\s|$)',fatals[0])
    if not match or not errors[0].endswith(match[1]+':'+match[2]+': Verilog $stop') or re.search(r'BACKLOG4_(?:CORE_)?(?:CELL|PASS)',text):raise ValueError('negative failed outside intended checker\n'+text[-3000:])
