#!/usr/bin/env python3
"""Retain and check completed external OS runs; a partial boot never closes G009."""
from __future__ import annotations
import argparse,copy,hashlib,json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
PATTERN=re.compile(r'^CHECKED BACKLOG5_LINUX cpu=(\d+) harts=(\d+) cycles=(\d+) events=(\d+)/(\d+) user=(\d+)/(\d+) supervisor=(\d+)/(\d+) traps=(\d+)/(\d+)$',re.M)
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def location(cpu):return ROOT/f'cores/cpu{cpu:02}/verification/backlog5-boot'
def parse(cpu,text):
    text=text.replace('\r','');matches=list(PATTERN.finditer(text))
    harts=1 if cpu==5 else 2
    if len(matches)!=1 or '%Fatal:' in text or '%Error:' in text or 'watchdog' in text.lower():
        raise ValueError('External OS run is incomplete or failed')
    fields=list(map(int,matches[0].groups()))
    if fields[:2]!=[cpu,harts] or fields[2]<=0:raise ValueError('Wrong CPU/guest result')
    kernel=text.find('Linux version 6.12.60');init=text.find('Run /init as init process')
    mark='CPU_BOOT_LINUX_USER_OK' if harts==1 else 'CPU_BOOT_SMP_SHARED_OK'
    result=text.find(mark)
    if not 0<=kernel<init<result<matches[0].start():raise ValueError('Missing ordered Linux/init/workload evidence')
    if 'CPU_BOOT_LINUX_USER_FAIL' in text or 'CPU_BOOT_SMP_SHARED_FAIL' in text:raise ValueError('Guest rejected its result')
    for h in range(harts):
        if fields[5+h]<=1000 or fields[7+h]<=1000 or fields[3+h]<fields[5+h]+fields[7+h] or fields[9+h]<=0:
            raise ValueError('Missing per-hart architecture observations')
    if harts==1 and any(fields[i] for i in [4,6,8,10]):raise ValueError('Unexpected second hart on CPU5')
    progress=[tuple(map(int,m)) for m in re.findall(r'^BOOT_PROGRESS cpu=(\d+) hart=(\d+) cycles=(\d+) events=(\d+) pc=[0-9a-f]+ user=(\d+)$',text,re.M)]
    if not progress:raise ValueError('Missing retirement progression')
    last={}
    for c,h,cycle,event,user in progress:
        if c!=cpu or h>=harts or cycle>fields[2] or event>fields[3+h] or user>fields[5+h]:raise ValueError('Invalid progress identity/count')
        if h in last and (cycle<=last[h][0] or event<=last[h][1]):raise ValueError('Nonmonotonic retirement progression')
        last[h]=(cycle,event)
    return {'cpu':cpu,'harts':harts,'cycles':fields[2],'events':fields[3:5],'user_events':fields[5:7],
            'supervisor_events':fields[7:9],'traps':fields[9:11]}
def cells(cpu):
    c={'external/opensbi-linux-image':1,'kernel/banner':1,'kernel/init-entry':1,'guest/checked-result':1}
    for h in range(1 if cpu==5 else 2):
        c.update({f'hart{h}/supervisor-retirement':1,f'hart{h}/user-retirement':1,f'hart{h}/sv39':1})
    if cpu!=5:c.update({'smp/secondary-hart-started':1,'smp/affinity-getcpu-checked':1,'smp/shared-atomic-1024':1})
    else:c['userspace/uname-result-checked']=1
    return c
def inputs(cpu):
    out=location(cpu);h=1 if cpu==5 else 2;guest=ROOT/f'verification/backlog5/boot/guest{h}'
    paths=[Path(__file__),ROOT/'tools/cpu05-10-backlog5-boot.py',ROOT/'verification/backlog5/boot/build-guest.sh',out/'board.sv',out/'tb.sv',out/'driver.cpp',out/'kernel.config',out/'console.log',out/'build-record.json']
    paths += [ROOT/f'cores/cpu{cpu:02}'/s for s in (ROOT/f'cores/cpu{cpu:02}/rtl.f').read_text().splitlines() if s.strip()]
    paths += [p for p in guest.rglob('*') if p.is_file()]
    if cpu!=5:paths+=list(out.glob('backlog5_boot_*.sv'))
    return {rel(p):sha(p) for p in sorted(set(paths))}
def check(cpu,record=None):
    out=location(cpu);r=json.loads((out/'results.json').read_text()) if record is None else record
    if r.get('status')!='pass' or r.get('cpu')!=cpu or r.get('requirements_closed')!=[f'CPU{cpu:02}-G009']:
        raise ValueError('External OS record cannot close unrelated requirements')
    if r['source_hashes']!=inputs(cpu):raise ValueError('Stale boot archive inputs')
    log=(out/'console.log').read_text();observed=parse(cpu,log)
    if observed!=r['observed'] or r['cells']!=cells(cpu) or r['defined']!=len(cells(cpu)) or r['unhit']:
        raise ValueError('Wrong boot observations/obligations')
    build=json.loads((out/'build-record.json').read_text())
    for name,value in build['source_hashes'].items():
        if sha(ROOT/name)!=value:raise ValueError('Stale actual simulator input: '+name)
    if build['cpu']!=cpu or r['execution']['returncode']!=0 or r['execution']['status']!='pass':raise ValueError('Unsuccessful actual execution')
    if r['execution']['build']!=build or r['execution']['log_sha256']!=sha(out/'console.log'):raise ValueError('Execution/build/log mismatch')
    argv=r['execution']['command'];h=1 if cpu==5 else 2
    if len(argv)!=5 or Path(argv[0]).name!='boot' or not argv[1].endswith(f'/cpu_backlog5_{h}/firmware/fw_payload.bin') or not argv[2].startswith('+IMAGE_BYTES=') or not argv[3].startswith('+DTB=') or not argv[4].startswith('+MAX_CYCLES='):
        raise ValueError('Changed actual run command')
    for field in ('firmware_sha256','dtb_sha256','kernel_sha256'):
        if not re.fullmatch('[0-9a-f]{64}',r['execution'][field]):raise ValueError('Missing external image identity')
    config=(out/'kernel.config').read_text()
    for required in ('CONFIG_MMU=y','CONFIG_BINFMT_ELF=y','CONFIG_BLK_DEV_INITRD=y','CONFIG_RISCV_SBI=y'):
        if required not in config.splitlines():raise ValueError('Wrong configured kernel')
    if cpu!=5 and ('CONFIG_SMP=y' not in config.splitlines() or 'CONFIG_NR_CPUS=2' not in config.splitlines()):raise ValueError('Not a two-hart kernel')
    print(f"PASS CPU{cpu} external Linux: {observed['cycles']} cycles; user retirements {observed['user_events']}; G009 only")
    return r
def archive(cpu,execution,guest):
    out=location(cpu);run=json.loads((execution/'run.json').read_text());build=json.loads((execution/'build.json').read_text())
    if run.get('status')!='pass' or run['returncode']!=0 or run['build']!=build:raise ValueError('Cannot archive incomplete OS qualification')
    for p,value in build['source_hashes'].items():
        if sha(ROOT/p)!=value:raise ValueError('Execution used different source: '+p)
    raw=(execution/'run.log').read_bytes()
    if hashlib.sha256(raw).hexdigest()!=run['log_sha256']:raise ValueError('Original raw log changed')
    observed=parse(cpu,raw.decode())
    (out/'console.log').write_bytes(raw)
    (out/'build-record.json').write_text(json.dumps(build,sort_keys=True,indent=2)+'\n')
    (out/'kernel.config').write_bytes((guest/'kernel/.config').read_bytes())
    c=cells(cpu)
    record={'schema_version':1,'cpu':cpu,'status':'pass','requirements_closed':[f'CPU{cpu:02}-G009'],
      'observed':observed,'execution':run,'source_hashes':inputs(cpu),'cells':c,'defined':len(c),'unhit':[],
      'scope':'Cold boot of the actual stage RTL using OpenSBI1.6 and Linux6.12.60 through checked userspace. CPUs6-10 additionally require affinity/getcpu and shared atomics on both harts. No general ISA, formal, physical timing or whole-stage graduation claim.'}
    (out/'results.json').write_text(json.dumps(record,sort_keys=True,indent=2)+'\n');check(cpu)
    rows=json.loads((ROOT/f'cores/cpu{cpu:02}/verification/requirements.json').read_text())['requirements']
    row=copy.deepcopy(next(r for r in rows if r['id']==f'CPU{cpu:02}-G009'))
    row.update(status='checked',open=[],evidence=[{'kind':'coverage','path':rel(out/'results.json'),'detail':record['scope']}],
      interaction_evidence=[{'interaction':i,'path':rel(out/'results.json'),'required_cells':sorted(c),'hit_cells':sorted(c)} for i in row['required_interactions']])
    (out/'proposed-rows.json').write_text(json.dumps([row],sort_keys=True,indent=2)+'\n')
def self_test(cpu):
    r=check(cpu);variants=[]
    for field,value in [('status','incomplete'),('requirements_closed',[f'CPU{cpu:02}-G007']),('unhit',['missing']),('defined',0),('cells',{})]:
        x=copy.deepcopy(r);x[field]=value;variants.append(x)
    for field,value in [('returncode',1),('status','incomplete'),('log_sha256','0'*64),('command',['boot'])]:
        x=copy.deepcopy(r);x['execution'][field]=value;variants.append(x)
    x=copy.deepcopy(r);x['observed']['user_events'][0]=0;variants.append(x)
    x=copy.deepcopy(r);x['source_hashes'][f'cores/cpu{cpu:02}/rtl.f']='0'*64;variants.append(x)
    for x in variants:
        try:check(cpu,x)
        except (ValueError,KeyError,TypeError):pass
        else:raise ValueError('Damaged OS record accepted')
    text=(location(cpu)/'console.log').read_text();damaged=[text.replace('Linux version 6.12.60','firmware banner'),text.replace('Run /init as init process','starting firmware'),
       text.replace('CPU_BOOT_LINUX_USER_OK','CPU_BOOT_LINUX_USER_FAIL').replace('CPU_BOOT_SMP_SHARED_OK','CPU_BOOT_SMP_SHARED_FAIL'),
       text+'\n%Fatal: terminal failure\n',text+PATTERN.search(text).group(0)+'\n',re.sub(r'user=\d+/\d+ supervisor=', 'user=0/0 supervisor=',text)]
    for x in damaged:
        try:parse(cpu,x)
        except ValueError:pass
        else:raise ValueError('Damaged OS console accepted')
    print(f'PASS CPU{cpu} boot damaged-evidence controls={len(variants)+len(damaged)}')
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['archive','check','self-test']);p.add_argument('--cpu',type=int,choices=range(5,11),required=True)
    p.add_argument('--execution',type=Path);p.add_argument('--guest',type=Path);a=p.parse_args()
    if a.action=='archive':
        if not a.execution or not a.guest:p.error('archive requires --execution and --guest')
        archive(a.cpu,a.execution.resolve(),a.guest.resolve())
    elif a.action=='check':check(a.cpu)
    else:self_test(a.cpu)
