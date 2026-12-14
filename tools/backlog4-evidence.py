"""Exact build/run receipts for the fourth early-core verification batch."""
from __future__ import annotations
import hashlib,json,os,re,resource,shutil,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def rel(path):return Path(path).relative_to(ROOT).as_posix()
def fingerprint(value):return hashlib.sha256(json.dumps(value,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def no_core():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
def logged(command,path,extra='',env=None,timeout=600):
    path.parent.mkdir(parents=True,exist_ok=True)
    with path.open('w') as out:
        out.write('COMMAND '+json.dumps(command)+'\n'+extra);out.flush()
        p=subprocess.run(command,cwd=ROOT,stdout=out,stderr=subprocess.STDOUT,env=env,timeout=timeout,preexec_fn=no_core)
    return p.returncode

def compile_command(cpu,name,tool,files,top,flags,jobs=1,origin=ROOT):
    return [tool,'--binary','--timing','--assert','-Wall',*flags,'-j',str(jobs),'-CFLAGS','-std=c++20','-MAKEFLAGS','OPT_FAST=-O0 OPT_SLOW=-O0','--top-module',top,'--Mdir',str(Path(origin)/f'build/cpu{cpu:02}/backlog4-{name}'),'-o','sim',*files]

def build(cpu,name,tool,files,top,flags):
    out=ROOT/f'cores/cpu{cpu:02}/verification/backlog4';work=ROOT/f'build/cpu{cpu:02}/backlog4-{name}';work.mkdir(parents=True,exist_ok=True)
    tool=str(Path(shutil.which(tool) or tool).resolve());cmd=compile_command(cpu,name,tool,files,top,flags)
    inputs={p:sha(ROOT/p) for p in files};log=out/f'build-{name}.log'
    code=logged(cmd,log,'INPUTS '+json.dumps(inputs,sort_keys=True)+'\n')
    if code:raise ValueError(f'build {name} failed: {log}')
    b=dict(name=name,command=cmd,cwd=str(ROOT),inputs_sha256=inputs,log=rel(log),log_sha256=sha(log),exit_code=code,binary_sha256=sha(work/'sim'),
           verilator=subprocess.check_output([tool,'--version'],text=True).strip(),cxx=subprocess.check_output(['c++','--version'],text=True).splitlines()[0])
    b['fingerprint']=fingerprint(b);return b

def validate_build(b,cpu,name,files,top,flags):
    if b['name']!=name or b['exit_code']!=0 or not Path(b['cwd']).is_absolute():raise ValueError('invalid build identity')
    if Path(b['command'][0]).name!='verilator' or b['command']!=compile_command(cpu,name,b['command'][0],files,top,flags,origin=b['cwd']):raise ValueError('build command does not match exact sources/top/options')
    if b['inputs_sha256']!={p:sha(ROOT/p) for p in files}:raise ValueError('stale compiled inputs')
    if b['log']!=f'cores/cpu{cpu:02}/verification/backlog4/build-{name}.log':raise ValueError('wrong build log owner')
    text=(ROOT/b['log']).read_text()
    if sha(ROOT/b['log'])!=b['log_sha256'] or not text.startswith('COMMAND '+json.dumps(b['command'])+'\nINPUTS '+json.dumps(b['inputs_sha256'],sort_keys=True)+'\n') or '%Error:' in text or '- Verilator: Built from ' not in text:raise ValueError('incomplete build evidence')
    if not re.fullmatch('[a-f0-9]{64}',b['binary_sha256']) or not b['verilator'].startswith('Verilator 5.054 ') or not b['cxx']:raise ValueError('invalid binary/tool identity')
    c={k:v for k,v in b.items() if k!='fingerprint'}
    if fingerprint(c)!=b['fingerprint']:raise ValueError('damaged build fingerprint')

def run(cpu,name,b,arguments):
    path=ROOT/f'cores/cpu{cpu:02}/verification/backlog4/{name}.log'
    binary=Path(b['cwd'])/f'build/cpu{cpu:02}/backlog4-{b["name"]}/sim'
    if sha(binary)!=b['binary_sha256']:raise ValueError('binary changed before execution')
    cmd=[str(binary),*arguments];code=logged(cmd,path,timeout=1800)
    return dict(name=name,build=b['name'],command=cmd,arguments=arguments,exit_code=code,binary_sha256=b['binary_sha256'],build_fingerprint=b['fingerprint'],log=rel(path),log_sha256=sha(path))

def validate_run(r,b,cpu,name,arguments):
    cmd=[str(Path(b['cwd'])/f'build/cpu{cpu:02}/backlog4-{b["name"]}/sim'),*arguments]
    if any(r[k]!=v for k,v in dict(name=name,build=b['name'],command=cmd,arguments=arguments,binary_sha256=b['binary_sha256'],build_fingerprint=b['fingerprint'],log=f'cores/cpu{cpu:02}/verification/backlog4/{name}.log').items()):raise ValueError('run/build/command identity mismatch')
    path=ROOT/r['log'];text=path.read_text()
    if sha(path)!=r['log_sha256'] or not text.startswith('COMMAND '+json.dumps(cmd)+'\n'):raise ValueError('run log changed')
    return text

def negative(text,code,marker):
    f=re.findall(r'^\[\d+\] %Fatal: ([^\n]+)$',text,re.M);e=re.findall(r'^%Error: ([^\n]+)$',text,re.M)
    a=re.fullmatch(r'([^:]+):(\d+): Assertion failed in [^:]+: '+re.escape(marker)+r'(?: .*|)',f[0]) if len(f)==1 else None
    b=re.fullmatch(r'([^:]+):(\d+): Verilog \$stop',e[0]) if len(e)==1 else None
    if code!=1 or not a or not b or Path(a[1]).name!=Path(b[1]).name or a[2]!=b[2] or text.count('%Fatal:')!=1 or text.count('%Error:')!=1 or re.search(r'\bCPU\d+_\w*PASS|Verilog \$finish',text):raise ValueError('wrong exact negative-control outcome')

def positive(text,code):
    if code!=0 or re.search(r'%(?:Error|Fatal):',text) or len(re.findall(r'^- [^\n]+: Verilog \$finish$',text,re.M))!=1:raise ValueError('invalid positive completion')
