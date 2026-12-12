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
             'epoch': 'CPU16_STALE_OWNER'}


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
        yield '256-2/uvm', 'uvm'


def collect(stage, cpu, verilator):
    obj = stage / 'obj_dir'
    data = dict(cpu=cpu, wave=2 if cpu == 15 else 1, status='pass',
                stage_graduation='open', verification_closure='not_claimed',
                simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                scope='Standalone file lists only. Selected log lines, counters and source digests.',
                source_hashes=inputs(stage), runs={})
    for folder, profile in inventory(cpu):
        for seed in SEEDS:
            prefix = obj / folder / f'seed-{seed}'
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
        data['mutations'] = {}
        for key in NEGATIVES:
            lines = (obj / f'mutation-{key}.log').read_text().splitlines()
            require(not any('CPU16_PASS ' in s for s in lines), f'Negative passed {key}')
            data['mutations'][key] = next(s for s in lines if '%Fatal' in s or '%Error' in s)
    return data


def verify(stage, cpu, data):
    require((data['cpu'], data['status'], data['stage_graduation'], data['verification_closure'],
             data['wave']) == (cpu, 'pass', 'open', 'not_claimed', 2 if cpu==15 else 1), 'scope')
    require(data['source_hashes'] == inputs(stage), 'Source or file list changed')
    require(set(data['runs']) == {f'{base}/{s}' for base, _ in inventory(cpu) for s in SEEDS},
            'Incorrect run inventory')
    traces = {}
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
                goal = PROFILES[profile][1:] if cpu == 15 else (102, 102)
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
            else:
                require(('CPU16_PASS ' if profile == 'fast' else 'CPU16_UVM_PASS') in log, name)
                if profile == 'fast':
                    length, lanes = folder.split('/')[0].split('-')
                    require(f'vlen={length} lanes={lanes} seed={seed} ' in log, name)
                record = next(x for x in row['summary'] if x.startswith('CPU16_CHECKED '))
                require('commands=6330 completions=6322 illegal=415 faults=196 resets=8' in record, name)
                token = (folder.split('-')[0], seed)
                signature = re.sub(r' cycles=\d+', '', record)
                require(traces.setdefault(token, signature)==signature, name + ' architectural mismatch')
    if cpu == 16:
        require(set(data['mutations'])==set(NEGATIVES), 'Missing mutation')
        for k, target in NEGATIVES.items():
            require(target in data['mutations'][k], 'Wrong negative ' + k)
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
    args = parser.parse_args()
    stage = ROOT / 'cores' / f'cpu{args.cpu}'
    path = stage / 'verification/standalone-results.json'
    entry = collect(stage, args.cpu, args.verilator) if args.record else json.loads(path.read_text())
    verify(stage, args.cpu, entry)
    if args.record:
        path.write_text(json.dumps(entry, indent=2, sort_keys=True)+'\n')
    print(f"CPU{args.cpu} standalone results verified, {len(entry['runs'])} runs, graduation open")
