"""Reconcile the eight directed reset/physical-ownership cells without rerunning RTL."""
from hashlib import sha256
import importlib.util,json,re,sys
from pathlib import Path
root,archive=[Path(x).resolve() for x in sys.argv[1:]]
candidate='6468285166334f80b05d4eead917baf05ac46f52'
families={
 'reset-timer-entry-explore':[(1,1),(2,1)],
 'reset-timer-level':[(3,1)],
 'reset-timer-restore':[(4,1)],
 'reset-timer-entry-empty':[(1,0)],
 'reset-timer-explore-empty':[(2,0)],
 'reset-timer-drain-empty':[(3,0)],
 'reset-timer-restore-empty':[(4,0)],
}
dig=lambda p:sha256(p.read_bytes()).hexdigest()
def nums(l):return {k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',l)}
cells={}; links={}
for fam,sites in families.items():
 p=archive/fam
 if not (p/'receipt.json').exists():p=p/'portable' # native development layout
 receipt=json.loads((p/'receipt.json').read_text())
 assert receipt['tested_commit']==candidate
 for src in receipt['sources_order_and_sha256']:
    assert dig(root/src['path'])==src['sha256'],src['path']
 for k,v in receipt['test_driver_sha256'].items():assert dig(p/k)==v,(fam,k)
 links[fam]=dig(p/'receipt.json')
 spec=importlib.util.spec_from_file_location(fam,p/'verify.py')
 mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
 assert {(r['width'],r['seed']) for r in receipt['runs']}=={(w,s) for w in (4,6) for s in (1,42)}
 for r in receipt['runs']:
    w,s=r['width'],r['seed'];f=p/f'w{w}'/f'seed-{s}'
    log=f.with_suffix('.log'); txt=log.read_text()
    assert r['exit_code']==0 and f.with_suffix('.exit').read_text().strip()=='0'
    assert dig(log)==r['published_log_sha256']
    obs=mod.verify(txt,w,s);assert obs==r['observation']
    checks=[nums(l) for l in txt.splitlines() if l.startswith('CPU15_POLICY_RECOVERY_CASE ')]
    irq=obs['held_level']; irq=irq if isinstance(irq,list) else [irq]
    schedules=obs['scenario']; schedules=schedules if isinstance(schedules,list) else [schedules]
    assert len(checks)==len(irq)==len(schedules)==len(sites)
    for (state,owned),case,irqrow,sc in zip(sites,checks,irq,schedules):
        assert case['target_state']==state and case['architectural_records']==sc['records']==67
        assert case['duplicate_responses']==sc['stale']==irqrow['mret_count']==1
        assert sc['restore']<sc['local_reset']<irqrow['rearm']<=irqrow['irq']
        if not owned:
            assert sc['drained_trigger']<sc['restore']
        key=f'{state}:{owned}:{w}:{s}'
        assert key not in cells
        cells[key]={'state':state,'outstanding_at_reset':bool(owned),'width':w,'seed':s,'checked_retires':67,
                    'family':fam,'checker_observation':sc,'irq':irqrow}
assert len(cells)==32
assert sum(x['checked_retires'] for x in cells.values())==2144
print(json.dumps({'candidate':candidate,'scope':'Directed warm reset and held machine timer across 4 active states by physical owner at reset, 2 widths and 2 seeds. Not arbitrary source population or all reset behaviors.',
 'family_receipt_sha256':links,'cells':cells},indent=2))
