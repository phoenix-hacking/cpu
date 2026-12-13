"""Recalculate G001 coverage and validate the linked, source-bound campaigns."""
import argparse
import json
import re
import subprocess
import sys

from run import DELAYS, FILES, HERE, LINUX, MUTATIONS, OUT, PCS, ROOT, SEEDS, STAGE, digest, inputs, require

V = STAGE/'verification'
REPORT = V/'graduation.json'
RAW = HERE/'results.json'
SUITES = ['verification/standalone/'+p for p in ('bins.csv', 'runs.csv', 'results.json')] + [
    'tools/check-standalone-results.py', 'tools/standalone-uvm.py', 'tools/standalone-results.py',
    'cores/cpu15/verification/standalone-results.json', 'cores/cpu16/verification/standalone-results.json',
    'cores/cpu16/verification/kernel/results.json', 'cores/cpu16/verification/programs/workloads.json',
    'cores/cpu15/verification/harts/results.json']


def read(path):
    return json.loads(path.read_text())


def check_hash(value):
    require(isinstance(value, str) and re.fullmatch('[0-9a-f]{64}', value) and len(set(value)) > 1, 'digest')


def validate(data):
    require(data['cpu'] == 17 and data['linux'] == '6.12.60' and data['linux_sha256'] == LINUX,
            'wrong guest')
    require(data['verilator'].startswith('Verilator 5.054 ') and data['source_hashes'] == inputs(), 'input binding')
    require(set(data['artifacts']) == set(FILES) and set(data['toolchain']) == {'compiler', 'linker', 'dtc'},
            'build manifest')
    for value in data['artifacts'].values():
        check_hash(value)
    symbols = data['symbols']
    require(symbols['_start'] == 0xffffffff80000000 and len(set(symbols.values())) == len(symbols) == 14,
            'symbol table')
    for name in [*PCS, 'boot_cpu_hartid', 'hart_lottery', 'cpu17_output', 'early_pg_dir', 'swapper_pg_dir',
                 'probe_complete', 'reply', 'mailbox']:
        require(symbols['_start'] < symbols[name] < symbols['__bss_stop'] < symbols['_start']+0xc00000,
                'guest range '+name)
    cells = {}
    traces = set()

    def check_run(row, controls, lr_count=0):
        check_hash(row['trace_sha256'])
        require(row['trace_sha256'] not in traces, 'reused trace')
        traces.add(row['trace_sha256'])
        require(row['negatives'] == {str(n): MUTATIONS[n] for n in controls}, 'wrong negative control')
        for n in controls:
            cells['G001.reject.'+MUTATIONS[n]] = 1
        m = row['memory']
        # The SV monitor separates MEM_READ from MEM_LR. Each differential
        # hart executes one LR. Successful SCs and AMOs count as writes.
        require(m['requests'] == m['responses'] == m['reads']+m['writes']+m['fetches']+lr_count
                and min(m['reads'], m['writes'], m['fetches']) > 0 and m['cycles'] > m['requests'],
                'request accounting')
        require([r['hart'] for r in row['harts']] == [0, 1], 'hart inventory')
        return m

    require(len(data['boots']) == 2, 'both election winners required')
    for leader, boot in enumerate(data['boots']):
        m = check_run(boot, (5, 6) if leader == 0 else ())
        require(boot['image_sha256'] == data['artifacts']['cpu17.hex'], 'wrong boot image')
        a, b = boot['harts'][leader], boot['harts'][1-leader]
        require(0 < a['entry_cycle'] < a['probe_cycle'] < b['entry_cycle'] < b['probe_cycle'] < m['cycles'],
                'Linux entry and release order')
        for h, r in enumerate(boot['harts']):
            require(r['primary'] == int(leader == h) and r['m'] == 16 and r['u'] == 0 and
                    r['s'] > r['high'] > 4 and r['relocation'] == 1 and r['vector'] == r['stores'] == 4,
                    'Linux hart state')
            cells[f'G001.boot.leader{leader}.hart{h}'] = 1
    cases = data['architectural']
    require(set(cases) == {f'diff-{s}-{d}' for s in SEEDS for d in DELAYS}, 'differential inventory')
    for seed in SEEDS:
        for delay in DELAYS:
            case = cases[f'diff-{seed}-{delay}']
            check_run(case, (1, 2, 3, 4, 7) if (seed, delay) == (17, 7) else (), lr_count=2)
            check_hash(case['image_sha256'])
            require(case['image_sha256'] == cases[f'diff-{seed}-0']['image_sha256'], 'different test image')
            require(any(h['first'] for h in case['harts']), 'forbidden fenced result')
            for h, r in enumerate(case['harts']):
                require(r['loops'] == 7+seed%19 and r['polls'] > 0 and r['first'] == int(r['polls'] == 1)
                        and r['records'] == 22+11*r['loops']+2*r['polls'], 'instruction accounting')
                cells[f'G001.diff.seed{seed}.delay{delay}.hart{h}'] = r['records']
    require(set(data['inherited']) == {'1', '42'}, 'inherited seeds')
    for seed, rows in data['inherited'].items():
        require(len(rows) == 42, 'inherited case count')
        for j, row in enumerate(rows):
            h = j % 2
            k = (j//6+3*h) % 7
            n = (1, 8, 19)[j//2 % 3 if not h else 2-j//2 % 3]
            stores = [n, 2*n, n, 1, sum(i//8 % 3 != 1 and (7*i+3) % 11 < 6 for i in range(n)), n, 1][k]
            require((row['hart'], row['kernel'], row['n']) == (h, k, n) and
                    row['loops'] == (n if k == 6 else (n+7)//8) and row['stores'] == stores and
                    row['cycles'] == rows[j^1]['cycles'] and
                    row['cycles'] > row['requests'] > stores and row['cycles'] > row['records'] > row['loops'],
                    'inherited program or loop count')
            cells[f'G001.workload.seed{seed}.hart{h}.kernel{k}.n{n}'] = 1
    require(len(cells) == 111, 'G001 inventory')
    return cells


def campaigns():
    for command in ([sys.executable, 'tools/check-standalone-results.py'],
                    ['make', '--no-print-directory', 'report', 'CPU=15'],
                    ['make', '--no-print-directory', 'report', 'CPU=16'],
                    ['make', '--no-print-directory', '-C', 'cores/cpu17', 'check'],
                    [sys.executable, 'cores/cpu17/verification/check_home.py', 'check'],
                    [sys.executable, 'cores/cpu17/verification/test_archive.py'],
                    [sys.executable, 'cores/cpu17/verification/kernel/test_archive.py']):
        done = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        require(done.returncode == 0, ' '.join(command)+'\n'+done.stdout[-1800:])
        print('Checked', ' '.join(command[1:]), flush=True)


def summary():
    data = read(RAW)
    cells = validate(data)
    rows = read(V/'requirements.json')['requirements']
    require([r['id'] for r in rows] == [f'CPU17-V{i:03}' for i in range(1, 13)]+['CPU17-G001']
            and all(r['status'] == 'checked' for r in rows), 'missing or open requirement')
    require(sorted(k for item in rows[-1]['interaction_evidence'] for k in item['required_cells']) ==
            sorted(cells), 'G001 evidence mapping')
    stage = read(V/'results.json')
    home = read(V/'home-negatives.json')
    require(stage['status'] == 'pass' and stage['wave'] == 3 and stage['defined'] == 701
            and not stage['unhit'] and len(stage['cells']) == 701 and min(stage['cells'].values()) > 0
            and len(stage['failures']) == len(home['diagnostics']) == 3
            and len(stage['native_cross']) == 24, 'incomplete CPU17 campaign')
    require(stage['verilator'] == home['verilator'] == data['verilator'], 'tool mismatch')
    for record in (stage, home):
        for name, expected in record['source_hashes'].items():
            require(digest(ROOT/name) == expected, 'stale '+name)
    local = [RAW, HERE/'test_archive.py', HERE/'validate.py', V/'test_archive.py', V/'results.json',
             V/'workloads.csv', V/'home-negatives.json', V/'requirements.json', STAGE/'verification.md']
    bound = [ROOT/name for name in SUITES] + local
    sources = {str(p.relative_to(ROOT)): digest(p) for p in bound}
    return dict(cpu=17, status='pass', wave=3, stage_graduation='checked',
                graduation_scope='declared_finite_stage_contract', verification_closure='not_claimed',
                source_hashes=sources, defined=len(cells), cells=cells, unhit=[], wave3_cells=701,
                linux='6.12.60', endpoint='early start_kernel and smp_callin probes, before scheduling',
                boots=data['boots'], inherited_scope='CPU1-14 standalone ledger, CPU15/16 reports, 84 CPU17 workload cases')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=('fresh', 'bind', 'check'))
    mode = parser.parse_args().action
    if mode == 'fresh':
        data = read(OUT/'results.json')
        validate(data)
        print('G17_NEW_RESULTS_PASS', OUT/'results.json')
    else:
        campaigns()
        result = summary()
        if mode == 'bind':
            REPORT.write_text(json.dumps(result, indent=2, sort_keys=True)+'\n')
        require(read(REPORT) == result, 'G001 archive differs from measured inputs')
        print('CPU17_G001_PASS wave3=701 g001=111 inherited=84 differential=8 boots=2 user=0')
