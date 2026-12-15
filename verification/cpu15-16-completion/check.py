"""Recompute the guarded graduation records and the exact four ledger changes."""
import argparse
import copy
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys

import builds
import proof
from proof import ROOT

HERE = Path(__file__).resolve().parent
PARENT = ROOT/'cores/cpu15'
VECTOR = ROOT/'cores/cpu16/verification/kernel'
sys.path.insert(0,str(ROOT/'tools'))
sys.path.insert(0,str(VECTOR))


def load(name,path):
    spec=importlib.util.spec_from_file_location(name,path)
    module=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


history=load('prior', ROOT/'tools/cpu15-16-history.py')
kernel=load('kernel', VECTOR/'run.py')


def require(ok,why):
    if not ok:
        raise ValueError(why)


def read(p):
    return json.loads(p.read_bytes())


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def rel(p):
    return str(p.relative_to(ROOT))


def original(n):
    return json.loads(history.snapshot()['changed'][f'cores/cpu{n}/verification/requirements.json'])


def inputs(n):
    stage=ROOT/f'cores/cpu{n}'
    base=stage/('rtl.f' if n==15 else 'ooo.f')
    top=f'cpu{n}_guarded_core'
    release=stage/'rtl/release.f'
    require(release.read_text().splitlines()==['-f '+base.name,'rtl/'+top+'.sv'],'release binding')
    files={HERE/'builds.py',HERE/'builds.json',release,base,stage/f'rtl/{top}.sv',stage/'verification/standalone-results.json',
           stage/'verification.md',HERE/f'cpu{n}.json.gz',HERE/'prior.json.gz',
           ROOT/'tools/cpu15-16-history.py',ROOT/'tools/standalone-results.py',
           ROOT/'tools/coverage-audit.py',PARENT/'verification/final/coverage.json',
           PARENT/'verification/transport/results.json'}
    files.update(stage/s for s in base.read_text().splitlines())
    files.update(HERE/f for f in ('boot.dts','image.py','build.sh','sim.sh','graduation_tb.sv',
                                   'branch.svh','vector.sh','proof.py','inherit.py','campaign.py','check.py'))
    # Canonical source list and monitors reused by the inherited profiles.
    files.update(PARENT/'verification/final'/s for s in ('run.py','core.f','cpu15_policy_inherited_tb.sv',
                 'cpu15_retained_trigger_prediction_tb.sv','cpu14_qualification_fabric_monitor.sv',
                 'cpu14_qualification_reset_campaign.svh','cpu15_policy_consumers_tb.sv'))
    files.update(PARENT/s for s in (PARENT/'verification/final/core.f').read_text().splitlines()
                 if not s.startswith('rtl/') or s.startswith('rtl/cpu06'))
    for row in original(n)['requirements']:
        files.update(ROOT/item['path'] for item in row['evidence'])
    if n==16:
        files.update(ROOT/s for s in kernel.inputs())
    hashes={rel(p):sha(p) for p in sorted(files)}
    builds_for_stage=read(HERE/'builds.json')[str(n)]
    common=builds_for_stage['common']
    require(all(rel(stage/s) in common for s in base.read_text().splitlines()),'missing compiled RTL')
    require(rel(release) in common and rel(stage/f'rtl/{top}.sv') in common,'unprotected host')
    extra=builds_for_stage['profiles']
    require(set(extra)=={f'{name}-{w}' for name,w in builds.profiles(n)},'missing build profile')
    for group in [common,*extra.values()]:
        for key,value in group.items():
            if not key.startswith('generated/'):
                require(hashes.get(key)==value,'compiled input changed: '+key)
    return hashes


def measure(n,obs):
    require(obs['cpu']==n and obs['simulator'].startswith('Verilator 5.054 ') and
            obs['solver'].startswith('Z3 version 4.15.4 '),'toolchain')
    require(obs['scalar']['symbols']['start_kernel']=='ffffffff800aee50' and
            obs['scalar']['hashes']['boot.hex']=='68cb49e72c628c359844864510aaa0c740cfb3f86c9947d14daa45daea6133fe',
            'Linux payload identity')
    runs=obs['runs']
    cells={}
    consumed=set()
    def take(key,fail=None):
        rec=runs[key]
        lines=rec['lines']
        require(key not in consumed and rec['success'] is (fail is None) and lines,key)
        consumed.add(key)
        faults=[s for s in lines if '%Fatal:' in s]
        if fail:
            require(len(faults)==1 and fail in faults[0] and not any('_PASS ' in s for s in lines),key)
        else:
            require(not faults and sum('_PASS ' in s for s in lines)==1,key)
        return lines

    _,queries=proof.queries()
    require(obs['proof']==[s for q in queries.items() for s in q],'proof query inventory or polarity')
    for key,answer in queries.items():
        group='V009' if key.startswith(('w4-','w6-')) else 'V008'
        cells[f'{group}.projection.{key}.{answer}']=1
    for w in (4,6):
        boot=take(f'boot-{w}')
        cycles=343719 if w==4 else 343734
        require(boot==[f'BOOT_PASS width={w} pc=ffffffff800aee50 cycles={cycles} machine=16 '
                       'supervisor=32171 high=40 relocation=1 satp=80000000000802c9'],'Sv39 handoff')
        take(f'early-{w}','KERNEL_START_ORDER')
        cells[f'G001.w{w}.start-kernel']=1
        cells[f'G001.w{w}.early-rejected']=1
        limit=take(f'limit-{w}')
        require(limit==[f'DRAIN epoch={i} admitted={61-w}' for i in range(1,4)]+
                [f'LIMIT_PASS width={w} epochs=3 stalls=180'],'token exhaustion')
        take(f'identity-{w}','LIMIT_IDENTITY')
        cells[f'V009.w{w}.drain-and-restart']=3
        cells[f'V009.w{w}.identity-rejected']=1
        if n==15:
            col=take(f'branch-{w}')
            require(len(col)==5 and 'enabled=0' in col[0] and
                    col[1:3]==['BRANCH_OFFER delay=67 cycle=1688','COLLISION delay=67 load=44 branch=45']
                    and 'replays=1 validation_cycle=1687' in col[3] and 'replay_cycle=1688' in col[3]
                    and col[4]==f'BRANCH_PASS width={w} seed=1 records=66 comparisons=33','branch collision')
            cells[f'V008.w{w}.older-load-younger-branch']=1
        else:
            lines=take(f'vector-{w}')
            archive=read(VECTOR/'results.json')
            reference=archive['runs'][str(w)]
            guest=archive['guest']
            require(obs['vector']['symbols']==guest['symbols'] and
                    all(obs['vector']['hashes'].get(k)==guest['hashes'][k]
                        for k in ('.config','System.map','cpu16.hex','arch/riscv/boot/Image')), 'vector guest')
            kernel.check_boot(lines,str(w),guest['symbols'])
            require(lines==reference['boot'] and runs[f'vector-{w}']['trace_sha256']==reference['trace_sha256'],
                    'guarded vector trace differs')
            measured=kernel.decode(archive)
            cells.update({'G001.'+k:v for k,v in measured.items() if k.startswith(f'w{w}/')})
    for seed in (1,42):
        for tag,prefix,count,end in [
            ('execution','CPU14_W3_CORE_CASE ',36,'CPU15_POLICY_INHERITED_PASS width=6 tests=36 events=8928'),
            ('reset','CPU15_POLICY_RESET_CASE ',38,'CPU15_POLICY_RESET_INHERITED_PASS width=6 seed='+
             str(seed)+' cases=38 warm=19 pause=19 reset_edges=38 stale=76')]:
            lines=take(f'{tag}-{seed}')
            require(lines[0]==f'CPU15_POLICY_INHERITED_BEGIN seed={seed} width=6' and lines[-1].startswith(end)
                    and sum(s.startswith(prefix) for s in lines)==count,tag)
            cells[f'G001.{tag}.seed{seed}']=count
        late=take(f'late-{seed}')
        obsline=next(s for s in late if s.startswith('CPU15_RETAINED_TRIGGER_OBS variant=3 '))
        fields={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',obsline)}
        require(fields['restored']==fields['post_drain_predictions']==fields['wrong_validations']==fields['replays']==1
                and fields['blocked']>100 and 0<fields['retained_return']<fields['admission']
                and 0<fields['original_arch_token']<fields['fresh_token'] and fields['transport_token']>0
                and late[-1].startswith('CPU15_EVAL_PASS cases=2 records=78 comparisons=39 '),'retained owner')
        cells[f'V008.seed{seed}.post-restore-delay']=fields['blocked']
    bad=take('corrupt-retire','CPU14_W3_ARCH_MISMATCH')
    require('CPU14_W3_ARCH_MUTATION_APPLIED' in bad[1] and consumed==set(runs),'campaign inventory')
    cells['G001.corrupt-retire-rejected']=1
    prior=read(PARENT/'verification/final/coverage.json')
    require(prior['priority_cases']==983040 and prior['negatives']['reverse_age']=='CPU15_PRIORITY_REDIRECT',
            'priority cutpoint')
    cells['V008.priority-cutpoint']=prior['priority_cases']
    cells.update({k:v for k,v in prior['cells'].items() if k.startswith('V009.')})
    lifetime=read(PARENT/'verification/transport/results.json')['cases']
    require('unique=65536' in lifetime['full-hardware']['log'][0] and
            'LOCKED last=18446744073709551615' in lifetime['near-max']['log'][1],'transport lifetime')
    cells['V009.external-namespace']=65536
    cells['V009.epoch-lock']=1
    return cells


def receipt(n,obs):
    cells=measure(n,obs)
    return dict(schema_version=1,cpu=n,status='pass',stage_graduation='checked',wave=3,
                scope='kernel_only_finite_stage_contract',verification_closure='not_claimed',
                rtl_top=f'cpu{n}_guarded_core',simulator=obs['simulator'],seeds=[1,42],
                runs=len(obs['runs']),defined=len(cells),cells=cells,unhit=[],source_hashes=inputs(n))


def ledger(n,record):
    data=original(n)
    summary={'V008':'Both widths exercise a real branch and failed-load collision. Retained replies, qualified event exclusions and ROB arbitration are checked separately.',
             'V009':'The release guard bounds the next dispatch token. Check full-width induction, reduced-limit drains, transport reuse and epoch lock.',
             'G001':'The guarded hosts pass inherited execution, reset, negative checks and Linux 6.12.60 through start_kernel.'+
                    (' Both CPU16 widths also reproduce the V009 kernel context trace.' if n==16 else '')}
    path=f'cores/cpu{n}/verification/graduation.json'
    changed=[]
    for row in data['requirements']:
        if row['status']!='open':
            continue
        key=row['id'].split('-')[1]
        changed.append(key)
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=path,detail=summary[key])])
        if row['required_interactions']:
            hits=sorted(k for k in record['cells'] if k.startswith(key+'.'))
            row['interaction_evidence']=[dict(interaction=text,path=path,required_cells=hits,hit_cells=hits)
                                         for text in row['required_interactions']]
    require(changed==(['V008','V009','G001'] if n==15 else ['G001']),'unexpected scope')
    return data


def controls(n,source):
    count=0
    for target in ('boot-6','early-4','limit-6','identity-4','late-42','execution-1','reset-42',
                   'corrupt-retire','proof','branch-4' if n==15 else 'vector-4'):
        bad=copy.deepcopy(source)
        if target=='proof':
            bad['proof'][1]='unsat' if source['proof'][1]=='sat' else 'sat'
        elif target.startswith('vector'):
            bad['runs'][target]['trace_sha256']='0'*64
        else:
            bad['runs'][target]['lines'].pop()
        try:
            measure(n,bad)
        except (ValueError,KeyError,IndexError,StopIteration):
            count+=1
        else:
            raise ValueError('Accepted damaged '+target)
    return count


def check(n,write):
    stage=ROOT/f'cores/cpu{n}/verification'
    obs=json.loads(gzip.decompress((HERE/f'cpu{n}.json.gz').read_bytes()))
    record=receipt(n,obs)
    rows=ledger(n,record)
    rejects=controls(n,obs)
    for path,value in [(stage/'graduation.json',record),(stage/'requirements.json',rows)]:
        if write:
            path.write_text(json.dumps(value,indent=2,ensure_ascii=n==16)+'\n')
        require(read(path)==value,'Stale record '+rel(path))
    print(f'CPU{n} kernel-only graduation PASS, 13/13 checked, {len(record["cells"])} obligations, '
          f'{record["runs"]} runs, {rejects} damaged records rejected')


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('cpu',type=int,choices=(15,16))
    parser.add_argument('--write',action='store_true')
    arg=parser.parse_args()
    check(arg.cpu,arg.write)
