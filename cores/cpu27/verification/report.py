"""Reconcile canonical CPU27 observations and all source and coverage bindings."""
from pathlib import Path
from hashlib import sha256
import json
import re

BASE = Path(__file__).resolve().parents[1]
PREFIX = 'cores/cpu27/'
V = BASE/'verification'


def require(ok, message):
    if not ok:
        raise ValueError(message)


def load(path):
    return json.loads(path.read_text())


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def inputs():
    yield from [BASE/'Makefile', BASE/'verification.md', BASE/'contract.md']
    yield from BASE.glob('*.f')
    for folder in ['rtl', 'tb', 'verification', 'kernel']:
        for path in (BASE/folder).rglob('*'):
            if path.is_file() and '__pycache__' not in path.parts and path.name not in {
                    'requirements.json', 'results.json'}:
                yield path


def build():
    observed = load(V/'observations.json')
    cells = {}

    def evidence(row, key, count=1):
        label = ('G001' if row == 0 else f'V{row:03d}') + '/' + key
        require(count > 0 and label not in cells, label)
        cells[label] = count

    def lines(group, marker):
        return [x for x in observed[group] if x.startswith(marker)]

    def only(group, marker):
        matches = lines(group, marker)
        require(len(matches) == 1, f'{group} {marker}')
        return matches[0]

    def fields(line):
        return {k: int(v) for k, v in re.findall(r'(\w+)=(\d+)\b', line)}

    require(only('uvm', 'CPU27_UVM_PASS') == 'CPU27_UVM_PASS transactions=576 cross=576'
            and fields(only('uvm', 'UVM_COUNTS')) == {'errors': 0, 'fatal': 0}, 'UVM')
    evidence(1, 'order3_source3_latency2_slot16_path2', 576)
    cases = observed['directed']
    for h in range(2):
        for d in (16, 192, 256):
            key = f'h{h}_d{d}'
            groups = [(2, 'races', 80), (3, 'prefixes', 36), (4, 'service', 8),
                      (5, 'ownership', 40), (6, 'vector', 24)]
            if d >= 32:
                groups.append((8, 'banks', 12))
            groups.append((10, 'resets', 8))
            for row, name, number in groups:
                require(cases.pop(0) == f'CROSS {name}={number}', key+name)
                evidence(row, f'{key}_{name}', number)
            require(cases.pop(0) == f'CASES_PASS hart={h} depth={d}', key)
            evidence(7, key+'_generation_reuse', 34)
            for mutant in ['WAKE', 'LIFETIME', 'AGE', 'GENERATION']:
                require(cases.pop(0) == f'KILL hart={h} depth={d} monitor={mutant}', key+mutant)
                evidence(12, f'{key}_{mutant}')
    require(not cases, 'unexpected directed outcomes')
    rows = lines('sweep', 'SWEEP ')
    require(len(rows) == 60 and only('sweep', 'SWEEP_PASS') ==
            'SWEEP_PASS campaigns=60 retires=46080', 'sweep size')
    for i, line in enumerate(rows):
        x = fields(line)
        mode, work = divmod(i, 6)
        require(x['mode'] == mode and x['work'] == work and x['retired'] == 768, line)
        require(re.search(r'digest=([0-9a-f]{16})', line)[1] ==
                re.search(r'digest=([0-9a-f]{16})', rows[work])[1], 'architectural mismatch')
        require(x['cycles']*8 >= 768 and x['promotions'] >= 768 and x['prf'] > 0
                and x['peak'] <= (512 if mode in (1, 8) else 384)
                and x['dispatch_delay'] == x['active']+x['backing']
                and x['reads'] == (48 if work == 2 else 6 if work == 4 else 0), line)
        evidence(11, f'mode{mode}_work{work}', x['retired'])
        if mode in (8, 9):
            require(x['peak'] == (512 if mode == 8 else 384) and
                    min(x['full0'], x['full1']) > 0, 'SMT capacity')
            evidence(9, f'quota{x["peak"]}_work{work}', x['retired'])
            evidence(7, f'wrap{x["peak"]}_work{work}', x['retired'])
    require(only('combined', 'COMBINED_PASS') ==
            'COMBINED_PASS h0=271 h1=271 pte=3 fault_pc=1088 peak=512 issue=8 commit=8',
            'full system')
    evidence(0, 'translated_rv64', 542)
    require(only('formal', 'PROMOTION_PROVED') == 'PROMOTION_PROVED slots=8' and
            len(lines('formal','SAT proof finished - no model found: SUCCESS!')) == 16,
            'promotion proof')
    evidence(0, 'sat_head_policy', 16)
    require(only('hardware','PASS CPU27').endswith('bounded loops, top cpu27_system'), 'RTL')
    evidence(0, 'hardware')
    require(only('inherited', 'HANDOFF_PASS') == 'HANDOFF_PASS mailbox=1 generation=1 pte=9 stores=1'
            and only('inherited','POISON_PASS') == 'POISON_PASS scratch=1 directory=1 restart=1 stores=2',
            'handoff and restart')
    evidence(0, 'handoff_poison', 2)
    for seed in (1, 42):
        for compact in (0, 1):
            require(f'G17_INHERITED_PASS seed={seed} pairs=21 compact={compact}' in observed['inherited'],
                    'workloads')
            evidence(0, f'compact{compact}_seed{seed}', 21)
    for seed in (22, 71, 2026):
        x = fields(only('inherited', f'W20_TRANSLATE seed={seed} '))
        require(x['queries'] == x['completions']+x['kills'] == 540 and x['restarts'] > 0, 'VM')
        evidence(0, f'vm_seed{seed}', 540)
    for group in ('host','driver','paired','correct'):
        x = fields(only(group,'SYSTEM_PASS'))
        require(x['tiles']==4 and x['placements']==24 and x['walks']>0 and
                x['local']+x['remote']==x['grants'] and x['leader']==(7 if group in ('host','driver') else 0)
                and {fields(r)['h'] for r in lines(group,'K22_ENTRY')}==set(range(8)), group)
        require(all(n == int(group=='correct') for n in fields(only(group,'RAS_PASS')).values()), 'RAS')
        if group != 'host':
            require(fields(only(group,'CPU23_BOOT'))['guest_faults']==8 and
                    fields(only(group,'MATRIX_PASS'))['stale_msi']==1 and
                    fields(only(group,'DRIVER_PASS'))['pte']==6, 'guest and driver')
        if group in ('paired','correct'):
            y=fields(only(group,'PAIRED_PASS'))
            require(y['HS'] < y['launch'] < y['VS'] and y['returns']==3 and y['denied']==8, 'HS launch')
        evidence(0, group, x['records'])
    runs = lines('scale','SYSTEM_PASS')
    require(len(runs)==2 and len(lines('scale','RAS_PASS directory=1 scratch=0'))==1, 'scale')
    for line in runs:
        x=fields(line)
        require(x['tiles']==64 and x['records']==1408 and x['grants']==384, 'manycore')
    move=fields(only('scale','MOVE_PASS'))
    require(move['pre']+move['post']==384 and min(move['pre'],move['post'])>0 and
            move['moves']==move['generation']==1, 'migration')
    evidence(0, 'manycore', 2816)
    binding = {PREFIX+str(p.relative_to(BASE)):digest(p) for p in sorted(inputs())}
    return dict(cpu=27,status='pass',verification_closure='not_claimed',
                defined=len(cells),cells=cells,unhit=[],source_hashes=binding)


def verify():
    result=build()
    require(result==load(V/'results.json'), 'stale CPU27 records or inputs')
    rows=load(V/'requirements.json')['requirements']
    require(len(rows)==13, 'requirements')
    for row in rows:
        suffix=row['id'].split('-')[1]
        keys=sorted(k for k in result['cells'] if k.startswith(suffix+'/'))
        require(keys and row['status']=='checked' and not row['open'], suffix)
        for cross in row['interaction_evidence']:
            require(cross['required_cells']==cross['hit_cells']==keys, suffix+' cell set')
    parent=BASE.parent/'cpu26'
    if parent.is_dir():
        for name, value in load(V/'lineage.json')['inputs'].items():
            require(digest(parent/name)==value, 'changed CPU26 input '+name)
    print(f"CPU27 PASS {result['defined']} measured groups, 13 requirements, 60 sweeps")


if __name__=='__main__':
    verify()
