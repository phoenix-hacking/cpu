#!/usr/bin/env python3
"""Execute and revalidate durable CPU4-7 interaction evidence.

Hardware/reference algorithms remain in SystemVerilog. This runner compiles
unchanged stage-local sources, records post-check cells, and rejects missing,
duplicate, malformed, stale, or negative-run coverage. No broad stage graduation
or production verification closure is inferred from these finite matrices.
"""
import argparse
import hashlib
from itertools import product
import json
import os
from pathlib import Path
import re
import resource
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).relative_to(ROOT).as_posix()


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rel(path):
    return path.relative_to(ROOT).as_posix()


def config(cpu):
    base = f'cores/cpu{cpu:02}'
    if cpu == 4:
        sources = [f'{base}/rtl/{name}.sv' for name in ('cpu04_pkg', 'cpu04_pmp', 'cpu04_csr')]
        sources += [f'{base}/tb/cpu04_pmp_boundary_tb.sv']
        top = 'cpu04_pmp_boundary_tb'
        mutation = (f'{base}/rtl/cpu04_pmp.sv',
                    'allow_o = first_byte >= low_bound && limit <= high_bound && permission;',
                    'allow_o = permission;', 'CPU04_PMP_BOUNDARY')
    else:
        manifest = json.loads((ROOT / base / 'verification/sources.json').read_text())
        tier = manifest['tiers']['l2' if cpu == 5 else 'unit']
        sources, top = tier['sources'], tier['top']
        if cpu == 5:
            mutation = (f'{base}/rtl/cpu05_l2.sv',
                        'atomic_v=atomic_a^atomic_b;', 'atomic_v=atomic_a|atomic_b;',
                        'CPU05_L2_CHECK old value returned exactly')
        elif cpu == 7:
            mutation = (f'{base}/rtl/cpu07_predictor.sv',
                        'counters_q[pending_prediction_q.index]',
                        'counters_q[resolution_btb_index ^ history_q]', 'CPU07_PREDICTOR_STATE')
        else:
            mutation = None
    return sources, top, mutation


def observed(text, prefix, pattern, expected, convert=lambda m: tuple(map(int, m.groups()))):
    result = {}
    for line in text.splitlines():
        if not line.startswith(prefix):
            continue
        match = re.fullmatch(pattern, line)
        if not match:
            raise ValueError(f'malformed {prefix} observation')
        key = convert(match)
        if key not in expected or key in result:
            raise ValueError(f'unexpected/duplicate {prefix} cell: {key}')
        result[key] = 1
    if set(result) != expected:
        raise ValueError(f'incomplete {prefix}: {len(result)}/{len(expected)}')
    return {'/'.join(map(str, k)): v for k, v in sorted(result.items())}


def parse(cpu, text):
    if re.search(r'%Error:|%Fatal:|^UVM_(?:ERROR|FATAL)', text, re.M):
        raise ValueError('a positive matrix contains a fatal/error')
    result = {}
    if cpu == 4:
        expected = {(t, f, g, p, l) for t in range(16) for f in range(2)
                    if f == 0 or t < 15 for g, p, l in product(range(8), range(6), range(2))}
        def pmp(match):
            if int(match[6], 16) != (1 << 648) - 1:
                raise ValueError('unobserved PMP boundary subcell')
            return tuple(int(x) for x in match.groups()[:5])
        result['pmp'] = observed(text, 'CPU04_PMP_CELLS',
            r'CPU04_PMP_CELLS target=(\d+) fallback=(\d+) geometry=(\d+) permission=(\d+) lock=(\d+) checked=([0-9a-fA-F]{162})',
            expected, pmp)
        result['pmp'] = {key: 648 for key in result['pmp']}
        result['lock'] = observed(text, 'CPU04_PMP_LOCK_CELL',
            r'CPU04_PMP_LOCK_CELL target=(\d+) mode=(\d+) checked=1',
            set(product(range(16), range(1, 4))))
        marker = r'CPU04_PMP_BOUNDARY_PASS boundary_cases=1928448 lock_cases=48 checks=1928873'
    elif cpu == 5:
        result['amo'] = observed(text, 'CPU05_AMO_CELL',
            r'CPU05_AMO_CELL op=(\d+) lane=(\d+) old=(\d+) operand=(\d+) miss=(\d+)',
            set(product(range(9), range(3), range(5), range(5), range(2))))
        marker = r'CPU05_L2_PASS checks=\d+ transactions=4815 amo=1368 amo_cross_cells=1350 sc_success=2 sc_failure=3 errors=3 external_requests=\d+ hits=\d+ misses=\d+ writebacks=\d+'
    elif cpu == 6:
        result['lrsc'] = observed(text, 'CPU06_LRSC_CELL',
            r'CPU06_LRSC_CELL owner=(\d+) lane=(\d+) interference=(\d+) retry=1',
            set(product(range(2), range(3), range(10))))
        marker = r'CPU06_UNIT_PASS .*lrsc_cross_cells=60 lrsc_retry_successes=60'
    else:
        def pairing(match):
            if int(match[3], 16) != (1 << 256) - 1:
                raise ValueError('unobserved pairing subcell')
            return tuple(int(x) for x in match.groups()[:2])
        result['pairing'] = observed(text, 'CPU07_PAIR_CELLS',
            r'CPU07_PAIR_CELLS older=(\d+) younger=(\d+) checked=([0-9a-fA-F]{64})',
            set(product(range(32), repeat=2)), pairing)
        result['pairing'] = {key: 256 for key in result['pairing']}
        def bimodal(match):
            values = tuple(map(int, match.groups()))
            if values[5] != int(values[3] == 0 and values[1] >= 2):
                raise ValueError('bimodal prediction does not match counter and BTB identity')
            return values[:5]
        result['bimodal'] = observed(text, 'CPU07_BIMODAL_CELL',
            r'CPU07_BIMODAL_CELL index=(\d+) counter=(\d+) outcome=(\d+) alias=(\d+) delay=(\d+) predicted=(\d+)',
            set(product(range(16), range(4), range(2), range(3), range(3))), bimodal)
        result['history'] = observed(text, 'CPU07_HISTORY_CELL',
            r'CPU07_HISTORY_CELL history=(\d+) predicted=(\d+) outcome=(\d+) delay=(\d+) cancel=(\d+) checked=1',
            set(product(range(16), range(2), range(2), range(3), range(3))))
        marker = r'CPU07_UNIT_PASS .*bimodal_cross_cells=1152 history_cross_cells=576'
    if len(re.findall('^' + marker + '$', text, re.M)) != 1 or \
            len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M)) != 1:
        raise ValueError('missing/duplicate final success or normal finish')
    return {f'{group}/{key}': count for group, cells in result.items() for key, count in cells.items()}



def exact_rejection(text, code, expected):
    fatals = re.findall(r'^\[[0-9]+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.match(r'([^:]+):([0-9]+):', fatals[0]) if len(fatals) == 1 else None
    if (code != 1 or len(fatals) != 1 or text.count('%Fatal:') != 1 or
            expected not in fatals[0] or text.count(expected) != 1 or not location or
            len(errors) != 1 or text.count('%Error:') != 1 or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            re.search(r'CPU\d+_[A-Z_]*PASS|Verilog \$finish|^UVM_(?:ERROR|FATAL)', text, re.M)):
        raise ValueError('negative did not fail exclusively at its intended diagnostic')


def execute(command, logfile, cwd=ROOT, timeout=1200):
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with logfile.open('w') as out:
        proc = subprocess.run(command, cwd=cwd, stdout=out, stderr=subprocess.STDOUT,
                              timeout=timeout, preexec_fn=no_core)
    return proc.returncode


def build(cpu, name, sources, top, verilator, jobs, output):
    work = ROOT / 'build' / f'cpu{cpu:02}' / 'backlog' / name
    work.mkdir(parents=True, exist_ok=True)
    command = [verilator, '--cc', '--exe', '--main', '--timing', '--assert',
               '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
               '--output-split-cfuncs', '500', '--output-groups', '16',
               '--top-module', top, *map(str, sources), '--Mdir', str(work), '-o', 'sim']
    log = output / f'{name}-build.log'
    code = execute(command, log)
    if code:
        raise RuntimeError(f'Verilator failed ({code}): {log}\n{log.read_text()[-4000:]}')
    make = ['make', '-C', str(work), '-f', f'V{top}.mk', '-j', str(jobs),
            'OPT_FAST=-O0', 'OPT_SLOW=-O0', 'CXXFLAGS=-std=c++20']
    link_log = output / f'{name}-link.log'
    code = execute(make, link_log)
    if code:
        raise RuntimeError(f'compiler failed ({code}): {link_log}\n{link_log.read_text()[-4000:]}')
    return work / 'sim', {'generation': command, 'compilation': make,
                         'build_log': rel(log), 'build_log_sha256': sha(log),
                         'link_log': rel(link_log), 'link_log_sha256': sha(link_log),
                         'binary_sha256': sha(work / 'sim')}


def evidence_sources(cpu):
    sources, _, _ = config(cpu)
    names = [*sources, SELF]
    if cpu != 4:
        names.append(f'cores/cpu{cpu:02}/verification/sources.json')
    return {name: sha(ROOT / name) for name in sorted(names)}


def run(cpu, verilator, jobs):
    output = ROOT / f'cores/cpu{cpu:02}/verification/backlog'
    output.mkdir(exist_ok=True)
    sources, top, mutation = config(cpu)
    before = evidence_sources(cpu)
    binary, built = build(cpu, 'baseline', sources, top, verilator, jobs, output)
    rows, cells = [], {}
    timings = [(1, 0), (42, 7), (257, 31)] if cpu == 6 else [(1, 0)]
    for seed, delay in timings:
        name = f'baseline-{seed}-{delay}'
        log = output / (name + '.log')
        command = [str(binary), f'+SEED={seed}', f'+MAX_DELAY={delay}']
        code = execute(command, log)
        if code:
            raise RuntimeError(f'positive simulation failed: {log}\n{log.read_text()[-3000:]}')
        measured = parse(cpu, log.read_text())
        cells.update({f'{name}/{cell}': count for cell, count in measured.items()})
        rows.append(dict(name=name, command=command, exit_code=code, result='pass',
                         log=rel(log), log_sha256=sha(log), measured=measured))
    # The negative experiment never contributes any interaction coverage.
    mutation_record = None
    if mutation:
        filename, old, new, fatal = mutation
        original = (ROOT / filename).read_text()
        if old not in original:
            raise ValueError('mutation anchor changed')
        if cpu != 7 and original.count(old) != 1:
            raise ValueError('mutation anchor is ambiguous')
        mutant = ROOT / 'build' / f'cpu{cpu:02}' / 'backlog' / 'mutation' / Path(filename).name
        mutant.parent.mkdir(exist_ok=True)
        mutant.write_text(original.replace(old, new))
        mutant_sources = [str(mutant) if name == filename else name for name in sources]
        negative, negative_build = build(cpu, 'mutant', mutant_sources, top, verilator, jobs, output)
        command = [str(negative)]
        mutation_record = dict(source=filename, original=old, replacement=new,
                               mutated_source_sha256=sha(mutant), build=negative_build)
    else:
        command = [str(binary), '+MUTATE_DIRTY_DATA']
        fatal = 'CPU06_CHECK CPU06_DIRTY_VALUE authoritative data'
    log = output / 'negative.log'
    code = execute(command, log)
    text = log.read_text()
    exact_rejection(text, code, fatal)
    negative_row = dict(name='negative', command=command, exit_code=code,
                        result='expected_failure', expected_fatal=fatal,
                        log=rel(log), log_sha256=sha(log))
    if evidence_sources(cpu) != before:
        raise ValueError('production inputs changed during campaign')
    report = dict(schema_version=1, cpu=cpu, status='pass', evidence_type='finite_interaction_matrix',
                  verification_closure='not_claimed', source_hashes=before,
                  tool_version=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  build=built, mutation=mutation_record, runs=rows, negative=negative_row,
                  defined=len(cells), checked_subcells=sum(cells.values()), unhit=[], cells=cells,
                  reproduce=f'python3 {SELF} run --cpu {cpu}',
                  revalidate=f'python3 {SELF} check --cpu {cpu}')
    (output / 'results.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')
    check(cpu)
    bind(cpu, report)


def check(cpu):
    output = ROOT / f'cores/cpu{cpu:02}/verification/backlog'
    report = json.loads((output / 'results.json').read_text())
    if report['source_hashes'] != evidence_sources(cpu):
        raise ValueError('stale/incomplete source fingerprint')
    expected_names = [f'baseline-{seed}-{delay}' for seed, delay in
                      ([(1, 0), (42, 7), (257, 31)] if cpu == 6 else [(1, 0)])]
    if [row['name'] for row in report['runs']] != expected_names:
        raise ValueError('missing, reordered or duplicate positive run')
    cells = {}
    for row in report['runs']:
        path = ROOT / row['log']
        if row['exit_code'] or row['result'] != 'pass' or sha(path) != row['log_sha256']:
            raise ValueError('invalid positive result/log fingerprint')
        measured = parse(cpu, path.read_text())
        if measured != row['measured']:
            raise ValueError('retained cells differ from actual observations')
        cells.update({f"{row['name']}/{key}": value for key, value in measured.items()})
    if report['status'] != 'pass' or report['unhit'] or report['cells'] != cells or \
            report['defined'] != len(cells) or report['checked_subcells'] != sum(cells.values()):
        raise ValueError('matrix cardinality/coverage record mismatch')
    negative = report['negative']
    path = ROOT / negative['log']
    text = path.read_text()
    if sha(path) != negative['log_sha256'] or negative['result'] != 'expected_failure':
        raise ValueError('expected checker failure missing or changed')
    exact_rejection(text, negative['exit_code'], negative['expected_fatal'])
    _, _, mutation = config(cpu)
    if mutation:
        name, old, new, fatal = mutation
        m = report['mutation']
        if (m['source'], m['original'], m['replacement']) != (name, old, new) or \
                hashlib.sha256((ROOT / name).read_text().replace(old, new).encode()).hexdigest() != m['mutated_source_sha256'] or \
                negative['expected_fatal'] != fatal:
            raise ValueError('negative variant was not the intended isolated mutation')
    for built in [report['build'], *([report['mutation']['build']] if mutation else [])]:
        for field in ('build_log', 'link_log'):
            if sha(ROOT / built[field]) != built[field + '_sha256']:
                raise ValueError('build provenance changed')
    print(f'PASS CPU{cpu:02} backlog: {len(cells)} cell groups, {sum(cells.values())} checked subcells; expected negative rejected')
    return report


def bind(cpu, report):
    mapping = {4: {'CPU04-V004': '/pmp/', 'CPU04-V005': None},
               5: {'CPU05-V004': '/amo/'}, 6: {}, 7: {'CPU07-V007': '/bimodal/'}}[cpu]
    path = ROOT / f'cores/cpu{cpu:02}/verification/requirements.json'
    ledger = json.loads(path.read_text())
    target = f'cores/cpu{cpu:02}/verification/backlog/results.json'
    for row in ledger['requirements']:
        if row['id'] not in mapping:
            continue
        select = mapping[row['id']]
        names = sorted(key for key in report['cells'] if select is None or select in key)
        row['status'], row['open'] = 'checked', []
        row['evidence'] = [{'kind': 'coverage', 'path': target,
                            'detail': 'Executed finite cross; retained positive logs, independently checked measured '
                                      'cell identities, exact build/run commands, RTL mutation rejection and source hashes. '
                                      f'Revalidate with python3 {SELF} check --cpu {cpu}.'}]
        row['interaction_evidence'] = [dict(interaction=item, path=target,
                                           required_cells=names, hit_cells=names)
                                       for item in row['required_interactions']]
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def self_test():
    # Reject missing/duplicate observations and cleared packed bits. These
    # parser controls are independent of simulator error/exit handling.
    tests = 0
    for cpu in (4, 5, 6, 7):
        path = ROOT / f'cores/cpu{cpu:02}/verification/backlog/baseline-1-0.log'
        if not path.exists():
            raise ValueError(f'missing positive parser fixture: {path}')
        text = path.read_text()
        parse(cpu, text)
        prefix = {4: 'CPU04_PMP_CELLS', 5: 'CPU05_AMO_CELL', 6: 'CPU06_LRSC_CELL',
                  7: 'CPU07_BIMODAL_CELL'}[cpu]
        line = next(line for line in text.splitlines() if line.startswith(prefix))
        for broken in (text.replace(line+'\n', '', 1), text+line+'\n', text.replace(line, line+' bad=1', 1)):
            try:
                parse(cpu, broken)
            except ValueError:
                tests += 1
            else:
                raise ValueError('interaction parser accepted broken evidence')
        if cpu in (4, 7):
            packed_prefix = 'CPU04_PMP_CELLS' if cpu == 4 else 'CPU07_PAIR_CELLS'
            packed = next(line for line in text.splitlines() if line.startswith(packed_prefix))
            broken = text.replace(packed, packed[:-1] + 'e', 1)
            try:
                parse(cpu, broken)
            except ValueError:
                tests += 1
            else:
                raise ValueError('interaction parser accepted an unobserved packed bit')
        negative = json.loads((path.parent / 'results.json').read_text())['negative']
        failure = (ROOT / negative['log']).read_text()
        exact_rejection(failure, negative['exit_code'], negative['expected_fatal'])
        bad_logs = [(failure, 0), (failure, 2),
                    (failure + '[0] %Fatal: unrelated.sv:1: OTHER\n', 1),
                    (failure + '%Error: unrelated.sv:1: OTHER\n', 1),
                    (failure.replace('Verilog $stop', 'different termination'), 1),
                    (failure + '\nCPU04_UNIT_PASS\n', 1)]
        for broken, code in bad_logs:
            try:
                exact_rejection(broken, code, negative['expected_fatal'])
            except ValueError:
                tests += 1
            else:
                raise ValueError('negative parser accepted unrelated or successful termination')
    if tests != 38:
        raise ValueError('incomplete parser control matrix')
    print(f'PASS backlog parser rejection checks={tests}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check', 'self-test'))
    parser.add_argument('--cpu', type=int, choices=(4, 5, 6, 7))
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    os.chdir(ROOT)
    if args.action == 'self-test':
        self_test()
    elif args.cpu is None:
        parser.error('--cpu is required')
    elif args.action == 'run':
        run(args.cpu, args.verilator, args.jobs)
    else:
        check(args.cpu)


if __name__ == '__main__':
    main()
