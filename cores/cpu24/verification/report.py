"""Rebuild CPU24 evidence from observed SystemVerilog and SAT output."""
from hashlib import sha256
from pathlib import Path
import argparse
import json
import math
import itertools
import re
import subprocess

HERE=Path(__file__).resolve().parents[1]
V=HERE/'verification'
OBS=V/'observations.txt'
RESULT=V/'results.json'
REQ=V/'requirements.json'
PREFIX='cores/cpu24/'
PATTERN=re.compile(r'^(?:[A-Z0-9_]*_PASS|UVM_(?:WARNING|ERROR|FATAL) +:\s+\d+|W20_CELL|W20_TRANSLATE|G17_CELL|UVMBIN|POOL|MEASURE|BOUNDARY|K24_ENTRY|CLOCK_AUDIT|RESET_SOURCE|ISLAND_SAT|MUTANT_CAUGHT)\b')
GROUPS=('control','boundary','protection','matrix','litmus','scale','kernel','formal','system-lint','mutations','uvm','images','pools','inherit','recovery')

def extract(output):
    return [line for line in output.splitlines() if PATTERN.match(line)]

def capture():
    records=[]
    for target in GROUPS:
        print('Running',target,flush=True)
        run=subprocess.run(['make',target],cwd=HERE,text=True,stdout=subprocess.PIPE,check=True)
        records.extend(extract(run.stdout))
    return records

def fields(line):
    return {k:int(v) if v.isdecimal() else v for k,v in re.findall(r'(\w+)=(\w+)',line)}

def require(test,message):
    if not test: raise ValueError(message)

def analyze(lines):
    cells={}
    def allrows(marker):
        return [fields(s) for s in lines if s.split()[0]==marker]
    def one(marker):
        matches=allrows(marker)
        require(len(matches)==1,marker)
        return matches[0]
    def count(v,label,n):
        require(n>0,'Missing '+label)
        cell=f'V{v:03d}.{label}'
        require(cell not in cells,cell)
        cells[cell]=n
    c=one('CONTROL_PASS')
    require(c==dict(harts=128,frame_bits=13085,accepted=128,rejected=2176,power=112),'control')
    count(1,'directions_live_state_restart_irq',c['accepted'])
    count(2,'affinity_profile_rejections',c['rejected'])
    count(2,'hart_rom',c['harts'])
    count(4,'busy_wake_cross',c['power'])
    b=one('BOUNDARY_PASS')
    require(b['cases']==24 and b['accepted']==b['returned']==66,'endpoint schedules')
    count(5,'stopped_reset_occupancy',b['cases'])
    for t,pins,processes in [(4,338,474),(64,4598,6714)]:
        require(dict(tiles=t,pins=pins,processes=processes,inherited_async=t*14,new_async=0)
                in allrows('CLOCK_AUDIT'),'clock hierarchy')
        resets=[r for r in allrows('RESET_SOURCE') if r['tiles']==t]
        require(len(resets)==7 and all(r['count']==t*2 for r in resets),'reset inventory')
        count(5,f'clock_pins_{t}',pins)
    for bad,expected in [(0,'proved'),(1,'caught')]:
        require(dict(depth=14,reachable=10,mutant=bad,result=expected) in allrows('ISLAND_SAT'),'SAT')
        count(5,'bounded_'+expected,1)
    dma=one('DMA_PASS')
    require(dma==dict(allowed=65,denied=197,reassign=32,ceiling=65535),'aperture isolation')
    for label,n in dma.items():
        count(9,'dma_'+label,n if label!='ceiling' else 1)
    ctx=one('CONTEXT_PASS')
    require(ctx['tasks']==8 and ctx['words']==1576,'context')
    count(1,'register_words',ctx['words'])
    hand=allrows('HANDOFF_PASS')
    require(len(hand)==4,'coherent offload')
    for i,h in enumerate(hand):
        require((h['tasks'],h['vstart'],h['dma_reads'],h['writes'],h['macs'])==(8,1,8,4,8),'handoff')
        count(1,'resume_'+str(i),h['tasks'])
        count(3,'shared_vector_'+str(i),h['tasks'])
        count(11,'coherent_visible_'+str(i),h['writes'])
    require(len(allrows('WAKE_PASS'))==2,'power transitions')
    count(4,'coherence_and_dma',2)
    lit=allrows('MIXED_LITMUS_PASS')
    require(len(lit)==6,'mixed cores')
    require([item['divisor'] for item in allrows('POOL')]==[2,2,2,2,2,1,4,2,2,2,2],'rate order')
    require([item['big'] for item in allrows('POOL')]==[2]*7+[0,0,4,4],'pool order')
    for i,r in enumerate(lit):
        require(r['harts']==8 and r['amos']>=32 and r['messages']==8 and r['remote']>0,'atomic')
        count(3,f'atomic_schedule_{i}',r['amos'])
        if i>=4: count(12,f'homogeneous_{i}',r['messages'])
    require(one('MOVE_PASS')==dict(tiles=64,pre=256,post=128,generation=1,moves=1),'live move')
    count(3,'live_128',128)
    systems=allrows('SYSTEM_PASS')
    require([s['tiles'] for s in systems]==[64,64,4,4],'SMP')
    for row in systems[:2]:
        require(row['records']==1408 and row['grants']==384 and row['forwards']>0,'scale')
    entries=allrows('K24_ENTRY')
    for i,leader in enumerate((0,7)):
        r=systems[i+2]
        boot=entries[i*8:i*8+8]
        require(r['leader']==leader and r['walks']>0 and r['placements']==24 and
                sorted(a['h'] for a in boot)==list(range(8)) and boot[0]['h']==leader,'Sv39')
        count(3,f'linux_leader_{leader}',r['placements'])
    require(len(entries)==16 and 'IMAGE_PASS' in lines,'boot images')
    for severity,n in [('WARNING',2),('ERROR',0),('FATAL',0)]:
        summaries=[s.split() for s in lines if s.startswith('UVM_'+severity+' ')]
        require(summaries==[['UVM_'+severity,':',str(n)]],'UVM '+severity)
    require(one('UVM24_PASS')==dict(commands=128,cross=64,samples=2,peak=3),'UVM cross')
    bins=allrows('UVMBIN')
    require(len(bins)==64,'native UVM bin count')
    for c,m,n,k in itertools.product(range(4),range(1,3),range(1,3),range(1,5)):
        require(dict(ctx=c,m=m,n=n,k=k,count=2) in bins,'native UVM cross')
        count(8,f'ctx{c}_m{m}_n{n}_k{k}',2)
    metrics=[]
    rows=allrows('MEASURE')
    campaigns=allrows('MATRIX_PASS')
    sweeps=allrows('BOUNDARY')
    require(len(campaigns)==4 and len(rows)==208 and len(sweeps)==12,'matrix runs')
    for i,(tile,seed) in enumerate([(1,24),(1,702),(2,24),(2,702)]):
        run=campaigns[i]
        name=f'tile{tile}_seed{seed}'
        require(run['tile']==tile and run['commands']==(793 if tile==1 else 634) and
                run['stalls']>0 and run['fault_points']==(45 if tile==1 else 33),'recovery')
        samples=rows[52*i:52*(i+1)]
        for r in samples:
            m,n,k=r['m'],r['n'],r['k']
            require(r['tile']==tile and r['macs']==m*n*k and r['pack']==k*(m+n) and
                    r['bytes']==4*m*n+k*(m*math.ceil(n/tile)+n*math.ceil(m/tile)),'traffic')
        for pattern in range(4):
            for m,n,k in [(1,1,1),(3,5,7),(16,16,16)]:
                hits=sum((r['pattern'],r['m'],r['n'],r['k'])==(pattern,m,n,k) for r in samples)
                count(6,f'{name}_p{pattern}_{m}_{n}_{k}',hits)
        require({r['k'] for r in samples}==set(range(1,17)),'K sweep')
        count(6,name+'_outputs',run['checks'])
        count(7,name+'_shapes',len(samples))
        require(run['seed']==seed,'matrix seed')
        for group,field,expected in [(7,'invalid',16),(8,'fifo',2),(9,'revoke',8),(9,'page_faults',2)]:
            require(run[field]==expected,field)
            count(group,name+'_'+field,run[field])
        count(10,name+'_fault',run['fault_points'])
        for j,label in enumerate(('pause','abort','reset')):
            sweep=sweeps[i*3+j]
            require(sweep==dict(action=j,cycles=217 if tile==1 else 168),'boundary')
            count(10,name+'_'+label,sweep['cycles'])
        count(11,name+'_backpressure',run['stalls'])
        count(11,name+'_poll_irq',run['commands'])
        times=sorted(r['cycles'] for r in samples)
        metrics.append(dict(tile=tile,seed=seed,commands=run['commands'],outputs=run['checks'],
                       p95=times[math.ceil(.95*len(times))-1],p99=max(times),
                       tiny=samples[9],large=samples[11]))
        count(12,name+'_packing_and_dma',len(samples))
    workloads,walks,batch,vm=[],[],set(),set()
    workloads_cycles=[]
    pair_cycles=[]
    expected_vm={f'{kind}_{n}' for kind,total in [('fence',36),('join',36),('perm',192),
                  ('walk',18),('warm',8)] for n in range(total)}
    expected_work=set(itertools.product(range(2),range(7),(1,8,19)))
    for line in lines:
        marker=line.split()[0]
        r=fields(line)
        if marker=='G17_CELL':
            tag=(r['hart'],r['kernel'],r['n'])
            require(tag not in batch and min(r[k] for k in ['loops','records','cycles','requests'])>0,
                    'empty or repeated kernel')
            batch.add(tag)
            if r['hart']==0:
                pair_cycles.append(r['cycles'])
            else:
                require(pair_cycles[-1]==r['cycles'],'different pair finish times')
        elif marker=='G17_INHERITED_PASS':
            require(batch==expected_work and r['pairs']==21,'SMT workload coverage')
            workloads.append((r['compact'],r['seed']))
            workloads_cycles.append(dict(compact=r['compact'],seed=r['seed'],
                                          cycles=sum(pair_cycles),per_pair=pair_cycles))
            pair_cycles=[]
            count(3,f"smt_compact{r['compact']}_seed{r['seed']}",len(batch))
            batch.clear()
        elif marker=='W20_CELL':
            name=line.split()[1]
            require(name not in vm,'duplicate VM case')
            vm.add(name)
        elif marker=='W20_TRANSLATE':
            require(vm==expected_vm and r['queries']==r['completions']+r['kills']==540 and
                    min(r.values())>0,'VM accounting')
            walks.append(r['seed'])
            count(3,f"translation_seed{r['seed']}",len(vm))
            vm.clear()
    require(not vm and not batch and walks==[22,71,2026] and
            workloads==[(0,1),(0,42),(1,1),(1,42)],'inherited campaigns')
    recovery=allrows('RECOVERY_PASS')
    require(len(recovery)==6,'integrated recovery')
    for mode,row in enumerate(recovery):
        require(row['mode']==mode and row['cycles']>0,'recovery order')
        observed=tuple(row[k] for k in ('beats','committed','denials','results','lease','placement'))
        expected=[(13,4,0,3,3,0),(21,5,0,3,3,0),(21,5,0,3,1,0),(21,5,0,3,1,0),
                  (12,4,0,1,1,1),(22,5,1,2,1,2)]
        require(observed==expected[mode],'recovery accounting')
        count([9,9,10,10,3,9][mode],f'coherent_recovery_{mode}',row['beats'])
        count(11,f'cpu_poll_after_recovery_{mode}',row['results'])
    for check in ['CAPABILITY','QUIESCENCE','NUMERIC','TERMINAL','VISIBILITY']:
        require(lines.count('MUTANT_CAUGHT '+check)==1,'mutation '+check)
        count(12,check,1)
    # Sensitivity model only. Each paired workload is a separate cold phase.
    # Use that phase's observed time on each tile as an oracle for the choice.
    placement=[]
    for i,seed in enumerate([1,42]):
        times=[workloads_cycles[i]['per_pair'],workloads_cycles[i+2]['per_pair']]
        for threshold in (0,16,64):
            current=1
            switches=elapsed=0
            for j in range(21):
                if times[current][j]-times[1-current][j]>threshold:
                    current=1-current
                    switches+=1
                elapsed+=times[current][j]
            placement.append(dict(seed=seed,threshold=threshold,switches=switches,
                                  cost0=elapsed,cost32=elapsed+32*switches,
                                  cost256=elapsed+256*switches))
    return cells,dict(matrix=metrics,systems=systems,context=ctx,litmus=lit,handoff=hand,
                      placement_model=placement,recovery=recovery,
                      paired_workloads=workloads_cycles)

def check_inputs():
    lists={}
    for f in HERE.glob('*.f'):
        paths=f.read_text().splitlines()
        require(paths and len(set(paths))==len(paths),f.name)
        for entry in paths:
            p=HERE/entry
            require(p.resolve()==p and p.is_relative_to(HERE) and p.is_file()
                    and p.suffix=='.sv',entry)
            for inc in re.findall(r'`include\s+"([^"]+)"',p.read_text()):
                if inc=='uvm_macros.svh': continue
                q=HERE/inc
                require(q.resolve()==q and q.is_relative_to(HERE) and q.is_file(),inc)
        lists[f.stem]=paths
    rtl=lists['rtl']
    require(set(rtl)=={str(p.relative_to(HERE)) for p in (HERE/'rtl').rglob('*.sv')},'RTL inventory')
    origins=json.loads((V/'origins.json').read_text())
    require(set(origins['rtl'])==set(rtl),'baseline source map')
    for path,entry in origins['rtl'].items():
        if entry['kind']=='new':
            require(path.startswith('rtl/cpu24_'),'unexpected new source')
        else:
            same=entry['sha256']==sha256((HERE/path).read_bytes()).hexdigest()
            require(entry['kind']==('copy' if same else 'adapted'),'incorrect provenance '+path)
    for name in ('cpu','cluster','matrix'):
        require([p for p in rtl if p in lists[name]]==lists[name],name)
    require(lists['fast']==lists['matrix']+['tb/cpu24_matrix_tb.sv'],'fast')
    require(lists['uvm']==lists['matrix']+['verification/uvm/cpu24_uvm_top.sv'],'uvm')

def omissions(lines):
    markers=sorted({line.split()[0] for line in lines})
    for marker in markers:
        partial=lines.copy()
        partial.remove(next(line for line in lines if line.split()[0]==marker))
        try:
            analyze(partial)
        except (ValueError,KeyError,IndexError):
            continue
        raise ValueError('unnoticed missing observation '+marker)
    return len(markers)

def hashes():
    paths=[HERE/n for n in ('Makefile','tops.mk','verification.md')]
    paths+=list(HERE.glob('*.f'))
    for folder in ('rtl','kernel','tb','verification'):
        paths += [p for p in (HERE/folder).rglob('*') if p.is_file() and
                  p.suffix in {'.sv','.svh','.S','.sh','.hex','.py','.mk','.c'}]
    paths.extend([HERE/'kernel/pinned.json',HERE/'contract.md',V/'origins.json',OBS])
    return {PREFIX+str(p.relative_to(HERE)):sha256(p.read_bytes()).hexdigest() for p in sorted(paths)}

def bind(cells):
    plan=json.loads(REQ.read_text())
    require([r['id'] for r in plan['requirements']]==
            [f'CPU24-V{i:03d}' for i in range(1,13)]+['CPU24-G001'],'scenario inventory')
    for r in plan['requirements']:
        key=r['id'].split('-')[1]
        if key=='G001':
            require(r['status']=='open','CPU23 sync is still pending')
            r['open']=['After synchronization, attach CPU23 host/guest and IOMMU interfaces, run inherited regression and repeat mixed-core workloads with guest DMA.']
            continue
        names=sorted(k for k in cells if k.startswith(key+'.'))
        require(names,key)
        r['status']='checked'
        r['open']=[]
        path=PREFIX+'verification/results.json'
        r['evidence']=[r['evidence'][0],dict(kind='coverage',path=path,detail='Finite CPU22-based configuration and measured interactions documented in validation.md.')]
        require(len(r['required_interactions'])==1,'unexpected interaction')
        r['interaction_evidence']=[dict(interaction=r['required_interactions'][0],path=path,
                                 required_cells=names,hit_cells=names)]
    return plan

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--replay',action='store_true',help='execute every component again and compare with archive')
    parser.add_argument('--record',action='store_true',help='bind the complete observations file to this version')
    args=parser.parse_args()
    check_inputs()
    lines=OBS.read_text().splitlines()
    if args.replay:
        require(capture()==lines,'replay disagrees with archive')
    cells,metrics=analyze(lines)
    negatives=omissions(lines)
    record=dict(cpu=24,wave=3,stage_graduation='open',verification_closure='not_claimed',
                scope='CPU22-based heterogeneous system and aperture-protected coherent matrix offload',
                tools=dict(verilator='5.054',uvm='2020.3.2',pyslang='12.2.0',pyosys='0.71.post40'),
                omission_checks=negatives,status='pass',baseline='6f9f5e03cb1907c19af8ea090d0b160dfca55e7e',
                source_hashes=hashes(),cells=cells,defined=len(cells),unhit=[],metrics=metrics)
    plan=bind(cells)
    if args.record:
        RESULT.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n')
        REQ.write_text(json.dumps(plan,indent=2)+'\n')
    require(json.loads(RESULT.read_text())==record,'stale evidence')
    require(json.loads(REQ.read_text())==plan,'manifest disagrees with observations')
    print(f'CPU24_ARCHIVE_PASS cells={len(cells)} sources={len(record["source_hashes"])} omissions={negatives} checks=12 deferred=G001')

if __name__=='__main__':
    main()
