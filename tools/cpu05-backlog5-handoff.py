#!/usr/bin/env python3
"""Execute the CPU5 boot handoff cross and require its actual external OS boot.

Finite firmware checks the preserved incoming ABI at supervisor entry, after
Sv39 activation, and in translated user mode. Every milestone reads RAM, UART,
timer, or PLIC using the unmodified CPU5 SoC. Invalid firmware fields are
observed by the same independent checker and separately cause exact fatal
rejections at every milestone. The external Linux archive remains mandatory.
"""
from __future__ import annotations
import argparse,copy,hashlib,importlib.util,json,re,subprocess
from itertools import product
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu05/verification/backlog5-handoff'
TOP='cpu05_backlog5_handoff_tb'
SELF='tools/cpu05-backlog5-handoff.py'
VM=0x8000000000080004
REGIONS=('ram','uart','timer','plic')
MILESTONES=('supervisor-entry','supervisor-sv39','user-sv39')
FIELDS=('hart','dtb','satp')
def module(name,path):
    s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
small=module('cpu05_b5_handoff_build','tools/cpu04-07-backlog.py')
boot=module('cpu05_b5_handoff_os','tools/cpu05-10-backlog5-boot-archive.py')
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def rel(path):return str(Path(path).relative_to(ROOT))
def write(path,value):path.write_text(json.dumps(value,sort_keys=True,indent=2)+'\n')
SOURCES=['cores/cpu05/'+n.strip() for n in (ROOT/'cores/cpu05/rtl.f').read_text().splitlines() if n.strip()]+[rel(OUT/'tb.sv')]
def firmware_sources():
    return {rel(p):sha(p) for p in [OUT/'payload.S',OUT/'payload.ld',ROOT/'cores/cpu05/firmware/cpu05.dtb']}
def firmware(gcc,objcopy,objdump):
    commands=[
        [gcc,'-march=rv64im_zicsr_zifencei','-mabi=lp64','-nostdlib','-nostartfiles','-static','-Wl,--build-id=none',
         '-T',str(OUT/'payload.ld'),str(OUT/'payload.S'),'-o',str(OUT/'payload.elf')],
        [objcopy,'-O','binary',str(OUT/'payload.elf'),str(OUT/'payload.bin')],
        [objdump,'-d',str(OUT/'payload.elf')]]
    before=firmware_sources();executions=[]
    for i,cmd in enumerate(commands):
        log=OUT/('payload.disasm' if i==2 else f'firmware-build-{i}.log')
        code=small.execute(cmd,log)
        if code:raise ValueError('Firmware compiler failed: '+str(log))
        executions.append({'command':cmd,'exit_code':code,'log':rel(log),'log_sha256':sha(log)})
    data=bytearray((OUT/'payload.bin').read_bytes());dtb=(ROOT/'cores/cpu05/firmware/cpu05.dtb').read_bytes()
    if len(data)>0x10000:raise ValueError('Code overlaps DTB')
    data.extend(bytes(0x10000-len(data)));data.extend(dtb)
    (OUT/'payload.hex').write_text(''.join(f'{b:02x}\n' for b in data))
    if firmware_sources()!=before:raise ValueError('Firmware sources changed during compilation')
    r={'source_hashes':before,'executions':executions,'gcc_version':subprocess.check_output([gcc,'--version'],text=True).splitlines()[0],
       'output_hashes':{rel(OUT/n):sha(OUT/n) for n in ('payload.elf','payload.bin','payload.hex','payload.disasm')},
       'image_bytes':len(data),'entry':'0x80000000','dtb_address':'0x80010000'}
    write(OUT/'firmware-build.json',r);firmware_check()
def firmware_check():
    r=json.loads((OUT/'firmware-build.json').read_text())
    if r['source_hashes']!=firmware_sources() or r['entry']!='0x80000000' or r['dtb_address']!='0x80010000':raise ValueError('Stale firmware input/entry')
    for name,value in r['output_hashes'].items():
        if sha(ROOT/name)!=value:raise ValueError('Changed firmware output '+name)
    expected={'payload.elf','payload.bin','payload.hex','payload.disasm'}
    if {Path(n).name for n in r['output_hashes']}!=expected:raise ValueError('Missing compiled firmware output')
    data=(OUT/'payload.bin').read_bytes();dtb=(ROOT/'cores/cpu05/firmware/cpu05.dtb').read_bytes()
    if len(data)>0x10000 or data[:4]==bytes(4):raise ValueError('Bad actual payload')
    data+=bytes(0x10000-len(data))+dtb
    if (OUT/'payload.hex').read_text()!=''.join(f'{b:02x}\n' for b in data) or r['image_bytes']!=len(data):raise ValueError('Firmware byte image differs from compiled code and DTB')
    e=r['executions']
    if len(e)!=3:raise ValueError('Missing firmware compiler invocation')
    for x in e:
        if x['exit_code']!=0 or sha(ROOT/x['log'])!=x['log_sha256']:raise ValueError('Failed/changed firmware compilation')
    origin=Path(e[0]['command'][-1]).parent
    if not origin.is_absolute() or not str(origin).endswith('/cores/cpu05/verification/backlog5-handoff'):raise ValueError('Wrong firmware compilation origin')
    if e[0]['command'][1:9]!=['-march=rv64im_zicsr_zifencei','-mabi=lp64','-nostdlib','-nostartfiles','-static','-Wl,--build-id=none','-T',str(origin/'payload.ld')]:raise ValueError('Wrong firmware architecture/linker')
    if e[0]['command'][9:]!=[str(origin/'payload.S'),'-o',str(origin/'payload.elf')]:raise ValueError('Wrong firmware source/output')
    if e[1]['command'][1:]!=['-O','binary',str(origin/'payload.elf'),str(origin/'payload.bin')] or e[2]['command'][1:]!=['-d',str(origin/'payload.elf')]:raise ValueError('Wrong firmware conversion')
    return r
def inputs():
    names=SOURCES+[SELF,'tools/cpu04-07-backlog.py','tools/cpu05-10-backlog5-boot-archive.py','cores/cpu05/rtl.f',
        'cores/cpu05/verification/backlog5-boot/results.json']
    names += [rel(OUT/n) for n in ('payload.S','payload.ld','payload.hex','payload.bin','payload.elf','payload.disasm','firmware-build.json')]
    names += ['cores/cpu05/firmware/cpu05.dtb']
    return {n:sha(ROOT/n) for n in sorted(set(names))}
def plan():
    cases=[(f'matrix-c{c}-r{r}',c,r,-1,3) for c,r in product(range(5),range(4))]
    cases += [(f'negative-c{c}-r{r}-s{s}',c,r,s,3) for c,r,s in product(range(1,5),range(4),range(3))]
    cases += [(f'repaired-r{r}',0,r,-1,7) for r in range(4)]
    return cases
OBS=re.compile(r'^HANDOFF_OBSERVATION stage=(\d+) region=(\d+) condition=(\d+) hart=([0-9a-f]{16}) dtb=([0-9a-f]{16}) initial_satp=([0-9a-f]{16}) current_satp=([0-9a-f]{16}) dtb_magic=([0-9a-f]{16}) data=([0-9a-f]{16}) rejected=(\d+) privilege=(\d+) order=(\d+)$',re.M)
END=re.compile(r'^CHECKED CPU05_HANDOFF condition=(\d+) region=(\d+) stages=3 region_reads=(\d+) device_requests=(\d+) walks=(\d+) events=(\d+) m=(\d+) s=(\d+) u=(\d+) checks=(\d+)$',re.M)
def parse(text,condition,region,strict=-1,code=0):
    observations=list(OBS.finditer(text));expected_stages=range(3 if strict<0 else strict+1)
    if len(observations)!=len(expected_stages) or text.count('HANDOFF_OBSERVATION')!=len(observations):raise ValueError('Incomplete/duplicate/malformed handoff observations')
    observed=[];last=-1;cells={}
    expected_mask=0 if condition==0 else 1 if condition==1 else 2 if condition==2 else 4
    initial_satp=1 if condition==3 else VM if condition==4 else 0
    pointer=0x80010008 if condition==2 else 0x80010000
    dtb=(ROOT/'cores/cpu05/firmware/cpu05.dtb').read_bytes()
    magic=int.from_bytes(dtb[8:12] if condition==2 else dtb[:4],'little')
    data=(0x1122334455667788,0x60,0xffffffffffffffff,0)[region]
    for match,stage in zip(observations,expected_stages):
        v=[int(x) for x in match.groups()[:3]]+[int(x,16) for x in match.groups()[3:9]]+[int(x) for x in match.groups()[9:]]
        expected=[stage,region,condition,int(condition==1),pointer,initial_satp,initial_satp if stage==0 else VM,magic,data,expected_mask,0 if stage==2 else 1]
        if v[:-1]!=expected or v[-1]<=last:raise ValueError('Independent ABI/data/privilege checker mismatch')
        last=v[-1];observed.append(v)
        for field,bit in zip(FIELDS,(1,2,4)):
            key=f'{MILESTONES[stage]}/{field}/{"wrong" if expected_mask&bit else "valid"}/{REGIONS[region]}'
            cells[key]=cells.get(key,0)+1
    if strict>=0:
        small.exact_rejection(text,code,f'CPU05_HANDOFF_REJECT stage={strict} region={region} mask={expected_mask}')
        if END.search(text):raise ValueError('Rejected handoff claimed success')
        return {'observations':observed,'cells':{}}
    if code!=0 or '%Fatal:' in text or '%Error:' in text:raise ValueError('Positive handoff run failed')
    final=list(END.finditer(text))
    if len(final)!=1 or len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:raise ValueError('Missing unique completed handoff run')
    counts=list(map(int,final[0].groups()))
    if counts[:4]!=[condition,region,3,0 if region==0 else 3] or min(counts[4:])<=0 or counts[5]!=sum(counts[6:9]) or counts[5]<=last:raise ValueError('Wrong exact handoff activity counts')
    return {'observations':observed,'counts':counts,'cells':cells}
def expected_cells():return {f'{m}/{f}/{v}/{r}' for m,f,v,r in product(MILESTONES,FIELDS,('valid','wrong'),REGIONS)}
def build(verilator,jobs):
    receipt=OUT/'build.json';current={n:sha(ROOT/n) for n in SOURCES};binary=ROOT/'build/cpu05/backlog/backlog5-handoff/sim'
    if receipt.exists() and binary.exists():
        r=json.loads(receipt.read_text())
        if r.get('source_hashes')==current and r.get('binary_sha256')==sha(binary):return binary,r
    binary,r=small.build(5,'backlog5-handoff',SOURCES,TOP,verilator,jobs,OUT)
    r['source_hashes']=current;r['verilator_version']=subprocess.check_output([verilator,'--version'],text=True).strip();write(receipt,r);return binary,r
def build_check(r):
    if r['source_hashes']!={n:sha(ROOT/n) for n in SOURCES}:raise ValueError('Stale actual SoC binary source')
    g=r['generation'];origin=Path(g[g.index('--Mdir')+1])
    if not origin.is_absolute() or not str(origin).endswith('/build/cpu05/backlog/backlog5-handoff'):raise ValueError('Wrong simulator origin')
    expected=[g[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module',TOP,*SOURCES,'--Mdir',str(origin),'-o','sim']
    if g!=expected or not re.fullmatch('[0-9a-f]{64}',r['binary_sha256']):raise ValueError('Wrong actual SoC build')
    c=r['compilation']
    if c!=['make','-C',str(origin),'-f','V'+TOP+'.mk','-j',c[6],'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(c[6])<1:raise ValueError('Wrong compilation')
    for key in ('build_log','link_log'):
        if sha(ROOT/r[key])!=r[key+'_sha256']:raise ValueError('Changed simulator build log')
    return str(origin/'sim')
def run(args):
    OUT.mkdir(exist_ok=True);firmware(args.gcc,args.objcopy,args.objdump);boot.check(5)
    before=inputs();binary,built=build(args.verilator,args.jobs);runs=[];cells={}
    for name,c,r,s,d in plan():
        cmd=[str(binary),f'+CONDITION={c}',f'+REGION={r}',f'+STRICT_STAGE={s}',f'+DELAY={d}'];log=OUT/(name+'.log')
        code=small.execute(cmd,log);measurement=parse(log.read_text(),c,r,s,code)
        for key,count in measurement['cells'].items():cells[key]=cells.get(key,0)+count
        runs.append({'name':name,'command':cmd,'exit_code':code,'log':rel(log),'log_sha256':sha(log),'binary_sha256':built['binary_sha256'],'observed':measurement})
        print('PASS CPU05 handoff '+name,flush=True)
    if inputs()!=before:raise ValueError('Handoff sources changed during actual execution')
    record={'schema_version':1,'cpu':5,'status':'pass','requirements_closed':['CPU05-V018'],'source_hashes':before,'build':built,'runs':runs,
       'cells':cells,'defined':len(expected_cells()),'unhit':sorted(expected_cells()-set(cells)),
       'external_boot_sha256':sha(boot.location(5)/'results.json'),
       'scope':'Actual CPU5 SoC 72-cell boot milestone x valid/wrong initial handoff field x physical RAM/device region. Incoming tuple is snapshotted on supervisor entry and retained through Sv39 and user execution; 48 strict refusals and four repaired runs. External OpenSBI/Linux through checked userspace is separately required. Finite contract values and milestones, no general firmware or ISA proof.'}
    write(OUT/'results.json',record);check();propose()
def check(record=None):
    firmware_check();external=boot.check(5)
    r=json.loads((OUT/'results.json').read_text()) if record is None else record
    if r.get('schema_version')!=1 or r.get('cpu')!=5 or r.get('status')!='pass' or r.get('requirements_closed')!=['CPU05-V018']:raise ValueError('Wrong handoff closure scope')
    if r['source_hashes']!=inputs() or r['external_boot_sha256']!=sha(boot.location(5)/'results.json') or external['status']!='pass':raise ValueError('Stale handoff/OS source archive')
    binary=build_check(r['build']);cells={}
    if len(r['runs'])!=len(plan()):raise ValueError('Incomplete execution inventory')
    for run,(name,c,region,s,d) in zip(r['runs'],plan()):
        log=OUT/(name+'.log');cmd=[binary,f'+CONDITION={c}',f'+REGION={region}',f'+STRICT_STAGE={s}',f'+DELAY={d}']
        if (run['name'],run['command'],run['log'],run['log_sha256'],run['binary_sha256'])!=(name,cmd,rel(log),sha(log),r['build']['binary_sha256']):raise ValueError('Wrong actual handoff execution provenance')
        observed=parse(log.read_text(),c,region,s,run['exit_code'])
        if run['observed']!=observed:raise ValueError('Changed measured handoff results')
        for key,count in observed['cells'].items():cells[key]=cells.get(key,0)+count
    if r['defined']!=72 or r['unhit'] or r['cells']!=cells or set(cells)!=expected_cells() or min(cells.values())<=0:raise ValueError('Incomplete mandatory handoff cross')
    print('PASS CPU05 handoff:72 measured cells,48 exact refusals,4 repaired runs; actual external Linux required',flush=True)
    return r
def propose():
    r=check();rows=json.loads((ROOT/'cores/cpu05/verification/requirements.json').read_text())['requirements']
    row=copy.deepcopy(next(x for x in rows if x['id']=='CPU05-V018'))
    row.update(status='checked',open=[],evidence=[{'kind':'coverage','path':rel(OUT/'results.json'),'detail':r['scope']}],
        interaction_evidence=[{'interaction':i,'path':rel(OUT/'results.json'),'required_cells':sorted(r['cells']),'hit_cells':sorted(r['cells'])} for i in row['required_interactions']])
    write(OUT/'proposed-rows.json',[row])
def self_test():
    r=check();variants=[]
    for field,value in [('status','incomplete'),('requirements_closed',['CPU05-G004']),('unhit',['missing']),('defined',71),('cells',{})]:
        v=copy.deepcopy(r);v[field]=value;variants.append(v)
    v=copy.deepcopy(r);v['source_hashes'][SELF]='0'*64;variants.append(v)
    v=copy.deepcopy(r);v['runs'].pop();variants.append(v)
    v=copy.deepcopy(r);v['runs'][0]['exit_code']=1;variants.append(v)
    v=copy.deepcopy(r);v['runs'][0]['observed']['observations'][0][3]=7;variants.append(v)
    v=copy.deepcopy(r);v['runs'][20]['exit_code']=0;variants.append(v)
    v=copy.deepcopy(r);v['external_boot_sha256']='0'*64;variants.append(v)
    for bad in variants:
        try:check(bad)
        except (ValueError,KeyError,TypeError):pass
        else:raise ValueError('Damaged handoff archive accepted')
    text=(OUT/'matrix-c0-r0.log').read_text();badlogs=[text.replace('stage=1','stage=0'),text.replace('hart=0000000000000000','hart=0000000000000001'),text.replace('data=1122334455667788','data=1122334455667789'),text+OBS.search(text).group(0)+'\n',text.replace('current_satp=8000000000080004','current_satp=0000000000000000'),text.replace('CHECKED CPU05_HANDOFF','INCOMPLETE')]
    for bad in badlogs:
        try:parse(bad,0,0)
        except ValueError:pass
        else:raise ValueError('Damaged raw handoff observations accepted')
    print(f'PASS CPU05 handoff damaged-evidence controls={len(variants)+len(badlogs)}')
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test','propose'])
    p.add_argument('--verilator',default='verilator');p.add_argument('--jobs',type=int,default=2)
    p.add_argument('--gcc',default='riscv64-linux-gnu-gcc');p.add_argument('--objcopy',default='riscv64-linux-gnu-objcopy');p.add_argument('--objdump',default='riscv64-linux-gnu-objdump');a=p.parse_args()
    if a.action=='run':run(a)
    elif a.action=='check':check()
    elif a.action=='self-test':self_test()
    else:propose()
