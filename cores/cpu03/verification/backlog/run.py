#!/usr/bin/env python3
"""Archive canonical CPU3 arithmetic evidence and measure every M cancellation phase."""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = HERE.parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
import evidence
from suite_log import validate_suite_log


def module(path):
    spec = importlib.util.spec_from_file_location(path.stem.replace('-', '_'), path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


ARITH = module(STAGE / 'verification/report-arithmetic-matrix.py')
REPORT = module(ROOT / 'tools/report-cached-results.py')
RESULT = HERE / 'results.json'
CANONICAL = [('unit.log', 'unit', []),
             ('fast-seed-1.log', 'fast', ['+SEED=1']),
             ('fast-seed-42.log', 'fast', ['+SEED=42']),
             ('fast-no-stalls.log', 'fast', ['+SEED=1', '+NO_STALLS']),
             ('fast-long-delay.log', 'fast', ['+SEED=20261205', '+MAX_DELAY=31']),
             ('cpu03_muldiv_test-seed-1.log', 'uvm', ['+UVM_TESTNAME=cpu03_muldiv_test', '+UVM_NO_RELNOTES', '+verilator+seed+1']),
             ('cpu03_muldiv_test-seed-42.log', 'uvm', ['+UVM_TESTNAME=cpu03_muldiv_test', '+UVM_NO_RELNOTES', '+verilator+seed+42'])]
BEFORE = '      active_q <= 0; valid_q <= 0;\n    end else begin'
MUTATIONS = {'keep_valid': '      active_q <= 0; // negative control: retain valid_q\n    end else begin',
             'keep_active': '      valid_q <= 0; // negative control: retain active_q\n    end else begin'}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def lifetime_inventory():
    return {f'op={op} age={age} action={action} ready={ready} held={int(age>=32)}': 1
            for op in range(8) for age in range(40) for action in range(2) for ready in range(2)}


def parse_lifetime(text, code, negative=False):
    if negative:
        fatals = [line for line in text.splitlines() if '%Fatal:' in line]
        errors = [line for line in text.splitlines() if '%Error:' in line]
        fatal = re.fullmatch(r'\[\d+\] %Fatal: ([^:]+):(\d+): Assertion failed in [^:]+: M_LIFETIME_CANCEL(?: .*|)', fatals[0]) if len(fatals) == 1 else None
        error = re.fullmatch(r'%Error: ([^:]+):(\d+): Verilog \$stop', errors[0]) if len(errors) == 1 else None
        if (code != 1 or not fatal or not error or
                Path(error[1]).name != Path(fatal[1]).name or error[2] != fatal[2] or
                re.search(r'CPU\d+_[A-Z_]*PASS|Verilog \$finish', text)):
            raise ValueError(f'wrong lifetime negative diagnostic, exit {code}')
        return {}
    if code or '%Fatal' in text or '%Error' in text: raise ValueError('lifetime simulator failure')
    cells = {}
    for line in text.splitlines():
        if line.startswith('CPU03_M_LIFETIME_CELL'):
            match = re.fullmatch(r'CPU03_M_LIFETIME_CELL (.+) hits=1', line)
            if not match or match[1] in cells: raise ValueError('invalid/duplicate lifetime cell')
            cells[match[1]] = 1
    if cells != lifetime_inventory(): raise ValueError('incomplete lifetime phase product')
    if re.findall(r'^CPU03_M_LIFETIME_PASS .+$', text, re.M) != ['CPU03_M_LIFETIME_PASS cells=1280 compared=1280 idle_edges=3840']:
        raise ValueError('invalid lifetime campaign summary')
    return cells


def validate_canonical(name, tier, text, run, build):
    if (run['cpu'], run['tier'], run['result']) != (3, tier, 'pass'):
        raise ValueError('not a positive canonical CPU3 run')
    if build['inputs']['cpu'] != 3 or build['inputs']['tier'] != tier:
        raise ValueError('wrong canonical CPU3 build')
    identity = {key: build[key] for key in ('binary', 'binary_sha256', 'input_fingerprint')}
    if (build['input_fingerprint'] != fingerprint(build['inputs']) or
            build['build_fingerprint'] != fingerprint(identity) or
            any(run[key] != build[key] for key in (*identity, 'build_fingerprint')) or
            run['log_sha256'] != hashlib.sha256(text.encode()).hexdigest() or
            run['runner_fingerprint'] != fingerprint(run['runner_hashes'])):
        raise ValueError('canonical run/build/log identity mismatch')
    if tier == 'uvm':
        result = REPORT.validate_uvm_positive('cpu03', 'muldiv', text)
        if result['summary']['completed_cases'] != 12 or result['summary']['epochs'] != 12:
            raise ValueError('incomplete canonical UVM arithmetic cases')
        return result
    validate_suite_log('cpu03', tier, text)
    if tier == 'unit': return ARITH.parse_cells(text)
    return {}


def extra_sources():
    return [HERE / 'run.py', HERE / 'test_archive.py', HERE / 'm_lifetime_tb.sv', HERE / 'README.md',
            STAGE / 'verification.md', STAGE / 'verification/contract.md',
            STAGE / 'verification/arithmetic-matrix.md', STAGE / 'verification/report-arithmetic-matrix.py',
            ROOT / 'tools/evidence.py', ROOT / 'tools/suite_log.py', ROOT / 'tools/report-cached-results.py']


def check():
    record = json.loads(RESULT.read_text())
    if record.get('status') != 'pass': raise ValueError('CPU3 record is not passing')
    expected_source_names = {str(p.relative_to(ROOT)) for p in extra_sources()}
    for _, tier, _ in CANONICAL:
        expected_source_names |= {str(p.relative_to(ROOT)) for p in evidence._sources(3, tier)}
    # Runner hashes from the original canonical receipts are part of the source
    # snapshot, not merely strings supplied by the summary.
    expected_source_names |= {'tools/run-unit.sh', 'tools/run-fast.sh', 'tools/run-fast-regress.sh', 'tools/run-uvm.sh'}
    if set(record['source_hashes']) != expected_source_names:
        raise ValueError('incomplete/extra CPU3 source inventory')
    if any(sha(ROOT / p) != h for p, h in record['source_hashes'].items()): raise ValueError('stale CPU3 source binding')
    if [x['name'] for x in record['canonical']] != [x[0] for x in CANONICAL]:
        raise ValueError('canonical CPU3 run plan changed')
    cells = {}
    for item, (name, tier, args) in zip(record['canonical'], CANONICAL):
        path = HERE / 'logs' / name
        if sha(path) != item['log_sha256']: raise ValueError('canonical raw log changed')
        if fingerprint(item['run']) != item['run_sha256'] or fingerprint(item['build']) != item['build_sha256']:
            raise ValueError('canonical provenance changed')
        run, build = item['run'], item['build']
        wanted_args = args + ([f'+verilator+coverage+file+build/cpu03/coverage/{name[:-4]}.dat'] if tier == 'uvm' else [])
        if (run['command'] != [build['binary'], *wanted_args] or
                run['log'] != f'build/cpu03/results/{name}'):
            raise ValueError('wrong canonical invocation')
        for source, digest in {**build['inputs']['source_hashes'], **run['runner_hashes']}.items():
            if record['source_hashes'].get(source) != digest: raise ValueError('mixed canonical source revisions')
        result = validate_canonical(name, tier, path.read_text(), run, build)
        if tier == 'unit': cells.update({'arithmetic:' + key: count for key, count in result.items()})
    if [x['name'] for x in record['lifetime']] != ['positive', *MUTATIONS]: raise ValueError('lifetime plan changed')
    original = (STAGE / 'rtl/rv32m_iterative.sv').read_text()
    if original.count(BEFORE) != 1: raise ValueError('lifetime mutation anchor changed')
    for item in record['lifetime']:
        path = HERE / 'logs' / ('lifetime-' + item['name'] + '.log')
        if sha(path) != item['log_sha256']: raise ValueError('lifetime raw log changed')
        expected = original if item['name'] == 'positive' else original.replace(BEFORE, MUTATIONS[item['name']])
        if hashlib.sha256(expected.encode()).hexdigest() != item['rtl_sha256']:
            raise ValueError('wrong isolated RTL mutation')
        measured = parse_lifetime(path.read_text(), item['exit'], item['name'] != 'positive')
        cells.update({'lifetime:' + key: count for key, count in measured.items()})
    if cells != record['cells'] or record['defined'] != 1326 or record['unhit']:
        raise ValueError('invalid CPU3 cell reduction')
    return record


def publish(record):
    path = STAGE / 'verification/requirements.json'
    ledger = json.loads(path.read_text())
    prefixes = {'CPU03-V001': 'arithmetic:mul:', 'CPU03-V002': 'arithmetic:div:', 'CPU03-V003': 'lifetime:'}
    for row in ledger['requirements']:
        if row['id'] not in prefixes: continue
        selected = sorted(k for k in record['cells'] if k.startswith(prefixes[row['id']]))
        row['evidence'] = [{'kind': 'coverage', 'path': str(RESULT.relative_to(ROOT)),
                            'detail': 'Current arithmetic/cancellation RTL, seven archived canonical runs with independent retirement checking, exact cell inventories and two actual abort-state RTL mutations.'}]
        row['interaction_evidence'] = [{'interaction': value, 'path': str(RESULT.relative_to(ROOT)),
                                        'required_cells': selected, 'hit_cells': selected}
                                       for value in row['required_interactions']]
        row['status'], row['open'] = 'checked', []
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def run(verilator, jobs):
    tool = str(Path(shutil.which(verilator) or verilator).resolve())
    (HERE / 'logs').mkdir(exist_ok=True)
    source_hashes = {str(p.relative_to(ROOT)): sha(p) for p in extra_sources()}
    canonical, cells = [], {}
    for name, tier, args in CANONICAL:
        path = ROOT / 'build/cpu03/results' / name
        run_record = evidence.validate_run(path)
        build = json.loads((ROOT / run_record['build_manifest']).read_text())
        result = validate_canonical(name, tier, path.read_text(), run_record, build)
        for name_, digest in {**build['inputs']['source_hashes'], **run_record['runner_hashes']}.items():
            if name_ in source_hashes and source_hashes[name_] != digest: raise ValueError('mixed sources')
            source_hashes[name_] = digest
        shutil.copyfile(path, HERE / 'logs' / name)
        canonical.append({'name': name, 'log_sha256': sha(path), 'run': run_record, 'build': build,
                          'run_sha256': fingerprint(run_record), 'build_sha256': fingerprint(build)})
        if tier == 'unit': cells.update({'arithmetic:' + key: count for key, count in result.items()})
    out = ROOT / 'build/cpu03/backlog'
    out.mkdir(parents=True, exist_ok=True)
    original = (STAGE / 'rtl/rv32m_iterative.sv').read_text()
    if original.count(BEFORE) != 1: raise ValueError('lifetime mutation anchor changed')
    runs = []
    for name in ['positive', *MUTATIONS]:
        with tempfile.TemporaryDirectory(dir=out) as temporary:
            temp = Path(temporary)
            rtl = original if name == 'positive' else original.replace(BEFORE, MUTATIONS[name])
            (temp / 'rv32m_iterative.sv').write_text(rtl)
            cmd = [tool, '--binary', '--timing', '--assert', '-Wall', '-Wno-UNUSEDPARAM', '-Wno-UNUSEDSIGNAL',
                   '-Wno-DECLFILENAME', '-CFLAGS', '-std=c++20', '-j', str(jobs),
                   '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '--top-module', 'cpu03_m_lifetime_tb',
                   str(temp / 'rv32m_iterative.sv'), str(HERE / 'm_lifetime_tb.sv'),
                   '--Mdir', str(temp / 'obj'), '-o', 'sim']
            with (out / (name + '-compile.log')).open('w') as stream:
                subprocess.run(cmd, cwd=STAGE, stdout=stream, stderr=subprocess.STDOUT, check=True)
            proc = subprocess.run([str(temp / 'obj/sim')], cwd=STAGE, text=True, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, timeout=60)
            log = HERE / 'logs' / ('lifetime-' + name + '.log')
            log.write_text(proc.stdout)
            measured = parse_lifetime(proc.stdout, proc.returncode, name != 'positive')
            cells.update({'lifetime:' + key: value for key, value in measured.items()})
            runs.append({'name': name, 'exit': proc.returncode, 'log_sha256': sha(log),
                         'rtl_sha256': hashlib.sha256(rtl.encode()).hexdigest(), 'compile_command': cmd,
                         'binary_sha256': sha(temp / 'obj/sim')})
    if any(sha(ROOT / p) != value for p, value in source_hashes.items()): raise ValueError('source changed during run')
    record = {'schema_version': 1, 'cpu': 3, 'status': 'pass', 'defined': 1326, 'unhit': [],
              'cells': dict(sorted(cells.items())), 'source_hashes': source_hashes,
              'canonical': canonical, 'lifetime': runs,
              'tools': {'verilator': subprocess.check_output([tool, '--version'], text=True).strip(),
                        'cxx': subprocess.check_output(['c++', '--version'], text=True).splitlines()[0]},
              'scope': '30 multiply cells, 16 divide/remainder cells and 1280 iterative cancellation/reuse cells; seven whole-core/UVM/unit canonical records and two isolated RTL negative controls. No arbitrary-program proof or later cache requirements closed.'}
    RESULT.write_text(json.dumps(record, indent=2) + '\n')
    publish(check())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('run', 'check'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.mode == 'run': run(args.verilator, args.jobs)
    check()
    print('PASS CPU3 backlog: 46 arithmetic +1280 lifetime cells; seven canonical runs; two intended RTL mutant rejections')
