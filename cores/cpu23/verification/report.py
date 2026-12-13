"""Recompute the CPU23 finite regression ledger from captured SV/tool records."""
import argparse
import hashlib
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
RESULT = HERE / 'verification/results.json'
PLAN = HERE / 'verification/requirements.json'
LOGS = ('checks', 'proofs', 'mutations-final', 'uvm-final', 'litmus-final',
        'reset', 'scale-final', 'migrate-final', 'host0', 'host7', 'guest0',
        'linuxdma', 'paired', 'hardware', 'upstream')
KEEP = re.compile(r'^(?:[A-Z0-9_]+_PASS |IMAGE_PASS$|W20_TRANSLATE |CPU23_BOOT |'
                  r'HOST_KERNEL |K22_ENTRY |MUTANT_REJECTED |(?:LOCAL|BOUNDARY)_SAT |'
                  r'UVM_(?:ERROR|FATAL|WARNING) +:|PASS CPU2[23] )')


def require(ok, what):
    if not ok:
        raise ValueError(what)


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def inputs():
    paths = [HERE/'Makefile', HERE/'tops.mk', HERE/'verification.md', HERE/'contract.md',
             HERE/'verification/origins.json', HERE/'kernel/pinned.json', *HERE.glob('*.f')]
    for name in ['rtl', 'tb', 'kernel', 'verification']:
        paths.extend(p for p in (HERE/name).rglob('*')
                     if p.suffix in {'.sv', '.svh', '.mk', '.S', '.sh', '.hex', '.c', '.py'})
    return {'cores/cpu23/'+str(p.relative_to(HERE)): sha(p) for p in paths}


def lineage():
    ref = json.loads((HERE/'verification/origins.json').read_text())
    base = HERE.parent/'cpu22'
    files = ref['inputs']
    require(len(files)==85 and sum(x['adapted'] for x in files.values())==5, 'baseline')
    local = set((HERE/'rtl.f').read_text().split())
    for old, row in files.items():
        require(row['local'] in local and (sha(HERE/row['local'])!=row['sha256'])==row['adapted'], old)
        if base.is_dir():
            require(sha(base/old)==row['sha256'], old+' upstream changed')
    if base.is_dir():
        require(sha(base/'verification/results.json')==ref['record'], 'CPU22 evidence changed')
    return ref['record']


def capture(folder):
    logs = {}
    for key in LOGS:
        lines = (folder/(key+'.log')).read_text().splitlines()
        require(not any(re.search(r'%Error|%Fatal|Traceback|make(?:\[\d+\])?: \*\*\*', x) for x in lines),
                key+' failed')
        logs[key] = [x for x in lines if KEEP.match(x)]
    return logs


def rows(log, key):
    return [{a:int(b) for a,b in re.findall(r'(\w+)=\s*(\d+)\b', x)}
            for x in log if x.startswith(key+' ')]


def one(log, key):
    found = rows(log, key)
    require(len(found)==1, key+' multiplicity')
    return found[0]


def measure(log):
    require(set(log)==set(LOGS) and all(log.values()), 'missing campaign')
    cells = {}
    def hit(what, count):
        require(type(count) is int and count>0 and what not in cells, what)
        cells[what] = count
    tests = log['checks']
    mmu = rows(tests,'MMU_PASS')
    require([(r['entries'],r['seed']) for r in mmu]==[(2,23),(2,2718),(8,23),(8,2718)],'MMU profiles')
    for r in mmu:
        name = f".n{r['entries']}.s{r['seed']}"
        require(r['tests']==7943 and r['ok']+r['vs']+r['g']+r['implicit']==r['tests']-64 and
                r['matrix']==294 and r['levels']==45 and r['implicit']==27 and
                r['identities']==8 and r['fence_cases']==45, 'MMU matrix')
        require(r['small_reads']==240 and r['huge_reads']==80 and
                (r['hits'],r['reads'])==((0,960) if r['entries']==2 else (56,120)), 'walk amplification')
        for group,field in [('V001','matrix'),('V002','levels'),('V003','identities'),('V004','fence_cases')]:
            hit(group+name+'.'+field,r[field])
    trap=one(tests,'TRAP_PASS')
    require(trap==dict(cases=36, VS=6, HS=18, M=12),'trap delegation')
    for name in ('VS','HS','M'):
        hit('V002.trap.'+name,trap[name])
    ios,revokes,races=(rows(tests,k) for k in ('IO_PASS','REVOCATION_PASS','RACES_PASS'))
    require(len(ios)==len(revokes)==len(races)==4 and [r['seed'] for r in ios]==[23,71,2718,8191],'IO seeds')
    for io,rev,race in zip(ios,revokes,races):
        name = '.s'+str(io['seed'])
        require(io['issued']==io['retired_or_cancelled']==184 and io['denied']==92 and
                io['old_writes']==9 and io['revoke_cycles']>13 and io['dma_cycles']>0, 'IO ownership')
        require(race==dict(rings=32,aliases=16,resets=4) and rev['cases']==8 and
                rev['cold_cycles']>rev['hot_cycles']>0 and rev['single']>rev['batch']>0, 'IO interactions')
        hit('V005.ring'+name,race['rings'])
        hit('V006.revoke'+name,rev['cases'])
        hit('V007.descriptor'+name,race['aliases'])
        hit('V011.dma_reset'+name,race['resets'])
    aia=one(tests,'AIA_PASS')
    require(aia['files']==aia['rebound']==16 and aia['checks']==298 and
            aia['source_modes']==5 and aia['source_cross']==20,'interrupt coverage')
    hit('V008.assignments',aia['rebound'])
    hit('V009.sources',aia['source_cross'])
    busy=one(tests,'PRESSURE_PASS')
    require(busy['walks']==busy['DMA']==busy['MSI']==128 and busy['CQ']==112 and busy['FQ']==7,'pressure')
    for field in ['full','overlap','held']:
        hit('V010.'+field,busy[field])
    resets=log['reset']
    normal,restart=rows(resets,'DEVICE_PASS')
    require(normal==restart and normal['IO_reads']==16 and normal['IO_writes']==2 and
            normal['PTE']==6 and normal['interrupt_latency']>0,'device replay')
    require(one(resets,'RESET_PASS')==dict(inflight=1,pending=1,retained=1),'reset point')
    hit('V011.full_system',len(rows(resets,'RESET_PASS')))
    hit('V008.device',len(rows(resets,'DEVICE_PASS')))
    uvm=log['uvm-final']
    require(one(uvm,'UVM23_PASS')==dict(dma=256,cross=16,samples=16,commands=33),'native UVM')
    for label in ['UVM_ERROR','UVM_FATAL']:
        require(any(re.fullmatch(label+r'\s+:\s+0',line) for line in uvm),label)
    hit('V005.uvm_cross',one(uvm,'UVM23_PASS')['cross'])
    for marker in ('intersection checker=permission expected=', 'vmid checker=translation got=',
                   'completion checker=completion ordering', 'ral checker=RAL offset=76',
                   'native_cqcsr checker=RAL mismatch'):
        hit('V012.'+marker.split()[0],(log['mutations-final']+uvm).count('MUTANT_REJECTED '+marker))
    require('IMAGE_PASS' in tests and any(x.startswith('PASS CPU23 integrated 64-tile hardware view, ')
            and x.endswith('top cpu23_system') for x in log['hardware']), 'image or hardware')
    require(any(x.startswith('PASS CPU22 finite profile, 877 measured cells') for x in log['upstream']), 'upstream')
    require([x['seed'] for x in rows(tests,'G17_INHERITED_PASS') if x['pairs']==21]==[1,42], 'SMT workload')
    require([x['seed'] for x in rows(tests,'W20_TRANSLATE') if x['queries']==x['completions']+x['kills']==540
             and x['restarts']>0]==[22,71,2026], 'shared walks')
    require('BOUNDARY_SAT routing=proved decoder=proved' in log['proofs'], 'SAT')
    for width in [4,16]:
        for mutant,expected in [(0,'proved'),(1,'caught')]:
            require(f'LOCAL_SAT width={width} depth=13 witness=11 mutant={mutant} outcome={expected}'
                    in log['proofs'], 'local proof')
    mem=one(log['litmus-final'],'LITMUS_PASS')
    require(mem['harts']==mem['messages']==8 and mem['amos']>=32 and mem['remote']>0 and
            (mem['sb'] | mem['sb']>>4)&15==15, 'litmus')
    for name in ['scale-final','migrate-final']:
        s=one(log[name],'SYSTEM_PASS')
        require(s['tiles']==64 and s['records']==1408 and s['grants']==384 and
                s['remote']==288 and s['local']==96 and s['forwards']>0, 'scale')
        hit('G001.'+name,s['records'])
    require(one(log['migrate-final'],'MOVE_PASS')==dict(tiles=64,pre=256,post=128,generation=1,moves=1),'migration')
    for name in ['host0','host7','guest0','linuxdma','paired']:
        t = log[name]
        system=one(t,'SYSTEM_PASS')
        events=one(t,'CPU23_BOOT')
        vs=name not in ('host0','host7')
        leader=7 if name=='host7' else 0
        require(system['tiles']==4 and system['placements']==24 and system['walks']>0 and
                system['leader']==leader and system['grants']==system['local']+system['remote']
                and system['forwards']>0, name+' topology')
        entries=rows(t,'K22_ENTRY')
        require(sorted(row['h'] for row in entries)==list(range(8)) and entries[0]['h']==leader,
                name+' hart set')
        require(events['guest']==int(vs) and events['guest_faults']==events['sbi']==8*int(vs) and
                (events['g_root_reads']>0)==vs, name+' exit profile')
        if name in ('linuxdma','paired'):
            d=one(t,'DRIVER_PASS')
            require(d['sbi_cycles']>0 and d['transfer_cycles']>0 and d['commands']==2 and d['pte']==6,
                    name+' guest device')
        hit('G001.'+name,len(entries))
    pair=one(log['paired'],'PAIRED_PASS')
    require(pair['HS']==one(log['paired'],'HOST_KERNEL')['cycle'] and
            pair['HS']<pair['launch']<pair['VS'] and pair['returns']==3 and pair['denied']==8,
            'paired HS/VS run')
    return cells


def build(log):
    hits = measure(log)
    return dict(cpu=23, status='pass', wave=3, stage_graduation='checked',
                scope='declared_finite_stage_contract', verification_closure='not_claimed',
                cpu22_results_sha256=lineage(), source_hashes=inputs(), transcripts=log,
                tools=dict(verilator='5.054',uvm='2020.3.2 NO_DPI',pyosys='0.71.post40'),
                defined=len(hits), unhit=[], cells=hits)


def manifest(hits):
    plan = json.loads(PLAN.read_text())
    refs = ['mmu', 'mmu trap', 'mmu', 'mmu', 'io uvm pressure', 'io device', 'io',
            'aia device', 'aia', 'pressure', 'mmu io aia device', 'rtl-mutation ral-negative', 'regress']
    path = 'cores/cpu23/verification/results.json'
    for row,targets in zip(plan['requirements'],refs,strict=True):
        key = row['id'].split('-')[1]
        labels = sorted(k for k in hits if k.startswith(key+'.'))
        require(labels,key+' empty')
        row.update(status='checked',open=[],evidence=[row['evidence'][0],
                   dict(kind='coverage', path=path, detail='CPU23 finite profile. Replay make '+targets+
                        '. See validation.md for the stimulus, counters and exclusions.')],
                   interaction_evidence=[dict(interaction=x,required_cells=labels,hit_cells=labels,path=path)
                                         for x in row['required_interactions']])
    return plan


def save(path,data):
    path.write_text(json.dumps(data,indent=2,sort_keys=True)+'\n')


def main():
    cli=argparse.ArgumentParser()
    group=cli.add_mutually_exclusive_group()
    group.add_argument('--record',type=Path)
    group.add_argument('--compare',type=Path)
    args=cli.parse_args()
    if args.record:
        record=build(capture(args.record))
        updated=manifest(record['cells'])
        save(RESULT,record)
        save(PLAN,updated)
    saved=json.loads(RESULT.read_text())
    require(saved==build(saved['transcripts']), 'stale source or changed results')
    require(manifest(saved['cells'])==json.loads(PLAN.read_text()), 'requirements inconsistent')
    if args.compare:
        require(saved==build(capture(args.compare)), 'replay differs')
    for key in LOGS:
        broken=dict(saved['transcripts'])
        del broken[key]
        try:
            measure(broken)
        except ValueError:
            continue
        raise ValueError('accepted omitted '+key)
    print(f"PASS CPU23 finite profile, {len(saved['cells'])} aggregate checks, {len(LOGS)} omission negatives")


if __name__=='__main__':
    main()
