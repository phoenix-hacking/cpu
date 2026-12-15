"""Collect and recheck finite CPU15/16 results. No ISA behavior is modeled here."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SEEDS = (1, 42)
PROFILES = {
    'fast': ('CPU15_SELECTIVE_EXECUTE_PASS', 10, 26),
    'fallback': ('CPU15_IRQ_REPLAY_PASS', 11, 26),
    'active': ('CPU15_ACTIVE_PASS', 26, 26),
    'uvm': ('CPU15_POLICY_UVM_PASS', 50, 50),
    'runahead-uvm': ('CPU15_RA_UVM_PASS', 34, 34),
}
NEGATIVES = {'mask': 'CPU16_ELEMENT_INDEX', 'element': 'CPU16_ELEMENT_INDEX',
             'restart': 'CPU16_RESTART_INDEX', 'masked-add': 'CPU16_STORE_DATA',
             'epoch': 'CPU16_STALE_OWNER', 'field': 'CPU16_SEGMENT_FIELD',
             'field-owner': 'CPU16_STALE_OWNER', 'trim': 'CPU16_CONFIGURATION',
             'pack': 'CPU16_STORE_DATA', 'bank': 'CPU16_STORE_DATA',
             'fp-mask': 'CPU16_FP_FLAGS', 'fp-host': 'CPU16_HOST_FP_FLAGS'}


# Check each solver answer by name, including satisfiable control cases.
ROB_OBLIGATIONS = {
    'reset-empty', 'cutoff-is-prefix', 'no-live-overwrite', 'physical-prefix',
    'tail-identity', 'retained-age', 'new-age', 'token-order', 'singleton-token',
}
ROB_WITNESSES = {
    'full-wrap-refill', 'redirect-after-retire', 'bad-allocation-origin', 'bad-fresh-token',
}
STORE_OBLIGATIONS = {
    'controller-reset-clears-owners', 'controller-owner-count-inductive',
    'accepted-fill-not-outside-explore-or-drain', 'active-runahead-blocks-new-store',
    'no-held-store-is-inductive-during-barrier', 'reset-base',
    'no-held-store-through-entry-and-active', 'fill-excludes-write-offer',
    'stalled-write-blocks-entry',
}
STORE_WITNESSES = {
    'unprotected-entry-counterexample', 'entry-with-read',
    'dropping-store-gate-admits-new-write', 'real-draining-fill-remains-possible',
}
RECORDS = {'fast': 136, 'fallback': 40, 'active': 169, 'uvm': 382, 'runahead-uvm': 330}


def expect_solver(group, obligations, witnesses):
    expected = dict.fromkeys(obligations, 'unsat')
    expected.update(dict.fromkeys(witnesses, 'sat'))
    require(group == expected, 'Unexpected solver answer or missing query')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def hash_file(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs(stage):
    files = set(stage.glob('*.f'))
    for file in list(files):
        files.update(stage / name for name in file.read_text().splitlines())
    files.update(stage.glob('*.mk'))
    files.add(stage / 'Makefile')
    if stage.name == 'cpu15':
        files.add(stage / 'GNUmakefile')
        files.update((stage / 'verification/standalone').glob('*.py'))
    else:
        files.update((stage / 'verification').glob('*.py'))
        files.add(stage / 'tb/cpu16_ooo_tb.sv')
        files.add(stage / 'verification/fp/run.py')
        files.add(stage / 'verification/fp/results.json')
    return {p.relative_to(ROOT).as_posix(): hash_file(p) for p in sorted(files)}


def native(path):
    hits = {}
    illegal = {}
    for line in path.read_text().splitlines():
        if '\x01t\x02covergroup' not in line:
            continue
        name, count = line.split('\x01h\x02')[-1].rsplit("' ", 1)
        require(name not in hits and name not in illegal, 'Repeated covergroup ' + name)
        target = illegal if '\x01Bt\x02illegal' in line else hits
        target[name] = int(count)
    require(not any(illegal.values()), f'{path} has illegal hits')
    return dict(ordinary=hits, illegal=illegal)


def inventory(cpu):
    if cpu == 15:
        for profile in PROFILES:
            for width in (4, 6):
                yield f'{profile}-{width}', profile
    else:
        for length in (128, 256):
            for lanes in (1, 2, 4):
                yield f'{length}-{lanes}/fast', 'fast'
        for banks in (1, 4):
            yield f'256-4-b{banks}/fast', 'fast'
        yield 'hardware-256-2/fast', 'hardware'
        yield '256-2/uvm', 'uvm'
        for width in (4, 6):
            yield f'ooo-{width}-256-2', 'ooo'


def check_build(stage, folder, profile):
    """Reject RTL changed during a build, even if the executable is newer.

    The pinned Verilator writes the input sizes and modification timestamps
    at elaboration. This local check complements the archived SHA-256 hashes.
    It runs only while collecting logs, never on a fresh checkout.
    """
    tier = 'fast' if profile == 'hardware' else profile
    sources = {tier + '.f', *(stage / (tier + '.f')).read_text().splitlines()}
    if tier == 'ooo':
        sources.add('tb/cpu16_ooo_tb.sv')
    manifests = list(folder.glob('*__verFiles.dat'))
    require(len(manifests) == 1, f'Missing or ambiguous elaboration record {folder}')
    stamps = {}
    lines = manifests[0].read_text().splitlines()
    for line in lines:
        if line.startswith('S '):
            fields = line.split(maxsplit=7)
            name = line.split('"')[-2]
            stamps[name] = int(fields[1]), int(fields[5])*10**9 + int(fields[6])
    for name in sources:
        stat = (stage / name).stat()
        require(stamps.get(name) == (stat.st_size, stat.st_mtime_ns),
                f'Rebuild {folder} from current {name}')
    command = next((line[3:-1].split() for line in lines if line.startswith('C "')), [])
    require('--assert' in command and ('-DSYNTHESIS' in command) == (profile == 'hardware'),
            f'Unexpected simulator view {folder}')
    if tier == 'uvm':
        require({'-GVLEN=256', '-GLANES=2', '-GWRITE_BANKS=2', '--coverage-user'} <= set(command),
                f'Incorrect UVM build {folder}')
    binary = (folder / 'sim').stat().st_mtime_ns
    for seed in SEEDS:
        for suffix in (('log', 'dat') if tier == 'uvm' else ('log',)):
            log = folder / f'seed-{seed}.{suffix}'
            require(log.stat().st_mtime_ns >= binary, f'Rerun {log} with current simulator')


def collect(stage, cpu, verilator, uvm_dir=None):
    obj = stage / 'obj_dir'
    data = dict(cpu=cpu, wave=2 if cpu == 15 else 1, status='pass',
                stage_graduation='open', verification_closure='not_claimed',
                simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                scope='Standalone file lists only. Selected log lines, counters and source digests.',
                source_hashes=inputs(stage), runs={})
    for folder, profile in inventory(cpu):
        build = uvm_dir if profile == 'uvm' and uvm_dir else obj / folder
        if cpu == 16:
            check_build(stage, build, profile)
        for seed in SEEDS:
            prefix = build / f'seed-{seed}'
            text = prefix.with_suffix('.log').read_text()
            require('%Fatal' not in text and '%Error' not in text and 'Verilog $finish' in text,
                    f'Failed or incomplete run {prefix}')
            markers = [line for line in text.splitlines() if line.startswith(('CPU15_', 'CPU16_'))
                       and ('_PASS ' in line or '_CHECKED ' in line or '_BEGIN ' in line)]
            if 'uvm' in profile:
                markers.extend(line for line in text.splitlines()
                               if line.startswith(('UVM_ERROR', 'UVM_FATAL')) or
                               (line.startswith('UVM_INFO') and '_UVM_PASS]' in line))
            row = dict(summary=markers)
            if cpu == 15 or profile == 'uvm':
                row['bins'] = native(prefix.with_suffix('.dat'))
            data['runs'][f'{folder}/{seed}'] = row
    if cpu == 15:
        data['projections'] = {k: json.loads((obj / k / 'receipt.json').read_text())
                               for k in ('rob', 'store-guard')}
    else:
        # The curriculum's wave field denotes the last fully completed wave.
        data['active_wave'] = 3
        data['scope'] = 'Vector engine, host and FP retirement. Waves 2 and 3 remain in progress.'
        data['mutations'] = {}
        for key in NEGATIVES:
            lines = (obj / f'mutation-{key}.log').read_text().splitlines()
            require(not any(re.match(r'CPU16_(FP_|OOO_)?PASS ', s) for s in lines), f'Negative passed {key}')
            data['mutations'][key] = next(s for s in lines if '%Fatal' in s or '%Error' in s)
        data['cells'] = mutation_cells(stage, data)
        data['defined'] = len(data['cells'])
        data['unhit'] = []
    return data


def mutation_cells(stage, data):
    # Compare checked metrics per seed at fixed VLEN. The FP program uses
    # only four elements and can also be compared across VLENs.
    fp = json.loads((stage / 'verification/fp/results.json').read_text())
    cells = {}
    for name, checker in NEGATIVES.items():
        message = data['mutations'][name]
        require(re.search(rf'\b{checker}\b', message), 'Wrong negative ' + name)
        if name in ('fp-mask', 'fp-host'):
            require(fp['mutations'][name] == message, 'FP checker mismatch')
        cells['negative/' + name] = 1
    for length in (128, 256):
        for seed in SEEDS:
            logs = [row['summary'][0] for name, row in data['runs'].items()
                    if name.startswith(f'{length}-') and name.endswith(f'/fast/{seed}')]
            require(len(logs) == (3 if length == 128 else 5) and
                    len({re.sub(r' cycles=\d+', '', line) for line in logs}) == 1,
                    'Lane trace disagreement')
            cells[f'trace/vlen{length}/seed{seed}'] = len(logs)
    for seed in SEEDS:
        logs = [row['summary'] for name, row in fp['runs'].items() if name.endswith(f'/{seed}')]
        require(len(logs) == 2 and len({line.partition(' checks=')[2] for line in logs}) == 1
                and all('digest=' in line for line in logs), 'FP trace disagreement')
        cells[f'trace/fp/seed{seed}'] = len(logs)
    return cells


def verify(stage, cpu, data):
    require((data['cpu'], data['status'], data['stage_graduation'], data['verification_closure'],
             data['wave']) == (cpu, 'pass', 'open', 'not_claimed', 2 if cpu == 15 else 1), 'scope')
    require(data['source_hashes'] == inputs(stage), 'Source or file list changed')
    require(set(data['runs']) == {f'{base}/{s}' for base, _ in inventory(cpu) for s in SEEDS},
            'Incorrect run inventory')
    traces = {}
    cycles = {}
    for folder, profile in inventory(cpu):
        for seed in SEEDS:
            name = f'{folder}/{seed}'
            row = data['runs'][name]
            log = '\n'.join(row['summary'])
            if 'uvm' in profile:
                for severity in ('ERROR', 'FATAL'):
                    require(re.findall(rf'^UVM_{severity}\s*:\s*(\d+)\s*$', log, re.M)==['0'], name)
            if cpu == 15 or profile == 'uvm':
                bins = row['bins']
                hits = bins['ordinary']
                require(not any(bins['illegal'].values()), name)
                goal = PROFILES[profile][1:] if cpu == 15 else (308, 308)
                require((sum(n>0 for n in hits.values()), len(hits)) == goal, name + ' native bins')
            if cpu == 15:
                require(log.count(PROFILES[profile][0]) == 1 and re.search(rf'\bseed={seed}\b', log)
                        and f'width={folder[-1]}' in log, name)
                require(f' records={RECORDS[profile]} ' in log or
                        f' architectural_records={RECORDS[profile]} ' in log, name + ' records')
                if profile == 'runahead-uvm':
                    require('CPU15_POLICY_RECOVERY_PASS cases=6 ' in log and 'restores=6 ' in log
                            and 'warm_resets=6 ' in log and 'duplicate_responses=6 ' in log, name)
                if profile == 'active':
                    require('warm_resets=4 ' in log and 'duplicate_responses=6 ' in log, name)
            elif profile == 'ooo':
                width = folder.split('-')[1]
                require(len(row['summary']) == 1 and re.fullmatch(
                    rf'CPU16_OOO_PASS width={width} seed={seed} records=76 traps=4 loads=8 '
                    r'store_attempts=9 fp=2 fp_stores=2 requests=\d+ cycles=\d+', log), name)
            else:
                require(log.count('CPU16_UVM_PASS' if profile == 'uvm' else 'CPU16_PASS ') == 1, name)
                geometry = folder.removeprefix('hardware-').split('/')[0].split('-')
                length, lanes = geometry[:2]
                if profile != 'uvm':
                    banks = geometry[2][1:] if len(geometry) == 3 else '2'
                    require(f'vlen={length} lanes={lanes} seed={seed} banks={banks} '
                            'config=228 masked=1024 restart=192' in log, name)
                records = [x for x in row['summary'] if x.startswith('CPU16_CHECKED ')]
                require(len(records) == 1, name)
                record = records[0]
                require(record.startswith('CPU16_CHECKED commands=21586 completions=21576 '
                                          'illegal=5120 faults=520 resets=10 trims=72 '), name)
                metrics = dict(re.findall(r'(\w+)=(\w+)', record))
                require(len(metrics['digest']) == 16 and all(int(metrics[field]) > 0 for field in
                        ('segment_requests', 'wrong_fields', 'backing_reads', 'stalls', 'active')), name)
                if profile == 'fast':
                    cycles[int(length), seed, int(lanes), int(banks)] = int(metrics['cycles'])
                token = (length, seed)
                signature = re.sub(r' cycles=\d+', '', record)
                require(traces.setdefault(token, signature)==signature, name + ' architectural mismatch')
    if cpu == 16:
        require(data.get('active_wave') == 3, 'Incorrect integration milestone')
        for seed in SEEDS:
            for length in (128, 256):
                values = [cycles[length, seed, lanes, 2] for lanes in (1, 2, 4)]
                require(values[0] > values[1] > values[2], 'Lane sweep')
            values = [cycles[256, seed, 4, banks] for banks in (1, 2, 4)]
            require(values[0] > values[1] > values[2], 'Write bank sweep')
        require(set(data['mutations'])==set(NEGATIVES), 'Missing mutation')
        expected = mutation_cells(stage, data)
        require(data['cells'] == expected and data['defined'] == len(expected)
                and data['unhit'] == [], 'Mutation and trace coverage')
    else:
        proofs = data['projections']
        rob = proofs['rob']
        require(rob['rtl_sha256']==hash_file(stage/'rtl/cpu15_replay_backend.sv'), 'ROB source')
        require(set(rob['results'])=={f'n{n}-w{w}' for n in (16,32) for w in (4,6)}, 'ROB sizes')
        for name, digest in proofs['store-guard']['source_sha256'].items():
            require(data['source_hashes'][f'cores/cpu15/{name}']==digest, 'Store proof source')
        require(len(proofs['store-guard']['source_sha256']) == 5, 'Store proof sources')
        for group in rob['results'].values():
            expect_solver(group, ROB_OBLIGATIONS, ROB_WITNESSES)
        expect_solver(proofs['store-guard']['results'], STORE_OBLIGATIONS, STORE_WITNESSES)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cpu', type=int, choices=(15, 16))
    parser.add_argument('--record', action='store_true')
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--uvm-dir', type=Path,
                        help='CPU16 UVM output directory when using a separate BUILD directory')
    args = parser.parse_args()
    if args.uvm_dir and (args.cpu != 16 or not args.record):
        parser.error('--uvm-dir requires 16 --record')
    stage = ROOT / 'cores' / f'cpu{args.cpu}'
    path = stage / 'verification/standalone-results.json'
    entry = collect(stage, args.cpu, args.verilator, args.uvm_dir) if args.record else json.loads(path.read_text())
    verify(stage, args.cpu, entry)
    if args.record:
        path.write_text(json.dumps(entry, indent=2, sort_keys=True)+'\n')
    print(f"CPU{args.cpu} standalone results verified, {len(entry['runs'])} runs in the historical standalone wave")
